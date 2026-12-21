package online.ymessage.link

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress

/** Pure rules of the local-network link. */
object LanPolicy {
    private val NOT_LOCAL = listOf("rmnet", "ccmni", "tun", "ppp", "v4-", "clat", "wg", "ipsec", "lo", "dummy")
    private const val DEFAULT_EVERY_MS = 20_000L
    private const val GRACE_MS = 1_000L
    /** A linked client must answer a new ringing call's ping this fast, else the ring goes over Bluetooth. */
    const val RING_ANSWER_MS = 2_500L

    /** Mobile data and VPN interfaces never carry the link. */
    fun localInterface(name: String): Boolean = NOT_LOCAL.none { name.startsWith(it) }

    fun localPeer(a: InetAddress): Boolean = a.isSiteLocalAddress || a.isLinkLocalAddress ||
        (a is Inet6Address && (a.address[0].toInt() and 0xfe) == 0xfc)

    fun advertised(a: InetAddress): Boolean = a is Inet4Address && a.isSiteLocalAddress

    /** The client names its ping interval; three missed pings end the link. */
    fun dead(silentMs: Long, everyMs: Long): Boolean =
        silentMs > 3 * (everyMs.takeIf { it > 0 } ?: DEFAULT_EVERY_MS) + GRACE_MS
}
