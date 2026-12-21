package online.ymessage.link

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build

/** Keeps Wi-Fi out of power save while a call's audio runs over the local network. */
class CallWifiLock(ctx: Context) {
    @Suppress("DEPRECATION")
    private val lock by lazy {
        val mode = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF
        (ctx.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager).createWifiLock(mode, "ymessage:call")
            .apply { setReferenceCounted(false) }
    }

    fun hold(on: Boolean) {
        if (lock.isHeld == on) return
        if (on) lock.acquire() else lock.release()
    }
}
