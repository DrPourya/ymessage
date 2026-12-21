package online.ymessage.link

import online.ymessage.link.KeeperPolicy.Action
import org.junit.Assert.assertEquals
import org.junit.Test

class KeeperPolicyTest {
    private val home = KeeperPolicy.Radios(paired = true, airplane = false, bluetooth = true, wifi = true,
        hotspot = false, ownHotspot = false, hotspotInUse = false, autoHotspot = true)
    private val away = home.copy(wifi = false)
    private fun decide(r: KeeperPolicy.Radios, ms: Long = 60_000) = KeeperPolicy.decide(r, ms, ms, ms)

    @Test fun nothingToDoAtHome() = assertEquals(emptySet<Action>(), decide(home))

    @Test fun bluetoothComesBack() {
        assertEquals(setOf(Action.BLUETOOTH_ON), decide(home.copy(bluetooth = false)))
        assertEquals("just switched off", emptySet<Action>(), decide(home.copy(bluetooth = false), 1_000))
    }

    @Test fun hotspotReplacesMissingWifi() {
        assertEquals(setOf(Action.HOTSPOT_ON), decide(away))
        assertEquals("a short gap", emptySet<Action>(), decide(away, 10_000))
        assertEquals("turned off by the owner", emptySet<Action>(), decide(away.copy(autoHotspot = false)))
    }

    @Test fun onlyOurUnusedHotspotGoesOffAtHome() {
        val both = home.copy(hotspot = true, ownHotspot = true)
        assertEquals(setOf(Action.HOTSPOT_OFF), decide(both))
        assertEquals("a client talks over it", emptySet<Action>(), decide(both.copy(hotspotInUse = true)))
        assertEquals("the owner's own", emptySet<Action>(), decide(both.copy(ownHotspot = false)))
    }

    @Test fun airplaneModeAndUnpairedPhonesAreLeftAlone() {
        assertEquals(emptySet<Action>(), decide(away.copy(bluetooth = false, airplane = true)))
        assertEquals(emptySet<Action>(), decide(away.copy(bluetooth = false, paired = false)))
    }
}
