package online.ymessage.link

import android.util.Log
import java.io.IOException
import java.net.InetAddress
import java.net.Socket

/** A client on the same local network (home Wi-Fi or this phone's hotspot). Runs beside the peer's Bluetooth link. */
class TcpTransport(private val socket: Socket) : Transport {
    override val label = LABEL
    override val address: String = socket.inetAddress?.hostAddress ?: "?"
    /** This phone's address the client reached: tells a hotspot client from one on the Wi-Fi network. */
    val localAddress: InetAddress? = socket.localAddress
    private val out = socket.getOutputStream()
    @Volatile private var closed = false

    init {
        socket.tcpNoDelay = true
        socket.sendBufferSize = SEND_BUFFER   // a stalled network must not hide seconds of old call audio
    }

    override fun start(onBytes: (ByteArray, Int) -> Unit, onClosed: () -> Unit) {
        Thread({
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_AUDIO)
            val buf = ByteArray(8192)
            try {
                val input = socket.getInputStream()
                while (!closed) {
                    val n = input.read(buf)
                    if (n < 0) break
                    if (n > 0) onBytes(buf, n)
                }
            } catch (e: IOException) {
                if (!closed) Log.i(TAG, "lan read ended: ${e.message}")
            } finally {
                close()
                onClosed()
            }
        }, "lan-rx").start()
    }

    override fun write(bytes: ByteArray) {
        if (closed) throw IOException("closed")
        out.write(bytes)
    }

    override fun close() {
        if (closed) return
        closed = true
        runCatching { socket.close() }
    }

    companion object {
        const val LABEL = "wifi"
        private const val TAG = "LanLink"
        private const val SEND_BUFFER = 16 * 1024
    }
}

val Connection.isLan get() = transport.label == TcpTransport.LABEL
