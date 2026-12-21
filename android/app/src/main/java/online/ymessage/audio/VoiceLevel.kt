package online.ymessage.audio

import kotlin.math.log10
import kotlin.math.sqrt

/**
 * How loud each side of a bridged call is right now, 0..1, for Willy's rim on the call screen: [far] the other party
 * (the helper's capture), [near] the client's voice played into the call.
 */
object VoiceLevel {
    @Volatile var far = 0f; private set
    @Volatile var near = 0f; private set

    /** Frames seen on each side since the app started: for the diagnostics log. */
    @Volatile var farFrames = 0L; private set
    @Volatile var nearFrames = 0L; private set

    fun far(pcm: ShortArray) { far = of(pcm); farFrames++ }
    fun near(pcm: ShortArray) { near = of(pcm); nearFrames++ }

    /** RMS mapped from [FLOOR_DB]..[FULL_DB] dBFS onto 0..1: plain talking (about -25 dBFS) lands near 0.75. */
    fun of(pcm: ShortArray): Float {
        if (pcm.isEmpty()) return 0f
        var sum = 0.0
        for (s in pcm) sum += s * s.toDouble()
        val rms = sqrt(sum / pcm.size) / Short.MAX_VALUE
        if (rms <= 0.0) return 0f
        return ((20 * log10(rms) - FLOOR_DB) / (FULL_DB - FLOOR_DB)).toFloat().coerceIn(0f, 1f)
    }

    private const val FLOOR_DB = -48.0
    private const val FULL_DB = -18.0
}
