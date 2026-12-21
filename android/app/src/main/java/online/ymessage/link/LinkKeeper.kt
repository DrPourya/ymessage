package online.ymessage.link

import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import online.ymessage.YMApp
import java.net.InetAddress
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Watches the radios around the clock and turns back on what the paired devices need ([KeeperPolicy]). */
class LinkKeeper(private val app: YMApp) {
    private class Since(private var value: Boolean) {
        private var at = SystemClock.elapsedRealtime()
        /** How long the state has been [now]. */
        fun update(now: Boolean): Long {
            if (now != value) { value = now; at = SystemClock.elapsedRealtime() }
            return SystemClock.elapsedRealtime() - at
        }
    }

    private val timer = Executors.newSingleThreadScheduledExecutor { r -> Thread(r, "link-keeper") }
    private val bluetooth = Since(true)
    private val wifi = Since(true)
    private val lastTry = HashMap<KeeperPolicy.Action, Long>()

    fun start() {
        timer.scheduleWithFixedDelay({ runCatching { tick() }.onFailure { Log.e(TAG, "keeper", it) } }, TICK_S, TICK_S, TimeUnit.SECONDS)
    }

    fun stop() = timer.shutdownNow()

    /** A radio changed: look again soon, once the change has settled. */
    fun nudge() { timer.schedule({ runCatching { tick() } }, KeeperPolicy.BT_OFF_MS + 500, TimeUnit.MILLISECONDS) }

    private fun tick() {
        val wifiAddresses = wifiAddresses()
        val hotspot = hotspotOn()
        if (!hotspot) ownHotspot = false
        val radios = KeeperPolicy.Radios(
            paired = app.keys.isPaired,
            airplane = Settings.Global.getInt(app.contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0) == 1,
            bluetooth = bluetoothOn(),
            wifi = wifiAddresses != null,
            hotspot = hotspot,
            ownHotspot = ownHotspot,
            hotspotInUse = hotspotInUse(wifiAddresses.orEmpty()),
            autoHotspot = app.prefs.getBoolean(PREF_AUTO_HOTSPOT, true),
        )
        val btFor = bluetooth.update(radios.bluetooth)
        val wifiFor = wifi.update(radios.wifi)
        KeeperPolicy.decide(radios, btOffMs = btFor, wifiForMs = wifiFor, noWifiForMs = wifiFor).forEach(::run)
    }

    private fun run(action: KeeperPolicy.Action) {
        val now = SystemClock.elapsedRealtime()
        if (lastTry[action]?.let { now - it < RETRY_MS } == true) return
        lastTry[action] = now
        val error = when (action) {
            KeeperPolicy.Action.BLUETOOTH_ON -> enableBluetooth()
            KeeperPolicy.Action.HOTSPOT_ON -> switch("hotspot", true).also { if (it == null) ownHotspot = true }
            KeeperPolicy.Action.HOTSPOT_OFF -> switch("hotspot", false).also { if (it == null) ownHotspot = false }
        }
        LinkLog.add("keeper: $action ${error?.let { "failed: $it" } ?: "done"}")
    }

    @android.annotation.SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    private fun enableBluetooth(): String? {
        val byApp = Build.VERSION.SDK_INT < 33 && runCatching { adapter()?.enable() == true }.getOrDefault(false)
        return if (byApp) null else switch("btradio", true)
    }

    private fun switch(what: String, on: Boolean): String? {
        if (!app.hub.helper.connected) return "helper not running"
        val state = app.hub.helper.net(what, on) ?: return "helper did not answer"
        return state.optString("err").ifEmpty { null }
    }

    private fun adapter() = app.getSystemService(BluetoothManager::class.java)?.adapter

    /** A phone without Bluetooth counts as on: nothing to switch. */
    private fun bluetoothOn(): Boolean = adapter()?.isEnabled ?: true

    /** This phone's addresses on the Wi-Fi network it joined; null without one. */
    private fun wifiAddresses(): Set<InetAddress>? {
        val cm = app.getSystemService(ConnectivityManager::class.java)
        @Suppress("DEPRECATION")
        val networks = cm.allNetworks.filter { n ->
            cm.getNetworkCapabilities(n)?.let {
                it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !it.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
            } == true
        }
        if (networks.isEmpty()) return null
        return networks.flatMap { n -> cm.getLinkProperties(n)?.linkAddresses.orEmpty().map { it.address } }.toSet()
    }

    private fun hotspotInUse(wifiAddresses: Set<InetAddress>): Boolean = app.hub.conns.any { c ->
        c.isUp && (c.transport as? TcpTransport)?.localAddress?.let { it !in wifiAddresses } == true
    }

    private fun hotspotOn(): Boolean {
        val state = app.registerReceiver(null, IntentFilter(AP_STATE))?.getIntExtra("wifi_state", 0) ?: 0
        return state == AP_ENABLING || state == AP_ENABLED
    }

    private var ownHotspot: Boolean
        get() = app.prefs.getBoolean(PREF_OWN_HOTSPOT, false)
        set(v) { if (v != ownHotspot) app.prefs.edit().putBoolean(PREF_OWN_HOTSPOT, v).apply() }

    companion object {
        private const val TAG = "LinkKeeper"
        private const val TICK_S = 15L
        private const val RETRY_MS = 60_000L
        const val AP_STATE = "android.net.wifi.WIFI_AP_STATE_CHANGED"
        private const val AP_ENABLING = 12
        private const val AP_ENABLED = 13
        const val PREF_AUTO_HOTSPOT = "auto_hotspot"
        private const val PREF_OWN_HOTSPOT = "own_hotspot"
    }
}
