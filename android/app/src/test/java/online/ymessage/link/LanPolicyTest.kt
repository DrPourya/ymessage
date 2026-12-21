package online.ymessage.link

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress

class LanPolicyTest {
    private fun ip(s: String) = InetAddress.getByName(s)

    @Test fun mobileDataAndVpnNeverCarryTheLink() {
        for (n in listOf("rmnet_data0", "ccmni1", "tun0", "v4-rmnet0", "lo")) assertFalse(n, LanPolicy.localInterface(n))
        for (n in listOf("wlan0", "ap0", "swlan0", "eth0", "bt-pan")) assertTrue(n, LanPolicy.localInterface(n))
    }

    @Test fun onlyPrivatePeersAreAccepted() {
        for (a in listOf("192.168.43.2", "10.0.0.4", "172.20.10.2", "fe80::1", "fd00::1")) assertTrue(a, LanPolicy.localPeer(ip(a)))
        for (a in listOf("8.8.8.8", "2001:db8::1")) assertFalse(a, LanPolicy.localPeer(ip(a)))
    }

    @Test fun threeMissedPingsEndTheLink() {
        assertFalse(LanPolicy.dead(3_900, 1_000))
        assertTrue(LanPolicy.dead(4_100, 1_000))
        assertFalse("no interval named yet", LanPolicy.dead(30_000, 0))
    }
}
