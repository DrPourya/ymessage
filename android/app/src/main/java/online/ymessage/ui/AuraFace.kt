package online.ymessage.ui

import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.random.Random

/**
 * The faint face inside the light, as in the plsV client: only eyes and a mouth, soft and behind the glow. Each mood has
 * its own live motion, expressions glide in ~0.45 s, and while linked it does something now and then (a glance, a sway,
 * a wink, a nod, rarely a hop; a yawn once bored), never the same thing twice in a row.
 */
internal class AuraFace(light: Boolean) {
    private data class Mood(val smile: Float, val joy: Float, val open: Float, val sad: Float)

    private val ink = if (light) 0x29000000 else 0x21FFFFFF
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; color = ink
    }
    private val fill = Paint(stroke).apply { style = Paint.Style.FILL }
    private val path = Path()
    private val oval = RectF()
    private var softFor = 0f

    private var mood = AuraView.Mood.QUIET
    private var shown = moodOf(mood)
    private var from = shown
    private var glideAt = -1f
    private var prev = mood
    private var at = 0f
    private var prevAt = 0f
    private var acts = actsFor(mood)
    private var prevActs = acts
    private var nextBlink = 3.5f
    private var blinkAt = -1f

    fun draw(canvas: Canvas, cx: Float, cy: Float, widthPx: Float, now: Float, target: AuraView.Mood, still: Boolean) {
        if (target != mood) {
            from = shown; glideAt = now
            prev = mood; prevAt = at; prevActs = acts
            mood = target; at = now; acts = actsFor(target)
        }
        val g = if (glideAt < 0f) 1f else ease((now - glideAt) / GLIDE_S)
        val m = moodOf(mood)
        shown = Mood(lerp(from.smile, m.smile, g), lerp(from.joy, m.joy, g), lerp(from.open, m.open, g), lerp(from.sad, m.sad, g))
        val mv = if (still) Motion() else motionAt(now)
        drawFace(canvas, cx, cy, widthPx / 112f, shown.open * mv.open * (1f - if (still) 0f else blink(now)), mv)
    }

    /** The softness grows with the face, so a small face stays as legible as Home's (where u is one dp). */
    private fun soften(u: Float) {
        if (u == softFor) return
        softFor = u
        val soft = BlurMaskFilter(SOFTNESS * u, BlurMaskFilter.Blur.NORMAL)
        stroke.maskFilter = soft
        fill.maskFilter = soft
    }

    private fun blink(now: Float): Float {
        if (blinkAt < 0f && now >= nextBlink) blinkAt = now
        if (blinkAt < 0f) return 0f
        val p = now - blinkAt
        if (p >= .28f) { blinkAt = -1f; nextBlink = now + 3.5f + Random.nextFloat() * 3f; return 0f }
        return if (p < .11f) p / .11f else 1f - (p - .11f) / .17f
    }

    private fun motionAt(now: Float): Motion {
        val cur = motion(mood, now * SPEED, (now - at) * SPEED, acts)
        val s = ease((now - at) / BLEND_S)
        if (s >= 1f) return cur
        return motion(prev, now * SPEED, (now - prevAt) * SPEED, prevActs).mix(cur, s)
    }

    private fun drawFace(c: Canvas, cx: Float, cy0: Float, u: Float, open: Float, mv: Motion) {
        val sad = shown.sad
        val joy = shown.joy
        val cy = cy0 + 4f * u * sad
        soften(u)
        stroke.strokeWidth = 3.6f * u
        c.save()
        c.translate(mv.dx * u, mv.dy * u)
        c.rotate(mv.tilt, cx, cy)
        c.scale(mv.sx, mv.sy, cx, cy)
        for (side in floatArrayOf(-1f, 1f)) {
            val ex = cx + side * 22f * u + mv.lx * 4f * u
            val ey = cy - 8f * u + mv.ly * 3f * u
            val wink = if (side > 0f) mv.wink else 0f
            if (joy < .99f) {
                val h = max(.06f, 12f * open * (1f - wink)) * u
                fill.alpha = alpha(1f - joy)
                oval.set(ex - 4.5f * u, ey - h / 2f, ex + 4.5f * u, ey + h / 2f)
                c.drawOval(oval, fill)
            }
            if (joy > .01f) {
                val flat = max(wink, .9f * mv.yawn)
                path.reset()
                path.moveTo(ex - 6f * u, ey + 2f * u)
                path.quadTo(ex, ey + (2f - 9f * (1f - flat)) * u, ex + 6f * u, ey + 2f * u)
                stroke.alpha = alpha(joy)
                c.drawPath(path, stroke)
            }
            if (sad > .01f) {
                stroke.alpha = alpha(sad)
                c.drawLine(ex - side * 7f * u, ey - 11f * u - 4f * u * sad, ex + side * 6f * u, ey - 10f * u, stroke)
            }
        }
        val y = cy + 16f * u
        val w = 11f * u + 2f * u * abs(shown.smile)
        path.reset()
        path.moveTo(cx - w, y)
        path.quadTo(cx, y + 11f * u * shown.smile, cx + w, y)
        stroke.alpha = alpha(1f - mv.yawn)
        c.drawPath(path, stroke)
        if (mv.yawn > .01f) {
            val h = 14f * u * mv.yawn
            stroke.alpha = alpha(mv.yawn)
            oval.set(cx - 6f * u, y + 2f * u - h / 2f, cx + 6f * u, y + 2f * u + h / 2f)
            c.drawOval(oval, stroke)
        }
        c.restore()
    }

    private fun alpha(share: Float) = ((ink ushr 24) * share.coerceIn(0f, 1f)).toInt()

    private companion object {
        const val GLIDE_S = .45f
        const val SOFTNESS = 1.6f
        const val BLEND_S = .3f

        /** Motion clocks run faster than real time (plsV owner picked «ب — زنده»: 1× felt like slow motion). */
        const val SPEED = 2f

        fun moodOf(m: AuraView.Mood) = when (m) {
            AuraView.Mood.CONNECTED, AuraView.Mood.TALKING -> Mood(smile = 1f, joy = 1f, open = 1f, sad = 0f)
            AuraView.Mood.ATTENTION -> Mood(smile = -.45f, joy = 0f, open = .4f, sad = .6f)
            AuraView.Mood.APART -> Mood(smile = -.7f, joy = 0f, open = .75f, sad = 1f)
            AuraView.Mood.WAITING -> Mood(smile = 0f, joy = 0f, open = .9f, sad = 0f)
            AuraView.Mood.QUIET -> Mood(smile = .3f, joy = 0f, open = 1f, sad = 0f)
            AuraView.Mood.RINGING -> Mood(smile = .6f, joy = .6f, open = 1f, sad = 0f)
            AuraView.Mood.HOLD -> Mood(smile = 0f, joy = 0f, open = .5f, sad = 0f)
            AuraView.Mood.ENDED -> Mood(smile = .8f, joy = .5f, open = 1f, sad = 0f)
        }

        fun actsFor(m: AuraView.Mood): FaceActs? = when (m) {
            AuraView.Mood.CONNECTED, AuraView.Mood.TALKING -> FaceActs(Random.nextInt(), busy = false)
            AuraView.Mood.WAITING -> FaceActs(Random.nextInt(), busy = true)
            else -> null
        }

        fun motion(m: AuraView.Mood, t: Float, te: Float, acts: FaceActs?) = base(m, t, te).with(acts?.at(te))

        fun base(m: AuraView.Mood, t: Float, te: Float): Motion = when (m) {
            // Looking for the other phone: a slow pulse, eyes a little up, as if listening.
            AuraView.Mood.WAITING -> {
                val pulse = 1f + .025f * sin(t * 3f)
                Motion(open = .6f, ly = -.15f, sx = pulse, sy = pulse, dy = sin(t * 3f) * .6f)
            }
            AuraView.Mood.CONNECTED, AuraView.Mood.TALKING -> Motion(
                dy = sin(t * 1.4f) * 1.5f, tilt = sin(t * .7f) * 3f,
                open = 1f - .15f * ease((te - FaceActs.BORED_S) / 20f),
            )
            // Something is off (Bluetooth): slowly nods off, startles awake and starts again.
            AuraView.Mood.ATTENTION -> {
                val p = te % 6f
                val drop = ease(p / 4.6f) * (1f - ease((p - 5.2f) / .25f))
                val startle = if (p > 5.2f && p < 5.7f) .5f * sin((p - 5.2f) / .5f * PI.toFloat()) else 0f
                Motion(dy = drop * 5f, tilt = drop * 6f, open = 1f - drop * .8f + startle)
            }
            // Not linked: head down, eyes on the floor, a slow sad sway now and then glancing aside.
            AuraView.Mood.APART -> Motion(
                dy = 3f + sin(t * .6f) * 1f, tilt = sin(t * .35f) * 3f, ly = .45f, lx = glance(t, 7f, 1.6f) * .6f, open = .9f,
            )
            AuraView.Mood.QUIET -> Motion(dy = sin(t * 1.2f) * 1.4f, tilt = sin(t * .5f) * 3f, lx = glance(t, 5.5f, 1.3f))
            // A call is coming in: a quick, eager bounce in time with the light.
            AuraView.Mood.RINGING -> {
                val beat = 1f + .05f * sin(t * 7f)
                Motion(sx = beat, sy = beat, dy = sin(t * 7f) * 1.4f, ly = -.2f, tilt = sin(t * 2.2f) * 4f)
            }
            // On hold: half-closed eyes, a slow sway.
            AuraView.Mood.HOLD -> Motion(dy = sin(t * .8f) * 1.2f, tilt = sin(t * .4f) * 2f, open = .45f)
            // Hung up: says goodbye, the head swaying like a waving hand, with a wink half-way.
            AuraView.Mood.ENDED -> {
                val wave = sin(te * 6f) * (1f - ease(te / 2.6f))
                Motion(tilt = wave * 10f, dx = wave * 2f, dy = -1f, wink = ease((te - .6f) / .3f) * (1f - ease((te - 1.6f) / .3f)))
            }
        }

        fun Motion.with(a: ActiveAct?): Motion {
            if (a == null) return this
            val p = a.p
            val e = ease(p / .2f) * (1f - ease((p - .8f) / .2f))
            val tau = 2f * PI.toFloat()
            return when (a.act) {
                FaceAct.LOOK -> copy(lx = a.side * e, tilt = tilt + a.side * 3f * e, dx = dx + a.side * 1.5f * e)
                FaceAct.LOOK_AROUND -> copy(lx = sin(p * tau) * min(1f, e * 2f), ly = -.3f * e)
                FaceAct.LOOK_UP -> copy(ly = -e, lx = .4f * a.side * e, dy = dy - e)
                FaceAct.WINK -> copy(wink = sin(p * PI.toFloat()))
                FaceAct.HOP -> {
                    val h = sin(p * PI.toFloat())
                    copy(dy = dy - 6f * h, sy = 1f + .06f * h, sx = 1f - .04f * h)
                }
                FaceAct.SWAY -> copy(dx = dx + sin(p * 2f * tau) * 3f * e, tilt = tilt + sin(p * 2f * tau) * 4f * e)
                FaceAct.NOD -> copy(dy = dy + sin(p * 2f * tau) * 1.5f * e)
                FaceAct.YAWN -> {
                    val y = ease(p / .35f) * (1f - ease((p - .7f) / .3f))
                    copy(
                        yawn = y, open = open * (1f - .85f * y), lx = lx * (1f - y), ly = ly * (1f - y) - .3f * y,
                        dy = dy - 2f * y, tilt = tilt * (1f - y) + sin(p * 30f) * .6f * y, sy = sy + .04f * y,
                    )
                }
            }
        }

        fun glance(t: Float, period: Float, hold: Float): Float {
            val p = t % period
            val side = if (floor(t / period).toInt() % 2 == 0) -1f else 1f
            return side * (ease(p / .5f) - ease((p - .5f - hold) / .5f))
        }
    }
}

/** Head offset, tilt (degrees), eye direction (-1..1), extra eye opening, right-eye wink, squash and yawn. */
internal data class Motion(
    val dx: Float = 0f, val dy: Float = 0f, val tilt: Float = 0f, val lx: Float = 0f, val ly: Float = 0f,
    val open: Float = 1f, val wink: Float = 0f, val sx: Float = 1f, val sy: Float = 1f, val yawn: Float = 0f,
) {
    fun mix(to: Motion, s: Float) = Motion(
        lerp(dx, to.dx, s), lerp(dy, to.dy, s), lerp(tilt, to.tilt, s), lerp(lx, to.lx, s), lerp(ly, to.ly, s),
        lerp(open, to.open, s), lerp(wink, to.wink, s), lerp(sx, to.sx, s), lerp(sy, to.sy, s), lerp(yawn, to.yawn, s),
    )
}

internal enum class FaceAct(val dur: Float) { LOOK(4f), LOOK_AROUND(5f), LOOK_UP(3.5f), WINK(1.2f), HOP(1.4f), SWAY(4f), NOD(2.4f), YAWN(7f) }

internal data class ActiveAct(val act: FaceAct, val p: Float, val side: Float)

/**
 * What the face does next, at random gaps, never the same thing twice in a row. Linked: glances, looking around, a
 * sway, a nod, a wink, rarely a hop; after [BORED_S] a yawn now and then. [busy] (still looking for the other phone):
 * only an occasional yawn after [BUSY_BORED_S]. Ask with a non-decreasing te.
 */
internal class FaceActs(seed: Int, private val busy: Boolean) {
    private val rnd = Random(seed)
    private var cur: FaceAct? = null
    private var curStart = 0f
    private var side = 1f
    private var last: FaceAct? = null
    private var sinceYawn = 99
    private var nextStart = if (busy) BUSY_BORED_S else 2.4f + gap()

    private fun gap() = if (busy) 12f + rnd.nextFloat() * 14f else 5f + rnd.nextFloat() * 7f

    private fun pick(at: Float): FaceAct? {
        if (busy) return if (rnd.nextFloat() < .55f) FaceAct.YAWN else null
        val pool = mutableListOf(
            FaceAct.LOOK to 3f, FaceAct.LOOK_AROUND to 2f, FaceAct.LOOK_UP to 1.5f, FaceAct.WINK to 1.5f,
            FaceAct.SWAY to 1.5f, FaceAct.NOD to 1f, FaceAct.HOP to .6f,
        )
        if (at >= BORED_S && sinceYawn >= 2) pool += FaceAct.YAWN to 3f
        pool.removeAll { it.first == last }
        var r = rnd.nextFloat() * pool.sumOf { it.second.toDouble() }.toFloat()
        for ((a, w) in pool) { r -= w; if (r <= 0f) return a }
        return pool.last().first
    }

    fun at(te: Float): ActiveAct? {
        while (true) {
            val a = cur
            if (a != null) {
                if (te < curStart + a.dur) return ActiveAct(a, (te - curStart) / a.dur, side)
                cur = null
                nextStart = curStart + a.dur + gap()
                continue
            }
            if (te < nextStart) return null
            val next = pick(nextStart)
            if (next == null) { nextStart += gap(); continue }
            cur = next; curStart = nextStart; side = if (rnd.nextBoolean()) 1f else -1f
            sinceYawn = if (next == FaceAct.YAWN) 0 else sinceYawn + 1
            last = next
        }
    }

    companion object {
        const val BORED_S = 240f
        const val BUSY_BORED_S = 30f
    }
}

private fun lerp(a: Float, b: Float, s: Float) = a + (b - a) * s

private fun ease(x: Float) = if (x <= 0f) 0f else if (x >= 1f) 1f else x * x * (3f - 2f * x)
