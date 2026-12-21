package online.ymessage.ui

import android.content.SharedPreferences
import online.ymessage.R
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * How Willy's rim answers the two voices of a call: the other party on the top edge, the client on the bottom, each in
 * its own slowly shifting colour. Each call picks one at random unless the owner chose one in Settings.
 */
internal enum class CallDance(val title: Int) {
    /** A crescent of light that widens and brightens with the voice. */
    CRESCENT(R.string.ui_dance_drift),
    /** Soft spectrum bars around the rim. */
    BARS(R.string.ui_dance_orbit),
    /** Every syllable sends an arc out from the rim. */
    WAVES(R.string.ui_dance_swing);

    companion object {
        const val PREF = "call_dance"
        const val RANDOM = "random"

        fun chosen(prefs: SharedPreferences) = prefs.getString(PREF, RANDOM) ?: RANDOM

        fun forCall(prefs: SharedPreferences) = entries.firstOrNull { it.name == chosen(prefs) } ?: entries.random()
    }
}

/** The rim's state from frame to frame: eased levels, spectrum bands and the arcs in flight, as the shader reads them. */
internal class VoiceRim(val style: CallDance) {
    var far = 0f; private set
    var near = 0f; private set
    /** [BANDS] bands for the top (far), then [BANDS] for the bottom (near). */
    val bands = FloatArray(BANDS * 2)
    /** Per arc: distance out from the rim, alpha, strength, side (0 top, 1 bottom). */
    val ripples = FloatArray(RIPPLES * 4)
    private val syllables = arrayOf(Syllable(0f), Syllable(1f))
    private var next = 0

    /** One frame: [farIn] / [nearIn] the raw levels (0 when the call is not talking), [dt] seconds, [t] the clock. */
    fun step(farIn: Float, nearIn: Float, dt: Float, t: Float) {
        far = ease(far, farIn, dt)
        near = ease(near, nearIn, dt)
        for (i in 0 until BANDS) {
            bands[i] = ease(bands[i], far * wobble(i, t), dt)
            bands[BANDS + i] = ease(bands[BANDS + i], near * wobble(i + 7, t), dt)
        }
        if (style != CallDance.WAVES) return
        for (i in 0 until RIPPLES) {
            val k = i * 4
            ripples[k] += dt * RIPPLE_SPEED
            ripples[k + 1] = max(0f, ripples[k + 1] - dt * RIPPLE_FADE)
        }
        syllables[0].heard(far)?.let(::spawn)
        syllables[1].heard(near)?.let(::spawn)
    }

    private fun spawn(s: Syllable) {
        val k = next * 4
        ripples[k] = 0f; ripples[k + 1] = .9f; ripples[k + 2] = s.peak; ripples[k + 3] = s.side
        next = (next + 1) % RIPPLES
    }

    /** A voice's syllables: a rise past [ON] after it fell to [OFF] of its last peak. */
    private class Syllable(val side: Float) {
        var peak = 0f; private set
        private var armed = true

        fun heard(level: Float): Syllable? {
            if (!armed) { if (level < peak * OFF) armed = true; peak = max(peak, level); return null }
            if (level < ON) return null
            armed = false; peak = level
            return this
        }

        private companion object {
            const val ON = .25f
            const val OFF = .6f
        }
    }

    /** Each band its own slow sway, so the bars look like a spectrum rather than one level. */
    private fun wobble(i: Int, t: Float) = .45f + .55f * (.5f + .5f * sin(t * (2.1f + i * .37f) + i * 1.7f))

    /** Up fast, down slowly. */
    private fun ease(from: Float, to: Float, dt: Float) = from + (to - from) * min(1f, dt * if (to > from) RISE else FALL)

    companion object {
        const val BANDS = 16
        const val RIPPLES = 8
        /** The owner found Willy too loud: the rim stays gentle. */
        private const val RISE = 14f
        private const val FALL = 4f
        private const val RIPPLE_SPEED = .16f
        private const val RIPPLE_FADE = .9f
    }
}
