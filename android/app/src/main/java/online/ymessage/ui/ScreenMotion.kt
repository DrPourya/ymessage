package online.ymessage.ui

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.app.Activity
import android.content.Intent
import android.os.Build
import android.view.View
import android.view.ViewAnimationUtils
import android.view.ViewTreeObserver
import android.view.animation.PathInterpolator
import online.ymessage.R

/** Soft zoom-and-fade between the app's screens and between the dialer's tabs. */
internal object ScreenMotion {
    private val EASE = PathInterpolator(.2f, 0f, 0f, 1f)
    private val SINK = PathInterpolator(.4f, 0f, 1f, 1f)
    private const val PAGE_MS = 320L
    private const val LEAVE_MS = 180L
    private const val REVEAL_MS = 420L
    private const val X = "reveal_x"
    private const val Y = "reveal_y"

    /** In onCreate: this screen opens and closes with the zoom-and-fade. */
    fun screen(a: Activity) {
        if (Build.VERSION.SDK_INT >= 34) {
            a.overrideActivityTransition(Activity.OVERRIDE_TRANSITION_OPEN, R.anim.motion_enter, R.anim.motion_exit)
            a.overrideActivityTransition(Activity.OVERRIDE_TRANSITION_CLOSE, R.anim.motion_back_enter, R.anim.motion_back_exit)
        } else {
            @Suppress("DEPRECATION") a.overridePendingTransition(R.anim.motion_enter, R.anim.motion_exit)
        }
    }

    /** After finish(), below Android 14 (where [screen] covers it). */
    fun closed(a: Activity) {
        if (Build.VERSION.SDK_INT < 34) @Suppress("DEPRECATION") a.overridePendingTransition(R.anim.motion_back_enter, R.anim.motion_back_exit)
    }

    /** A page that just became visible rises into place. */
    fun page(v: View) {
        v.alpha = 0f; v.scaleX = .97f; v.scaleY = .97f; v.translationY = drop(v)
        v.animate().alpha(1f).scaleX(1f).scaleY(1f).translationY(0f).setDuration(PAGE_MS).setInterpolator(EASE).start()
    }

    /** The reverse of [page]: the page sinks and fades, then [then] runs (not if the motion is cancelled). */
    fun leave(v: View, then: () -> Unit = {}) {
        v.animate().alpha(0f).scaleX(.97f).scaleY(.97f).translationY(drop(v)).setDuration(LEAVE_MS)
            .setInterpolator(SINK).withEndAction(then).start()
    }

    /** Puts a page that [leave] moved back in place, unseen. */
    fun settle(v: View) {
        v.animate().cancel()
        v.alpha = 1f; v.scaleX = 1f; v.scaleY = 1f; v.translationY = 0f
    }

    private fun drop(v: View) = v.resources.displayMetrics.density * 12

    /** Opens [target] as a circle growing out of [from] (a round button), over this screen. */
    fun revealFrom(from: View, target: Class<*>) {
        val a = from.context as Activity
        val (x, y) = centre(from)
        a.startActivity(Intent(a, target).putExtra(X, x).putExtra(Y, y), still(a))
    }

    /** In onCreate after setContentView: grows [root] out of the point [revealFrom] gave; false if not opened that way. */
    fun grow(a: Activity, root: View): Boolean {
        val x = a.intent.getIntExtra(X, -1)
        val y = a.intent.getIntExtra(Y, -1)
        a.intent.removeExtra(X); a.intent.removeExtra(Y)
        if (x < 0 || y < 0) { opaque(a); return false }
        if (Build.VERSION.SDK_INT >= 34) a.overrideActivityTransition(Activity.OVERRIDE_TRANSITION_OPEN, 0, 0)
        else @Suppress("DEPRECATION") a.overridePendingTransition(0, 0)
        root.visibility = View.INVISIBLE
        root.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                root.viewTreeObserver.removeOnPreDrawListener(this)
                root.visibility = View.VISIBLE
                circle(root, x, y, 0f, reach(root, x, y)) {}
                return false
            }
        })
        return true
    }

    /** The reverse of [grow]: [root] shrinks into [to] with Home, kept drawn below, showing around it, then [then] runs. */
    fun shrink(root: View, to: View, then: () -> Unit) {
        val (x, y) = centre(to)
        circle(root, x, y, reach(root, x, y), 0f) { root.visibility = View.INVISIBLE; then() }
    }

    /** Starts a screen with no window animation of its own, so only the circle moves. */
    fun still(a: Activity): android.os.Bundle = android.app.ActivityOptions.makeCustomAnimation(a, 0, 0).toBundle()

    /** True when this screen was opened by [revealFrom]: then [screen] must not run, or both motions play. */
    fun revealing(a: Activity) = a.intent.hasExtra(X)

    /** Leaves no window transition when this screen goes, after [shrink]. */
    fun quiet(a: Activity) {
        if (Build.VERSION.SDK_INT >= 34) a.overrideActivityTransition(Activity.OVERRIDE_TRANSITION_CLOSE, 0, 0)
        @Suppress("DEPRECATION") a.overridePendingTransition(0, 0)
    }

    /** Not opened over Home: nothing of ours below to show through (Android 11+; older ones stay see-through). */
    private fun opaque(a: Activity) {
        if (Build.VERSION.SDK_INT >= 30) a.setTranslucent(false)
    }

    private fun circle(v: View, x: Int, y: Int, from: Float, to: Float, end: () -> Unit) =
        ViewAnimationUtils.createCircularReveal(v, x, y, from, to).apply {
            duration = REVEAL_MS; interpolator = EASE
            addListener(object : AnimatorListenerAdapter() { override fun onAnimationEnd(animation: Animator) = end() })
        }.start()

    private fun centre(v: View): Pair<Int, Int> {
        val at = IntArray(2).also(v::getLocationInWindow)
        return at[0] + v.width / 2 to at[1] + v.height / 2
    }

    private fun reach(v: View, x: Int, y: Int) =
        Math.hypot(maxOf(x, v.width - x).toDouble(), maxOf(y, v.height - y).toDouble()).toFloat()
}
