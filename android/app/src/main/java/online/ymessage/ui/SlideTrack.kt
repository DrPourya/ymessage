package online.ymessage.ui

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.animation.OvershootInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.TextView
import online.ymessage.R

/**
 * The iPhone's "slide to answer": a round knob dragged along a glass track. Let go short of the end and it springs
 * back; reach the end and [onDone] runs once. The knob starts at the reading start (right in Persian) and travels to
 * the other end. A screen reader gets a plain button.
 */
internal class SlideTrack(context: Context, backdrop: android.view.View, label: String, knobColor: Int, knobIcon: Int, iconColor: Int, private val onDone: () -> Unit) :
    FrameLayout(context) {
    private val pad = dp(PAD_DP)
    private val knob = ImageView(context).apply {
        setImageResource(knobIcon); imageTintList = ColorStateList.valueOf(iconColor)
        scaleType = ImageView.ScaleType.CENTER_INSIDE; setPadding(dp(18), dp(18), dp(18), dp(18))
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(knobColor) }
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val text = TextView(context).apply {
        text = label; textSize = 17f; typeface = Fonts.regular(context); setTextColor(context.getColor(R.color.text))
        gravity = Gravity.CENTER; importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private var downX = 0f
    private var done = false

    init {
        val knobPx = dp(KNOB_DP)
        // Liquid Glass sampling the screen behind (never this view's ancestor); it takes no touches: [onInterceptTouchEvent].
        addView(Glass.pane(context, backdrop, (knobPx + 2 * pad) / 2f / resources.displayMetrics.density), LayoutParams(-1, -1))
        // CENTER_VERTICAL, not a full height: a wrap-height FrameLayout does not stretch a single match_parent child.
        addView(text, LayoutParams(-1, -2, Gravity.CENTER_VERTICAL).apply { marginStart = knobPx + pad; marginEnd = pad })
        addView(knob, LayoutParams(knobPx, knobPx, Gravity.START or Gravity.CENTER_VERTICAL).apply { setMargins(pad, pad, pad, pad) })
        contentDescription = label
        isClickable = true
    }

    /** +1 when the knob travels right, -1 in a right-to-left layout. */
    private val direction get() = if (layoutDirection == LAYOUT_DIRECTION_RTL) -1f else 1f
    private val travel get() = (width - knob.width - 2 * pad).toFloat().coerceAtLeast(1f)

    /** Library glass consumes every touch: the track handles them all itself. */
    override fun onInterceptTouchEvent(e: MotionEvent): Boolean = !done

    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (done) return false
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (!onKnob(e.x)) return false
                downX = e.x
                knob.animate().cancel()
                parent?.requestDisallowInterceptTouchEvent(true)
            }
            MotionEvent.ACTION_MOVE -> move(((e.x - downX) * direction).coerceIn(0f, travel))
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> release()
        }
        return true
    }

    /** A screen reader's double tap, which no drag reaches. */
    override fun performClick(): Boolean {
        super.performClick()
        if (!done) finish()
        return true
    }

    private fun onKnob(x: Float): Boolean {
        val left = knob.left + knob.translationX - dp(TOUCH_SLOP_DP)
        return x in left..(left + knob.width + 2 * dp(TOUCH_SLOP_DP))
    }

    private fun move(t: Float) {
        knob.translationX = t * direction
        text.alpha = (1f - t / travel * TEXT_FADE).coerceAtLeast(0f)
    }

    private fun release() {
        if (knob.translationX * direction >= travel * DONE_AT) { finish(); return }
        knob.animate().translationX(0f).setDuration(BACK_MS).setInterpolator(OvershootInterpolator(1.2f)).start()
        text.animate().alpha(1f).setDuration(BACK_MS).start()
    }

    private fun finish() {
        done = true
        knob.animate().translationX(travel * direction).setDuration(120).start()
        text.alpha = 0f
        performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
        onDone()
    }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private companion object {
        const val KNOB_DP = 64
        const val PAD_DP = 6
        const val TOUCH_SLOP_DP = 12
        /** How far along counts as done. */
        const val DONE_AT = .85f
        /** The words are gone by the time the knob is past half way. */
        const val TEXT_FADE = 2f
        const val BACK_MS = 350L
    }
}
