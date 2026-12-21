package online.ymessage.ui

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import online.ymessage.R
import com.example.liquidglass.LiquidGlassTabBar.TabItem

/**
 * iOS 26's floating bottom, the same in both halves of the app: a glass tab bar whose chosen tab sits on a pill, and
 * apart from it a round glass button (where iOS puts Search) to the other half. The dialer and the link screens place
 * it identically: [HEIGHT_DP] tall, [SIDE_DP] from the sides, [GAP_DP] above the navigation bar.
 */
internal class FloatingTabs(
    private val context: Context,
    private val backdrop: View,
    private val items: List<Pair<Int, Int>>,
    round: Pair<Int, Int>,
    onRound: () -> Unit,
    private val onTab: (Int) -> Unit,
) {
    private val tabs = ArrayList<LinearLayout>()
    private var liquid: GlassTabBar? = null
    /** Red dots over tabs (as iOS's badge without a number), by tab index. */
    private val dots = HashMap<Int, View>()
    private val bar = FrameLayout(context).apply {
        clipChildren = false
        addView(if (Glass.on) liquidBar() else drawnBar(), FrameLayout.LayoutParams(-1, -1))
        addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> placeDots() }
    }

    lateinit var round: View
        private set

    val view: LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.HORIZONTAL
        clipChildren = false   // the glass's shadows fall outside the bar
        addView(bar, LinearLayout.LayoutParams(0, -1, 1f))
        addView(roundButton(round, onRound).also { this@FloatingTabs.round = it }, LinearLayout.LayoutParams(context.dp(HEIGHT_DP), context.dp(HEIGHT_DP)).apply {
            marginStart = context.dp(12)
        })
    }

    /** Moves the pill to [tab]; with [slide] false it is simply there, as on a screen that just opened. */
    fun select(tab: Int, slide: Boolean = true) {
        liquid?.let { if (slide) it.selectedIndex = tab else it.jumpTo(tab) }
        paint(tab)
    }

    /** Shows or hides the dot on [tab]: something new waits there. */
    fun setDot(tab: Int, on: Boolean) {
        val dot = dots[tab] ?: if (!on) return else View(context).apply {
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(context.getColor(R.color.bad)) }
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            translationZ = context.dp(24).toFloat()   // the glass is lifted by its shadow; a flat dot would sit under it
            bar.addView(this, FrameLayout.LayoutParams(context.dp(DOT_DP), context.dp(DOT_DP), Gravity.TOP or Gravity.LEFT))
            dots[tab] = this
        }
        dot.visibility = if (on) View.VISIBLE else View.GONE
        placeDots()
    }

    /** Each dot by its tab's icon, up and to the outer side, the tabs sharing the bar equally (mirrored right to left). */
    private fun placeDots() {
        val w = bar.width.takeIf { it > 0 } ?: return
        val rtl = bar.layoutDirection == View.LAYOUT_DIRECTION_RTL
        for ((i, dot) in dots) {
            val slot = if (rtl) items.size - 1 - i else i
            val centre = w * (slot + 0.5f) / items.size
            dot.translationX = centre + context.dp(DOT_OFFSET_DP) - context.dp(DOT_DP) / 2f
            dot.translationY = context.dp(DOT_TOP_DP).toFloat()
        }
    }

    /** iOS's colours: the chosen tab blue, the others in the text colour. */
    fun paint(shown: Int) {
        val blue = context.getColor(R.color.tab_chosen)
        val rest = context.getColor(R.color.text)
        liquid?.paint(shown, blue, rest)
        tabs.forEachIndexed { i, t ->
            val color = if (i == shown) blue else rest
            (t.getChildAt(0) as ImageView).imageTintList = ColorStateList.valueOf(color)
            (t.getChildAt(1) as TextView).setTextColor(color)
            t.background = if (i != shown) null else GradientDrawable().apply {
                cornerRadius = context.dp(HEIGHT_DP).toFloat(); setColor(context.getColor(R.color.ios_fill))
            }
        }
    }

    private fun roundButton(round: Pair<Int, Int>, onRound: () -> Unit) =
        Glass.pane(context, backdrop, HEIGHT_DP / 2f, press = true).apply {
            addView(ImageView(context).apply {
                setImageResource(round.first); imageTintList = ColorStateList.valueOf(context.getColor(R.color.text))
            }, FrameLayout.LayoutParams(context.dp(26), context.dp(26), Gravity.CENTER))
            contentDescription = context.getString(round.second)
            Glass.lift(this, HEIGHT_DP / 2f)
            setOnClickListener { onRound() }
        }

    /** The library's tab bar: the chosen tab sits under a drop of glass that can be dragged across. */
    private fun liquidBar() = GlassTabBar(context).apply {
        backdropSource = backdrop
        cornerRadius = context.dp(HEIGHT_DP / 2).toFloat()
        glassTint = context.getColor(R.color.glass)
        Glass.lift(this, HEIGHT_DP / 2f)
        selectedTintColor = context.getColor(R.color.tab_chosen)
        setTabs(items.map { (icon, label) -> TabItem(context.getString(label), context.getDrawable(icon)) })
        Glass.useAppFont(this)
        onTabSelected = { onTab(it) }
        liquid = this
    }

    /** Below Android 7 (and in unit tests): the same bar drawn by the app, the chosen tab blue on a soft capsule. */
    private fun drawnBar() = GlassPane(context, backdrop, HEIGHT_DP / 2f).apply {
        val pad = context.dp(4)
        val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL; setPadding(pad, pad, pad, pad) }
        for ((i, t) in items.withIndex()) {
            val tab = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER; pressable()
                addView(ImageView(context).apply { setImageResource(t.first) }, LinearLayout.LayoutParams(context.dp(24), context.dp(24)))
                addView(centered(context.label(context.getString(t.second), 10f, bold = true)).apply { setPadding(0, context.dp(2), 0, 0) })
                setOnClickListener { select(i); onTab(i) }
            }
            tabs += tab
            row.addView(tab, LinearLayout.LayoutParams(0, -1, 1f))
        }
        addView(row, FrameLayout.LayoutParams(-1, -1))
    }

    companion object {
        const val HEIGHT_DP = 64
        const val SIDE_DP = 20
        /** Above the navigation bar (or the screen's bottom where there is none): room for the glass's shadow. */
        const val GAP_DP = 12
        private const val DOT_DP = 9
        private const val DOT_OFFSET_DP = 13
        private const val DOT_TOP_DP = 9
    }
}
