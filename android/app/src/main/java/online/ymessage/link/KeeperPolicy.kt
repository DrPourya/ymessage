package online.ymessage.link

/** When the phone's own radios are switched to keep a path to the paired devices: pure rules for [LinkKeeper]. */
object KeeperPolicy {
    const val BT_OFF_MS = 5_000L
    const val NO_WIFI_MS = 20_000L
    const val WIFI_STABLE_MS = 30_000L

    enum class Action { BLUETOOTH_ON, HOTSPOT_ON, HOTSPOT_OFF }

    /** [ownHotspot]: the keeper turned it on. [hotspotInUse]: a client's link runs over it. */
    data class Radios(
        val paired: Boolean, val airplane: Boolean, val bluetooth: Boolean, val wifi: Boolean,
        val hotspot: Boolean, val ownHotspot: Boolean, val hotspotInUse: Boolean, val autoHotspot: Boolean,
    )

    /** [btOffMs], [wifiForMs], [noWifiForMs]: how long that state has lasted. */
    fun decide(r: Radios, btOffMs: Long, wifiForMs: Long, noWifiForMs: Long): Set<Action> {
        if (!r.paired || r.airplane) return emptySet()
        val actions = mutableSetOf<Action>()
        if (!r.bluetooth && btOffMs >= BT_OFF_MS) actions += Action.BLUETOOTH_ON
        if (r.autoHotspot && !r.hotspot && !r.wifi && noWifiForMs >= NO_WIFI_MS) actions += Action.HOTSPOT_ON
        if (r.hotspot && r.ownHotspot && !r.hotspotInUse && r.wifi && wifiForMs >= WIFI_STABLE_MS) actions += Action.HOTSPOT_OFF
        return actions
    }
}
