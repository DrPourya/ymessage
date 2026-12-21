package online.ymessage.ui

import online.ymessage.audio.VoiceLevel
import android.annotation.TargetApi
import android.app.ActivityManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RenderNode
import android.graphics.Shader
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.view.View
import android.widget.FrameLayout
import online.ymessage.R
import kotlin.math.min

/**
 * The plsV light behind every screen: it breathes, eases between moods, plays a ring when the phones link or part and,
 * with [face], shows the soft face that tells how the link to the other phone is doing. Android 13+ draws the real
 * shader at a third of the size (it is all soft light, so nobody sees the difference); older phones get a gradient in
 * the same colours. On weak phones, or with system animations off, it is a still picture. The halo («ویلی»)
 * is the plsV one as it is, with its own soft fall-off around [anchor]: never clip or mask it. Home and the call show it
 * large; the other screens keep a small one, [scale] down, beside their title.
 */
internal class AuraView(context: Context) : View(context) {
    /** [APART]: not linked to the other phone (red and sad, as the owner asked). */
    enum class Mood { QUIET, WAITING, CONNECTED, ATTENTION, APART, RINGING, TALKING, HOLD, ENDED }

    var mood = Mood.QUIET
        set(value) { if (field != value) { field = value; target = auraTarget(value); invalidate() } }

    /** The view the light sits behind; without one it rests near the top of the screen. */
    var anchor: View? = null
        set(value) { field = value; invalidate() }

    /** Draw the face on the light (Home only). */
    var face = false
        set(value) { field = value; invalidate() }

    /** The light's size against the screen's width: 1 is Home's. */
    var scale = 1f
        set(value) { field = value; invalidate() }

    /** How the rim answers the call's two voices while it talks ([VoiceLevel]); null: no rim. */
    var dance: CallDance? = null
        set(value) { field = value; rim = value?.let(::VoiceRim); invalidate() }
    private var rim: VoiceRim? = null

    /** A one-off ring from the light, for something that just happened (a key press, mute). */
    fun ripple() {
        if (still) return
        engine.fx.start(AuraFx.CONNECT, (SystemClock.uptimeMillis() - born) / 1000f)
        invalidate()
    }

    private val background = context.getColor(R.color.background)
    private val light = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK != Configuration.UI_MODE_NIGHT_YES
    private val animatorsOff = Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
    private var lastDiag = 0L
    private val still = animatorsOff || context.getSystemService(ActivityManager::class.java).isLowRamDevice
    private val engine = AuraEngine().apply { fxEnabled = !animatorsOff }
    private var target = auraTarget(mood)
    // A shader that fails to compile on some GPU falls back to the gradient instead of crashing the call screen.
    private val painter: Painter = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
        runCatching { ShaderPainter(rgb(background), light) }.onFailure { android.util.Log.e(DIAG_TAG, "aura shader failed", it) }.getOrNull() else null)
        ?: GradientPainter(light)
    private val faceDrawer = AuraFace(light)
    private val here = IntArray(2)
    private val there = IntArray(2)
    private var lastFrame = 0L
    private val born = SystemClock.uptimeMillis()

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** True while another screen covers this one: the last frame stays, no new ones are drawn. */
    var held = false
        set(value) {
            field = value
            if (value) return
            if (lastFrame != 0L) lastFrame = SystemClock.uptimeMillis()   // goes on from the held frame, without a jump
            invalidate()
        }

    override fun onDraw(canvas: Canvas) {
        canvas.drawColor(background)
        if (anchor?.isAttachedToWindow != true) return
        val nowMs = SystemClock.uptimeMillis()
        val dt = if (lastFrame == 0L || still) 10f else min(.1f, (nowMs - lastFrame) / 1000f)
        lastFrame = nowMs
        val now = (nowMs - born) / 1000f
        engine.step(dt, now, mood, target)
        val (ax, ay, size) = centre()
        val x = ax
        val y = ay
        val talking = !still && mood == Mood.TALKING
        rim?.step(if (talking) VoiceLevel.far else 0f, if (talking) VoiceLevel.near else 0f, dt, now)
        painter.draw(canvas, engine, width, height, x, y, scale, rim)
        rim?.let { diagnose(nowMs, it) }
        if (face) faceDrawer.draw(canvas, x, y, size * .53f, now, mood, still)
        if (!still && !held) postInvalidateDelayed(if (engine.settled && !face) 50 else 33)
    }

    /** Once a second while a rim is on: what Willy is drawn with and the voice levels it gets, for «کپی گزارش ویلی». */
    private fun diagnose(nowMs: Long, rim: VoiceRim) {
        if (nowMs - lastDiag < 1000) return
        lastDiag = nowMs
        android.util.Log.i(DIAG_TAG, "painter=${painter.javaClass.simpleName} style=${rim.style} mood=$mood still=$still " +
            "in far=%.2f near=%.2f frames far=${VoiceLevel.farFrames} near=${VoiceLevel.nearFrames} rim far=%.2f near=%.2f size=${width}x$height"
                .format(VoiceLevel.far, VoiceLevel.near, rim.far, rim.near))
    }

    /** Centre and width of the anchor, in this view's coordinates. */
    private fun centre(): Triple<Float, Float, Float> {
        val a = anchor?.takeIf { it.isAttachedToWindow } ?: return Triple(width / 2f, height * .12f, width * .5f)
        getLocationInWindow(here); a.getLocationInWindow(there)
        return Triple(there[0] - here[0] + a.width / 2f, there[1] - here[1] + a.height / 2f, a.width.toFloat())
    }

    private interface Painter {
        fun draw(canvas: Canvas, engine: AuraEngine, w: Int, h: Int, cx: Float, cy: Float, scale: Float, rim: VoiceRim?)
    }

    /** The shader into a layer a third of the screen's size, scaled up with filtering. */
    @TargetApi(Build.VERSION_CODES.TIRAMISU)
    private class ShaderPainter(bg: FloatArray, light: Boolean) : Painter {
        private val aura = AuraShader(bg, light)
        private val paint = Paint().apply { shader = aura.shader }
        private val node = RenderNode("aura").apply { setUseCompositingLayer(true, null) }

        override fun draw(canvas: Canvas, engine: AuraEngine, w: Int, h: Int, cx: Float, cy: Float, scale: Float, rim: VoiceRim?) {
            if (!canvas.isHardwareAccelerated) return
            val lw = (w / SCALE).coerceAtLeast(1)
            val lh = (h / SCALE).coerceAtLeast(1)
            node.setPosition(0, 0, lw, lh)
            aura.update(engine, lw.toFloat(), lh.toFloat(), cx / SCALE, cy / SCALE, scale, rim)
            node.beginRecording(lw, lh).drawPaint(paint)
            node.endRecording()
            canvas.save()
            canvas.scale(w / lw.toFloat(), h / lh.toFloat())
            canvas.drawRenderNode(node)
            canvas.restore()
        }

        private companion object { const val SCALE = 3 }
    }

    /** Before Android 13: a radial glow in the light's current colours, breathing with it. */
    private class GradientPainter(private val light: Boolean) : Painter {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.DITHER_FLAG)

        override fun draw(canvas: Canvas, engine: AuraEngine, w: Int, h: Int, cx: Float, cy: Float, scale: Float, rim: VoiceRim?) {
            val c = engine.cur
            val breath = 1f + c.breath * kotlin.math.sin(engine.bp * 2f * Math.PI.toFloat())
            val r = min(w, h) * scale * (c.radius * 1.9f + .25f) * breath * engine.fx.energy
            val strength = c.energy * (1f - c.dim * .6f) * (if (light) .55f else .75f)
            val inner = argb(strength, c.a)
            val outer = argb(strength * .45f, c.b)
            paint.shader = RadialGradient(cx, cy, r, intArrayOf(inner, outer, outer and 0xFFFFFF), floatArrayOf(0f, .45f, 1f), Shader.TileMode.CLAMP)
            canvas.drawCircle(cx, cy, r, paint)
        }

        private fun argb(alpha: Float, rgb: FloatArray) = Color.argb(
            (alpha.coerceIn(0f, 1f) * 255).toInt(), (rgb[0] * 255).toInt(), (rgb[1] * 255).toInt(), (rgb[2] * 255).toInt(),
        )
    }

    companion object {
        const val DIAG_TAG = "Willy"

        private fun rgb(color: Int) = floatArrayOf(Color.red(color) / 255f, Color.green(color) / 255f, Color.blue(color) / 255f)

        /** [content] drawn over [aura]. */
        fun under(content: View, aura: View): View = FrameLayout(content.context).apply {
            addView(aura, FrameLayout.LayoutParams(-1, -1))
            addView(content, FrameLayout.LayoutParams(-1, -1))
        }
    }
}
