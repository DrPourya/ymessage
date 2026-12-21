package online.ymessage.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Outline
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import online.ymessage.R
import com.example.liquidglass.LiquidGlassTabBar
import com.example.liquidglass.LiquidGlassView

/**
 * iOS 26's Liquid Glass from github.com/QWEA0/Liquid-Glass-Android (MIT): glass that blurs and bends what lies under it
 * and, when pressed, swells under the finger. The library needs Android 7 and its native blur, which unit tests lack;
 * there the app's own [GlassPane] stands in, and a tinted pane becomes a plain pill in its colour.
 */
internal object Glass {
    val on = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && Build.FINGERPRINT != "robolectric"

    private const val LIFT_DP = 10f

    /**
     * A pane of glass over [backdrop] (a view drawn under it, or an ancestor), [radiusDp] round. [tint] colours the
     * glass (its alpha is the strength); [press] makes it a control that swells when touched; [overLight] keeps it
     * redrawing, for a pane over Willy's moving light (otherwise it would show the page as it was before the light).
     */
    fun pane(
        context: Context, backdrop: View, radiusDp: Float, tint: Int = Color.TRANSPARENT, press: Boolean = false,
        overLight: Boolean = false,
    ): FrameLayout {
        val pane = if (!on) fallback(context, backdrop, radiusDp, tint) else (if (overLight) LightGlass(context) else LiquidGlassView(context)).apply {
            backdropSource = backdrop
            cornerRadius = radiusDp * resources.displayMetrics.density
            glassTint = if (Color.alpha(tint) == 0) context.getColor(R.color.glass) else tint
            // The library swells the glass inside the pane's own bounds, which cut it flat: the whole view swells instead.
            enablePressEffect = false
            enableDynamicBackground = overLight
            // The glass samples its backdrop on every scrolled frame: these keep that within a frame's time.
            enableOptimizedCapture = true
            enableChromaticDispersion = false
            enableSensorHighlight = false
            highQualityBlur = false
        }
        if (press) pane.swellsWhenPressed()
        return pane
    }

    /** A pane over Willy's light, which redraws itself as long as the light moves. */
    private class LightGlass(context: Context) : LiquidGlassView(context)

    /** The light under the panes in [v] stopped or moves again: so does their redrawing. */
    fun hold(v: View, held: Boolean) {
        if (v is LightGlass) v.enableDynamicBackground = !held
        else if (v is ViewGroup) for (i in 0 until v.childCount) hold(v.getChildAt(i), held)
    }

    private fun View.swellsWhenPressed() {
        pressable(Press.GLASS)
        addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(v: View) = letSwell(v)
            override fun onViewDetachedFromWindow(v: View) = Unit
        })
    }

    /**
     * A floating pane (a tab bar, a lone button) over a plain page: light glass on a light page has nothing to bend, so
     * it is lifted with the system's own shadow, which, unlike the library's, falls outside the pane's bounds.
     */
    fun lift(v: View, radiusDp: Float) {
        val r = radiusDp * v.resources.displayMetrics.density
        v.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) = outline.setRoundRect(0, 0, view.width, view.height, r)
        }
        v.elevation = LIFT_DP * v.resources.displayMetrics.density
    }

    /** The theme is light: the library's widgets then draw dark labels. Its own `overLight` would darken the glass. */
    fun lightTheme(context: Context) =
        context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK != Configuration.UI_MODE_NIGHT_YES

    private fun fallback(context: Context, backdrop: View, radiusDp: Float, tint: Int): FrameLayout {
        if (Color.alpha(tint) == 0) return GlassPane(context, backdrop, radiusDp)
        return FrameLayout(context).apply {
            background = GradientDrawable().apply { setColor(tint or OPAQUE); cornerRadius = radiusDp * resources.displayMetrics.density }
        }
    }

    /** Glass swells past its own bounds when pressed: the parents up to [levels] above stop clipping it. */
    fun letSwell(v: View, levels: Int = 3) {
        var p = v.parent
        repeat(levels) {
            val g = p as? ViewGroup ?: return
            g.clipChildren = false; g.clipToPadding = false
            p = g.parent
        }
    }

    /**
     * A long press on a pane: library glass takes every touch itself and never long-clicks, so the press is timed here,
     * and after it fires the lift springs the glass back without a tap.
     */
    @SuppressLint("ClickableViewAccessibility")
    fun onHold(pane: View, then: () -> Unit) {
        if (pane !is LiquidGlassView) { pane.setOnLongClickListener { then(); true }; return }
        var held = false
        val fire = Runnable { held = true; pane.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS); then() }
        pane.setOnTouchListener { v, e ->
            v.followPress(e, Press.GLASS)
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { held = false; v.postDelayed(fire, ViewConfiguration.getLongPressTimeout().toLong()) }
                MotionEvent.ACTION_MOVE -> if (e.x !in 0f..v.width.toFloat() || e.y !in 0f..v.height.toFloat()) v.removeCallbacks(fire)
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    v.removeCallbacks(fire)
                    if (held && e.actionMasked == MotionEvent.ACTION_UP) {
                        val cancel = MotionEvent.obtain(e).apply { setAction(MotionEvent.ACTION_CANCEL) }
                        v.onTouchEvent(cancel)
                        cancel.recycle()
                        return@setOnTouchListener true
                    }
                }
            }
            false
        }
    }

    /** The library's tab bar draws its labels in the system font: this puts the app's own on them. */
    fun useAppFont(v: View) {
        if (v is TextView) v.typeface = Fonts.bold(v.context)
        if (v is ViewGroup) for (i in 0 until v.childCount) useAppFont(v.getChildAt(i))
    }

    private const val OPAQUE = 0xFF shl 24
}

/** The library's tab bar, told the theme up front: by itself it learns it only from its adaptive tint, which darkens the glass. */
internal class GlassTabBar(context: Context) : LiquidGlassTabBar(context) {
    init {
        onAppearanceChanged(Glass.lightTheme(context))
        // That call also turns the selection droplet to its dark "over light" glass: the droplet becomes iOS's pill instead.
        for (droplet in droplets()) { droplet.overLight = false; droplet.glassTint = context.getColor(R.color.tab_pill) }
    }

    /** iOS's colours, which the library cannot be told: the tab at [selected] in [chosen], the others in [rest]. */
    fun paint(selected: Int, chosen: Int, rest: Int) {
        val row = (0 until childCount).map(::getChildAt).firstOrNull { it is LinearLayout } as? ViewGroup ?: return
        for (i in 0 until row.childCount) {
            val tab = row.getChildAt(i) as? ViewGroup ?: continue
            val color = if (i == selected) chosen else rest
            for (j in 0 until tab.childCount) when (val v = tab.getChildAt(j)) {
                is ImageView -> v.imageTintList = ColorStateList.valueOf(color)
                is TextView -> v.setTextColor(color)
            }
        }
        droplets().forEach { it.invalidate() }   // the droplet bends a picture of the row: it must take a new one
    }

    /** Puts the pill on [tab] at once: the public setter always slides it there, which a screen just opened must not show. */
    fun jumpTo(tab: Int) {
        runCatching {
            LiquidGlassTabBar::class.java.getDeclaredMethod("selectTab", Int::class.javaPrimitiveType, Boolean::class.javaPrimitiveType)
                .apply { isAccessible = true }.invoke(this, tab, false)
        }.onFailure { selectedIndex = tab }
    }

    private fun droplets() = (0 until childCount).mapNotNull { getChildAt(it) as? LiquidGlassView }
}
