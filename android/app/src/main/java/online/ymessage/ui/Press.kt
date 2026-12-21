package online.ymessage.ui

import android.annotation.SuppressLint
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.animation.DecelerateInterpolator
import android.view.animation.OvershootInterpolator

/**
 * Touch feedback that keeps the control's own shape, as on the iPhone: held, it sinks a little and dims (glass swells
 * instead); let go, it springs back. It replaces Android's rectangular highlight, which ignored round keys and rounded cards.
 */
internal enum class Press(val scale: Float, val alpha: Float, val haptic: Boolean) {
    /** Round keys and buttons: a clear press with a tick under the finger. */
    BUTTON(.9f, .78f, true),
    /** Liquid glass keys: they swell a little under the finger, as iOS 26 glass does, and spring back. */
    GLASS(1.08f, 1f, true),
    /** Cards and tiles: they give a little. */
    CARD(.97f, .85f, false),
    /** List rows: they only dim, rows must not move while the list scrolls. */
    ROW(1f, .55f, false),
}

/** [shown] is the part that moves: the circle of a button with its label under it, so the label stays put. */
@SuppressLint("ClickableViewAccessibility")
internal fun View.pressable(kind: Press = Press.BUTTON, shown: View = this) {
    isClickable = true
    // Returns false: the view still gets the touch and runs its click and long press.
    setOnTouchListener { v, e -> if (v.isEnabled) v.followPress(e, kind, shown); false }
}

/** The press feedback for one touch event, for a view whose touch listener does more than [pressable]'s. */
internal fun View.followPress(e: MotionEvent, kind: Press, shown: View = this) {
    when (e.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
            if (kind.haptic) performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
            shown.animate().scaleX(kind.scale).scaleY(kind.scale).alpha(kind.alpha)
                .setDuration(PRESS_MS).setInterpolator(DecelerateInterpolator()).start()
        }
        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
            shown.animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(RELEASE_MS).setInterpolator(OvershootInterpolator(2.5f)).start()
    }
}

private const val PRESS_MS = 90L
private const val RELEASE_MS = 280L
