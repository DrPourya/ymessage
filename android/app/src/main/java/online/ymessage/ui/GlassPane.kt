package online.ymessage.ui

import android.animation.ValueAnimator
import android.annotation.TargetApi
import android.content.Context
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.LinearGradient
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RadialGradient
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.RenderEffect
import android.graphics.RenderNode
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.Drawable
import android.os.Build
import android.view.View
import android.view.ViewOutlineProvider
import android.view.ViewTreeObserver
import android.widget.FrameLayout
import online.ymessage.R

/**
 * Liquid glass over [source] (a sibling drawn under this pane), for the floating controls only (bars, keypad), never for
 * content: what lies behind is blurred and made a little more vivid, washed with a light tint, lit from the top and rimmed
 * with a line that is bright at the top and bottom edges and faint at the sides, and the pane floats on a soft shadow.
 * Android 12+ blurs for real; older phones get the tint alone, a little thicker. The blur is recorded again only when
 * something scrolls or the layout changes, not every frame. [top] and [bottom] are the corner radii in dp.
 */
internal class GlassPane(context: Context, private val source: View, top: Float, bottom: Float = top) : FrameLayout(context) {
    private val density = resources.displayMetrics.density
    private val radii = floatArrayOf(top, top, top, top, bottom, bottom, bottom, bottom).map { it * density }.toFloatArray()
    private val tint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = context.getColor(R.color.glass) }
    private val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = EDGE_DP * density }
    private val shine = Paint(Paint.ANTI_ALIAS_FLAG)
    private val shape = Path()
    private val box = RectF()
    private val blur: Backdrop? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Backdrop(BLUR_DP * density, radii[0], BAND_DP * density) else null
    private val onScroll = ViewTreeObserver.OnScrollChangedListener { invalidate() }
    private val onLayout = ViewTreeObserver.OnGlobalLayoutListener { invalidate() }

    init {
        setWillNotDraw(false)
        if (blur == null) tint.alpha = minOf(255, tint.alpha + 90)
        elevation = SHADOW_DP * density
        outlineProvider = object : ViewOutlineProvider() {
            // A pane flat at the bottom (the keypad) carries its rounded shadow past the screen's edge.
            override fun getOutline(view: View, outline: Outline) =
                outline.setRoundRect(0, 0, view.width, view.height + if (radii[4] == 0f) radii[0].toInt() else 0, radii[0])
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (blur == null) return
        viewTreeObserver.addOnScrollChangedListener(onScroll)
        viewTreeObserver.addOnGlobalLayoutListener(onLayout)
    }

    override fun onDetachedFromWindow() {
        viewTreeObserver.removeOnScrollChangedListener(onScroll)
        viewTreeObserver.removeOnGlobalLayoutListener(onLayout)
        super.onDetachedFromWindow()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        box.set(0f, 0f, w.toFloat(), h.toFloat())
        blur?.resize(w, h)
        shape.reset(); shape.addRoundRect(box, radii, Path.Direction.CW)
        edge.shader = context.rimShader(0f, h.toFloat())
        shine.shader = LinearGradient(0f, 0f, 0f, minOf(h.toFloat(), 40f * density), context.getColor(R.color.glass_shine), 0, Shader.TileMode.CLAMP)
    }

    override fun onDraw(canvas: Canvas) {
        canvas.save()
        canvas.clipPath(shape)
        if (blur != null && canvas.isHardwareAccelerated) blur.draw(canvas, this, source)
        canvas.drawPath(shape, tint)
        canvas.drawRect(box, shine)
        canvas.drawPath(shape, edge)
        canvas.restore()
    }

    /** The part of [source] under the pane, re-recorded each frame and blurred by the render thread. */
    @TargetApi(Build.VERSION_CODES.S)
    private class Backdrop(private val radius: Float, private val corner: Float, private val band: Float) {
        private val node = RenderNode("glass")
        private val lens = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) RuntimeShader(LENS) else null

        init { setEffect() }

        /** Blur and richer colour first, then (Android 13+) the lens that bends what lies near the rim. */
        private fun setEffect() {
            val vivid = ColorMatrixColorFilter(ColorMatrix().apply { setSaturation(SATURATION) })
            val soft = RenderEffect.createChainEffect(RenderEffect.createColorFilterEffect(vivid), RenderEffect.createBlurEffect(radius, radius, Shader.TileMode.CLAMP))
            node.setRenderEffect(if (lens == null) soft else RenderEffect.createChainEffect(RenderEffect.createRuntimeShaderEffect(lens, "content"), soft))
        }

        fun resize(w: Int, h: Int) {
            lens ?: return
            lens.setFloatUniform("uSize", w.toFloat(), h.toFloat()); lens.setFloatUniform("uR", corner); lens.setFloatUniform("uBand", band)
            setEffect()
        }
        private val at = IntArray(2)
        private val from = IntArray(2)

        fun draw(canvas: Canvas, pane: View, source: View) {
            pane.getLocationInWindow(at); source.getLocationInWindow(from)
            node.setPosition(0, 0, pane.width, pane.height)
            val rc = node.beginRecording()
            rc.translate((from[0] - at[0]).toFloat(), (from[1] - at[1]).toFloat())
            source.draw(rc)
            node.endRecording()
            canvas.drawRenderNode(node)
        }
    }

    private companion object {
        /** Liquid glass: inside a band along the rim the picture behind is pulled toward the rim, a little more for red and blue. */
        const val LENS = """
uniform shader content;
uniform float2 uSize;
uniform float uR;
uniform float uBand;
half4 main(float2 p) {
    float2 c = uSize * 0.5;
    float2 q = abs(p - c) - (c - uR);
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - uR;
    float bend = pow(1.0 - clamp(-d / uBand, 0.0, 1.0), 2.0);
    float2 dir = normalize(p - c + 0.0001);
    float2 s = dir * bend * uBand;
    return half4(content.eval(p - s * 1.0).r, content.eval(p - s * 0.85).g, content.eval(p - s * 0.7).b, content.eval(p - s * 0.85).a);
}
"""
        const val BAND_DP = 22f
        const val BLUR_DP = 14f
        const val SATURATION = 1.6f
        const val SHADOW_DP = 6f
        const val EDGE_DP = 1.5f
    }
}

/** A glass key or card without blur (keys, call buttons): see [GlassKey]. */
internal fun Context.glassFill(shape: Int, radius: Float = 0f) = GlassKey(this, shape == GradientDrawable.OVAL, radius)

/** The rim of a glass shape [h] tall: bright at the top, faint along the sides, half as bright at the bottom. */
internal fun Context.rimShader(top: Float, h: Float): Shader {
    val line = getColor(R.color.glass_edge)
    fun part(div: Int) = (line ushr 24) / div shl 24 or (line and 0xFFFFFF)
    return LinearGradient(0f, top, 0f, top + h, intArrayOf(line, part(5), part(5), part(2)), floatArrayOf(0f, .3f, .7f, 1f), Shader.TileMode.CLAMP)
}

/**
 * Liquid glass without blur, for keys and buttons: a frosted fill, the rim of [rimShader], a shine from the top and,
 * while pressed, light that wells up under the finger, follows it and fades out after the release.
 */
internal class GlassKey(
    private val context: Context, private val oval: Boolean, private val radius: Float, fillColor: Int = context.getColor(R.color.key),
) : Drawable() {
    private val density = context.resources.displayMetrics.density
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fillColor }
    private val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = RIM_DP * density }
    private val shine = Paint(Paint.ANTI_ALIAS_FLAG)
    private val glow = Paint(Paint.ANTI_ALIAS_FLAG)
    private val glowColor = context.getColor(R.color.glass_glow)
    private val shape = Path()
    private val box = RectF()
    private var hotX = 0f
    private var hotY = 0f
    private var lit = 0f
    private var pressed = false
    private val fade = ValueAnimator().apply { addUpdateListener { lit = it.animatedValue as Float; invalidateSelf() } }

    override fun onBoundsChange(b: Rect) {
        val inset = rim.strokeWidth / 2
        box.set(b); box.inset(inset, inset)
        shape.reset()
        if (oval) shape.addOval(box, Path.Direction.CW) else shape.addRoundRect(box, radius, radius, Path.Direction.CW)
        rim.shader = context.rimShader(box.top, box.height())
        shine.shader = LinearGradient(0f, box.top, 0f, box.top + box.height() * .55f, context.getColor(R.color.glass_shine), 0, Shader.TileMode.CLAMP)
        hotX = box.centerX(); hotY = box.centerY()
    }

    override fun draw(canvas: Canvas) {
        canvas.drawPath(shape, fill)
        if (lit > 0f) {
            glow.shader = RadialGradient(hotX, hotY, box.width() * GLOW_REACH, glowColor, 0, Shader.TileMode.CLAMP)
            glow.alpha = (lit * 255).toInt()
            canvas.save(); canvas.clipPath(shape); canvas.drawPaint(glow); canvas.restore()
        }
        canvas.drawPath(shape, shine)
        canvas.drawPath(shape, rim)
    }

    override fun isStateful() = true

    override fun onStateChange(state: IntArray): Boolean {
        val now = android.R.attr.state_pressed in state
        if (now == pressed) return false
        pressed = now
        fade.cancel()
        fade.setFloatValues(lit, if (now) 1f else 0f)
        fade.duration = if (now) GLOW_IN_MS else GLOW_OUT_MS
        fade.start()
        return true
    }

    override fun setHotspot(x: Float, y: Float) {
        hotX = x; hotY = y
        if (lit > 0f) invalidateSelf()
    }

    override fun setAlpha(alpha: Int) { fill.alpha = alpha; invalidateSelf() }
    override fun setColorFilter(filter: ColorFilter?) { fill.colorFilter = filter; invalidateSelf() }
    @Deprecated("Deprecated in Java") override fun getOpacity() = PixelFormat.TRANSLUCENT

    override fun getOutline(outline: Outline) {
        if (oval) outline.setOval(bounds) else outline.setRoundRect(bounds, radius)
    }

    private companion object {
        const val RIM_DP = 1.2f
        const val GLOW_REACH = .75f
        const val GLOW_IN_MS = 110L
        const val GLOW_OUT_MS = 450L
    }
}
