package online.ymessage.link

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket

/** Accepts clients from the local network and announces the port over DNS-SD. */
class LanServer(private val ctx: Context, private val openLinks: () -> Int, private val onTransport: (Transport) -> Unit) {
    @Volatile private var server: ServerSocket? = null
    private var nsd: NsdManager.RegistrationListener? = null
    private val recentAccepts = ArrayDeque<Long>()

    @Synchronized fun start() {
        if (server != null) return
        val s = open(PORT) ?: open(0) ?: return
        server = s
        LinkLog.add("Wi-Fi server listening on port ${s.localPort}, addresses ${localIps().joinToString(",").ifEmpty { "none yet" }}")
        Thread({ acceptLoop(s) }, "lan-accept").start()
        announce(s.localPort)
    }

    @Synchronized fun stop() {
        server?.let { runCatching { it.close() } }
        server = null
        nsd?.let { l -> runCatching { ctx.getSystemService(NsdManager::class.java).unregisterService(l) } }
        nsd = null
    }

    /** `{port, ips}` for the status message; null while the server is off. */
    fun json(): JSONObject? = server?.let { JSONObject().put("port", it.localPort).put("ips", JSONArray(localIps())) }

    private fun open(port: Int): ServerSocket? {
        val s = ServerSocket()
        return try {
            s.reuseAddress = true
            s.bind(InetSocketAddress(port))
            s
        } catch (e: IOException) {
            Log.w(TAG, "port $port: ${e.message}")
            runCatching { s.close() }
            null
        }
    }

    private fun acceptLoop(s: ServerSocket) {
        while (!s.isClosed) {
            val socket = try { s.accept() } catch (e: IOException) {
                if (s.isClosed) return
                Thread.sleep(1_000)
                continue
            }
            try {
                if (allowed(socket)) onTransport(TcpTransport(socket))
                else { LinkLog.add("Wi-Fi connection from ${socket.inetAddress?.hostAddress} refused"); socket.close() }
            } catch (e: IOException) {
                runCatching { socket.close() }
            }
        }
    }

    private fun allowed(socket: Socket): Boolean {
        val local = socket.localAddress?.let { NetworkInterface.getByInetAddress(it) } ?: return false
        return LanPolicy.localInterface(local.name) && LanPolicy.localPeer(socket.inetAddress) &&
            openLinks() < MAX_LINKS && underAcceptRate()
    }

    /** Strangers on the network can open sockets but not finish a handshake: their number per minute is limited. */
    private fun underAcceptRate(): Boolean {
        val now = android.os.SystemClock.elapsedRealtime()
        while (recentAccepts.isNotEmpty() && now - recentAccepts.first() > 60_000) recentAccepts.removeFirst()
        if (recentAccepts.size >= MAX_ACCEPTS_PER_MINUTE) return false
        recentAccepts.addLast(now)
        return true
    }

    private fun localIps(): List<String> = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && LanPolicy.localInterface(it.name) }
            .flatMap { it.inetAddresses.toList() }
            .filter(LanPolicy::advertised)
            .mapNotNull { it.hostAddress }
            .sorted()
    }.getOrDefault(emptyList())

    private fun announce(port: Int) {
        val info = NsdServiceInfo().apply { serviceName = "ymessage"; serviceType = SERVICE; setPort(port) }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(i: NsdServiceInfo) = Unit
            override fun onServiceUnregistered(i: NsdServiceInfo) = Unit
            override fun onRegistrationFailed(i: NsdServiceInfo, code: Int) { Log.w(TAG, "dns-sd failed: $code") }
            override fun onUnregistrationFailed(i: NsdServiceInfo, code: Int) = Unit
        }
        runCatching { ctx.getSystemService(NsdManager::class.java).registerService(info, NsdManager.PROTOCOL_DNS_SD, listener) }
            .onSuccess { nsd = listener }
            .onFailure { Log.w(TAG, "dns-sd: ${it.message}") }
    }

    companion object {
        private const val TAG = "LanLink"
        const val PORT = 47600
        const val SERVICE = "_ymsg._tcp"
        private const val MAX_LINKS = 12
        private const val MAX_ACCEPTS_PER_MINUTE = 60
    }
}
