package online.ymessage.ui

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/**
 * The light's numbers, the plsV «نفس» light carried over: one set of parameters per [AuraView.Mood], eased so a change
 * of mood reads as a slow breath, never a blink. Two lights apart ([AuraParams.merge]) while the phones look for each
 * other, one light when they are linked.
 */
internal class AuraParams(
    val a: FloatArray, val b: FloatArray, val c: FloatArray,
    var energy: Float, var radius: Float, var turb: Float, var breath: Float, var rate: Float,
    var ring: Float, var merge: Float, var flick: Float,
    var dim: Float, var speed: Float, var ease: Float,
)

private val TEAL = floatArrayOf(.08f, .62f, .95f)
private val VIOLET = floatArrayOf(.55f, .35f, 1f)
private val BLUE = floatArrayOf(.3f, .42f, 1f)
private val CYAN = floatArrayOf(.2f, .88f, 1f)
private val GREY = floatArrayOf(.45f, .5f, .6f)
private val RED = floatArrayOf(1f, .26f, .3f)
private val ROSE = floatArrayOf(.95f, .2f, .5f)
private val AMBER = floatArrayOf(1f, .5f, .28f)

private fun base() = AuraParams(
    BLUE.copyOf(), VIOLET.copyOf(), CYAN.copyOf(), energy = .6f, radius = .25f, turb = .5f, breath = .07f,
    rate = .9f, ring = .3f, merge = 0f, flick = 0f, dim = 0f, speed = .35f, ease = 1.2f,
)

private fun AuraParams.colors(a: FloatArray, b: FloatArray, c: FloatArray) = apply {
    a.copyInto(this.a); b.copyInto(this.b); c.copyInto(this.c)
}

internal fun auraTarget(mood: AuraView.Mood): AuraParams = base().apply {
    when (mood) {
        AuraView.Mood.QUIET -> Unit
        AuraView.Mood.WAITING -> colors(CYAN, BLUE, VIOLET).apply {
            radius = .22f; energy = .95f; merge = .45f; breath = .1f; rate = 1.1f; ring = .45f; speed = .28f
        }
        AuraView.Mood.CONNECTED -> colors(BLUE, TEAL, floatArrayOf(.5f, .45f, 1f)).apply {
            energy = .85f; radius = .33f; turb = .55f; breath = .08f; rate = .7f; ring = .35f; speed = .3f
        }
        AuraView.Mood.ATTENTION -> colors(GREY, BLUE, GREY).apply {
            energy = .45f; radius = .18f; flick = .25f; dim = .55f; ring = .2f; speed = .3f; ease = .9f
        }
        AuraView.Mood.APART -> colors(RED, ROSE, AMBER).apply {
            energy = .75f; radius = .24f; turb = .45f; breath = .06f; rate = .5f; ring = .25f; speed = .2f; ease = 1f
        }
        AuraView.Mood.RINGING -> colors(CYAN, VIOLET, BLUE).apply {
            energy = 1f; radius = .27f; breath = .16f; rate = 2.2f; ring = .5f; speed = .45f
        }
        AuraView.Mood.TALKING -> colors(BLUE, CYAN, TEAL).apply {
            energy = .9f; radius = .3f; turb = .55f; breath = .09f; rate = .8f; ring = .35f; speed = .32f
        }
        AuraView.Mood.HOLD -> colors(VIOLET, BLUE, GREY).apply {
            energy = .5f; radius = .22f; breath = .05f; rate = .45f; dim = .35f; ring = .25f; speed = .18f
        }
        AuraView.Mood.ENDED -> colors(RED, ROSE, AMBER).apply {
            energy = .7f; radius = .24f; breath = .04f; rate = .4f; ring = .3f; dim = .15f; speed = .22f; ease = 2.6f
        }
    }
}

internal class AuraEngine {
    val cur: AuraParams = base()
    var t = (Math.random() * 50).toFloat(); private set
    var bp = 0f; private set
    val fx = AuraFx()

    /** True once the light has reached its target and no wave plays: the frame loop may slow down or stop. */
    var settled = false; private set

    /** False when the system animator scale is 0: the link wave is skipped. */
    var fxEnabled = true
    private var prevMood: AuraView.Mood? = null

    fun step(dt: Float, now: Float, mood: AuraView.Mood, g: AuraParams) {
        // The first mood seen is where the screen opened (maybe already linked): no wave plays.
        val prev = prevMood
        if (prev != null && prev != mood && fxEnabled) {
            if (mood in LINKED) fx.start(AuraFx.CONNECT, now)
            else if (prev in LINKED) fx.start(AuraFx.DISCONNECT, now)
        }
        prevMood = mood
        fx.step(now)
        val k = 1f - exp(-dt * g.ease)
        val c = cur
        fun e(x: Float, y: Float) = x + (y - x) * k
        c.energy = e(c.energy, g.energy); c.radius = e(c.radius, g.radius); c.turb = e(c.turb, g.turb)
        c.breath = e(c.breath, g.breath); c.rate = e(c.rate, g.rate); c.ring = e(c.ring, g.ring)
        c.merge = e(c.merge, g.merge)
        c.flick = e(c.flick, g.flick); c.dim = e(c.dim, g.dim); c.speed = e(c.speed, g.speed)
        for (i in 0..2) {
            c.a[i] = e(c.a[i], g.a[i]); c.b[i] = e(c.b[i], g.b[i]); c.c[i] = e(c.c[i], g.c[i])
        }
        t += dt * c.speed
        // Breath advances as a phase, so a rate change never jumps the light.
        bp += dt * c.rate
        settled = distance(g) < SETTLE_EPS && fx.idle
    }

    private fun distance(g: AuraParams): Float {
        val c = cur
        var d = max(abs(c.energy - g.energy), abs(c.radius - g.radius))
        d = max(d, abs(c.ring - g.ring))
        d = max(d, max(abs(c.dim - g.dim), abs(c.merge - g.merge)))
        d = max(d, max(abs(c.flick - g.flick), abs(c.breath - g.breath)))
        for (i in 0..2) d = max(d, max(abs(c.a[i] - g.a[i]), max(abs(c.b[i] - g.b[i]), abs(c.c[i] - g.c[i]))))
        return d
    }

    private companion object {
        const val SETTLE_EPS = 0.01f
        /** Moods a ring goes out on reaching and comes back in on leaving: the phones linked, a call connected. */
        val LINKED = setOf(AuraView.Mood.CONNECTED, AuraView.Mood.TALKING)
    }
}

/**
 * The one-off light when the phones link or part. Link: one thin, slightly wavy open ring goes out from the light,
 * slowing as it goes and drifting a little up. Parting: one faint ring comes back in. Every output starts and ends at
 * its neutral value, so the light never jumps when the effect begins or ends.
 */
internal class AuraFx {
    var energy = 1f; private set
    var wave = 0f; private set
    var waveA = 0f; private set
    var lift = 0f; private set
    private var kind = NONE
    private var startedAt = 0f

    val idle get() = kind == NONE

    fun start(kind: Int, now: Float) {
        this.kind = kind
        startedAt = now
    }

    fun step(now: Float) {
        energy = 1f; wave = 0f; waveA = 0f; lift = 0f
        if (kind == NONE) return
        val el = now - startedAt
        if (kind == CONNECT) {
            if (el >= WAVE_S) { kind = NONE; return }
            val u = el / WAVE_S
            val out = 1f - (1f - u).pow(4)
            wave = .14f + 1.25f * out
            waveA = .8f * (1f - u).pow(2) * min(1f, u * 6f)
            lift = .06f * out
            energy = 1f + .18f * sin(PI_F * u) * (1f - u)
        } else {
            val u = el / DISCONNECT_S
            if (u >= 1f) { kind = NONE; return }
            val s = u * u * (3 - 2 * u)
            val bump = sin(PI_F * u)
            wave = .14f + .95f * (1f - s)
            waveA = .5f * bump
            lift = .03f * (1f - s)
            energy = 1f - .25f * bump
        }
    }

    companion object {
        const val NONE = 0
        const val CONNECT = 1
        const val DISCONNECT = 2
        private const val WAVE_S = 3.2f
        private const val DISCONNECT_S = 1.9f
        private const val PI_F = 3.1415927f
    }
}
