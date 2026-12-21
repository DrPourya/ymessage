package online.ymessage.ui

import android.app.Activity
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import online.ymessage.R
import online.ymessage.report.Tickets
import online.ymessage.update.AppUpdate
import online.ymessage.link.LinkLog
import online.ymessage.adb.ConnectOrder
import online.ymessage.adb.Adb
import online.ymessage.YMApp

/**
 * The look shared by the app's screens (Home, Pairing, Settings, Help): iOS 26 with «ویلی». A large title under round
 * Liquid Glass buttons, white inset-grouped cards with coloured icon tiles on the plain grouped background, and at the
 * bottom, where the thumb is, the screen's main action in tinted glass. The light with its face ([AuraView]) is on
 * every screen: large on Home, small beside the other titles. Colours come from the palette only (colors.xml); tints
 * are palette colours drawn with a lower alpha. Each screen rebuilds its views in [build] whenever the link, the helper
 * or the update state changes.
 */
abstract class Screen : Activity() {
    protected lateinit var app: YMApp
    protected lateinit var content: LinearLayout
    protected lateinit var bottom: LinearLayout
    internal lateinit var aura: AuraView

    /** The light and the scrolling content: what the floating glass blurs. */
    private lateinit var backdrop: View
    /** [bottom], then the section tabs under it: everything that floats over the page. */
    private lateinit var foot: LinearLayout
    private var sections: FloatingTabs? = null
    /** The tab [build] asked for this time, or -1 for none (the setup pages, a finished pairing). */
    private var sectionShown = -1
    private var switching = false
    private var navBottom = 0
    protected val main = Handler(Looper.getMainLooper())
    private val refresh: () -> Unit = { main.post { if (!isFinishing) render() } }

    enum class Tone { ACCENT, OK, WARN, BAD, NEUTRAL }

    override fun finish() {
        super.finish()
        ScreenMotion.closed(this)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (switchedTo(intent)) @Suppress("DEPRECATION") overridePendingTransition(0, 0) else ScreenMotion.screen(this)
        app = application as YMApp
        content = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(16), dp(8), dp(16), dp(16)) }
        bottom = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; setPadding(dp(16), 0, dp(16), dp(8))
            clipChildren = false   // the glass's shadow falls outside it
        }
        aura = AuraView(this)
        val scroll = ScrollView(this).apply {
            addView(content); isFillViewport = true; isVerticalScrollBarEnabled = false
        }
        backdrop = AuraView.under(scroll, aura)
        foot = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; clipChildren = false; addView(this@Screen.bottom) }
        // The bottom bar floats over the list: content scrolls on behind its glass, and ends clear of it.
        foot.addOnLayoutChangeListener { v, _, top, _, bot, _, oldTop, _, oldBot ->
            if (bot - top != oldBot - oldTop) content.setPadding(content.paddingLeft, content.paddingTop, content.paddingRight, v.height + dp(16))
        }
        val root = android.widget.FrameLayout(this).apply {
            addView(backdrop, android.widget.FrameLayout.LayoutParams(-1, -1))
            addView(foot, android.widget.FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM))
        }
        // Android 15 draws apps edge to edge: keep the content clear of the status and navigation bars.
        root.setOnApplyWindowInsetsListener { _, insets ->
            val (top, bot) = if (Build.VERSION.SDK_INT >= 30) {
                val b = insets.getInsets(android.view.WindowInsets.Type.systemBars() or android.view.WindowInsets.Type.displayCutout() or android.view.WindowInsets.Type.ime())
                b.top to b.bottom
            } else @Suppress("DEPRECATION") (insets.systemWindowInsetTop to insets.systemWindowInsetBottom)
            scroll.setPadding(0, top, 0, 0)
            navBottom = bot
            placeFoot()
            insets
        }
        setContentView(root)
        if (switchedTo(intent)) ScreenMotion.page(content)
        drawUnderStatusBar()
        if (Build.VERSION.SDK_INT >= 27 && resources.getBoolean(R.bool.light_bars)) @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = window.decorView.systemUiVisibility or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
    }

    /** Before Android 15 the window stops at the status bar, which would cut Willy's glow flat: reach under it there too. */
    @Suppress("DEPRECATION")
    private fun drawUnderStatusBar() {
        window.statusBarColor = android.graphics.Color.TRANSPARENT
        window.decorView.systemUiVisibility = window.decorView.systemUiVisibility or
            View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
    }

    override fun attachBaseContext(newBase: android.content.Context) = super.attachBaseContext(Language.wrap(newBase))

    override fun onResume() {
        super.onResume()
        app.hub.addListener(refresh)
        render()
        holdLight(false)
        checkTickets()
    }

    /** Now and then, asks the server whether the team answered a report: a new reply puts a dot on Help. */
    private fun checkTickets() {
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastTicketCheck < TICKET_CHECK_MS || Tickets.all(this).isEmpty()) return
        lastTicketCheck = now
        val c = applicationContext
        Thread({ if (Tickets.check(c)) main.post { if (!isFinishing) render() } }, "tickets").start()
    }

    override fun onPause() {
        app.hub.removeListener(refresh)
        holdLight(true)   // a see-through screen (the dialer) may keep this one drawn underneath
        main.removeCallbacksAndMessages(null)
        super.onPause()
    }

    private fun holdLight(held: Boolean) {
        aura.held = held
        Glass.hold(window.decorView, held)
    }

    /** Fills [content] and [bottom]. */
    protected abstract fun build()

    protected fun render() {
        content.removeAllViews()
        bottom.removeAllViews()
        sectionShown = -1
        build()
        showSections()
    }

    /** A screen left for another section stays behind (the home screen does): its pill goes home unseen. */
    override fun onStop() {
        super.onStop()
        if (sectionShown >= 0) sections?.select(sectionShown, slide = false)
        ScreenMotion.settle(content)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (switchedTo(intent)) ScreenMotion.page(content)
    }

    // ------------------------------------------------------------------ section tabs

    /**
     * The link half's floating bottom, placed and sized exactly as the dialer's: Link, Devices and Help, the screen's
     * own tab on the pill, and apart from them the round button to the dialer. Called from [build].
     */
    protected fun sectionTabs(selected: Int) {
        sectionShown = selected
    }

    private fun showSections() {
        if (sectionShown < 0) {
            sections?.view?.visibility = View.GONE
        } else {
            val fresh = sections == null
            val bar = sections ?: FloatingTabs(this, backdrop, SECTION_TABS.map { it.first to it.second },
                round = R.drawable.ic_ui_dialpad to R.string.dock_phone,
                onRound = { sections?.let { ScreenMotion.revealFrom(it.round, DialerActivity::class.java) } },
                onTab = ::openSection,
            ).also {
                sections = it
                foot.addView(it.view, LinearLayout.LayoutParams(-1, dp(FloatingTabs.HEIGHT_DP)).apply {
                    marginStart = dp(FloatingTabs.SIDE_DP); marginEnd = dp(FloatingTabs.SIDE_DP); topMargin = dp(4)
                })
            }
            bar.view.visibility = View.VISIBLE
            bar.setDot(HELP_TAB, Tickets.anyUnread(this) || AppUpdate.available(this))
            if (!switching) bar.select(sectionShown, slide = !fresh)
        }
        placeFoot()
    }

    /** With the tabs, they take the navigation bar's room; without them, [bottom] does. */
    private fun placeFoot() {
        val bar = sections?.view?.takeIf { it.visibility == View.VISIBLE }
        bottom.setPadding(bottom.paddingLeft, 0, bottom.paddingRight, dp(8) + if (bar == null) navBottom else 0)
        bar?.let { (it.layoutParams as LinearLayout.LayoutParams).bottomMargin = navBottom + dp(FloatingTabs.GAP_DP); it.requestLayout() }
    }

    /** As the dialer's tabs do: the pill slides over while this page sinks away, then the next page rises, the bar standing still. */
    private fun openSection(tab: Int) {
        if (tab == sectionShown || switching) return
        switching = true
        ScreenMotion.leave(content)
        main.postDelayed({
            switching = false
            if (isFinishing) return@postDelayed
            val target = SECTION_TABS[tab].third
            val open = Intent(this, target).putExtra(SWITCHED, true)
            if (target == MainActivity::class.java) open.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            startActivity(open)
            if (this !is MainActivity) {
                if (Build.VERSION.SDK_INT >= 34) overrideActivityTransition(OVERRIDE_TRANSITION_CLOSE, 0, 0)
                finish()
            }
            @Suppress("DEPRECATION") overridePendingTransition(0, 0)
        }, PILL_MS)
    }

    private fun switchedTo(i: Intent?) = i?.getBooleanExtra(SWITCHED, false) == true

    // ------------------------------------------------------------------ sizes and colours

    protected fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
    protected fun col(id: Int) = getColor(id)
    private fun toneColor(t: Tone) = col(when (t) {
        Tone.ACCENT -> R.color.accent; Tone.OK -> R.color.ok; Tone.WARN -> R.color.warn; Tone.BAD -> R.color.bad
        Tone.NEUTRAL -> R.color.muted
    })

    /** A rounded shape in a palette colour at [alpha] (0–255): tinted backgrounds without new colours. */
    protected fun shape(colorId: Int, radiusDp: Int, alpha: Int = 255) = GradientDrawable().apply {
        setColor(col(colorId)); cornerRadius = dp(radiusDp).toFloat(); this.alpha = alpha
    }

    private fun toneShape(t: Tone, radiusDp: Int, alpha: Int) = GradientDrawable().apply {
        setColor(toneColor(t)); cornerRadius = dp(radiusDp).toFloat(); this.alpha = alpha
    }

    // ------------------------------------------------------------------ text

    protected fun text(t: CharSequence, size: Float = 14f, colorId: Int = R.color.text, medium: Boolean = false) =
        TextView(this).apply {
            text = t; textSize = size; setTextColor(col(colorId)); textAlignment = View.TEXT_ALIGNMENT_VIEW_START
            typeface = if (medium) Fonts.bold(context) else Fonts.regular(context)
            setLineSpacing(0f, 1.15f)
        }

    protected fun muted(t: CharSequence, size: Float = 12f) = text(t, size, R.color.muted)

    // ------------------------------------------------------------------ structure

    /**
     * iOS's large title: a bar of round glass buttons (back at the start, the actions at the end) with the small light
     * and its face in the middle, in the link's mood, then the title, large. The light sits in the middle so its glow
     * never meets the screen's edge. Returns that small light's place, which Home, with its large light, hides.
     */
    protected fun topBar(title: String, back: Boolean, vararg actions: Pair<Int, () -> Unit>): View {
        val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        if (back) buttons.addView(roundButton(R.drawable.ic_ui_arrow_back, getString(R.string.ui_back)) { finish() })
        buttons.addView(View(this), LinearLayout.LayoutParams(0, 0, 1f))
        for ((icon, act) in actions) buttons.addView(roundButton(icon, null, act))
        val willy = View(this).apply { importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }
        val bar = android.widget.FrameLayout(this).apply {
            addView(willy, android.widget.FrameLayout.LayoutParams(dp(WILLY_DP), dp(WILLY_DP), Gravity.CENTER))
            addView(buttons, android.widget.FrameLayout.LayoutParams(-1, -1))
        }
        content.addView(bar, LinearLayout.LayoutParams(-1, dp(WILLY_DP)))
        content.addView(text(title, 32f, medium = true).apply { maxLines = 2; setLineSpacing(0f, TITLE_LINE_SPACING) },
            LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(4); bottomMargin = dp(16) })
        aura.anchor = willy
        aura.face = true
        aura.scale = WILLY_DP / HOME_WILLY_DP * WILLY_GLOW
        aura.mood = if (app.hub.conn?.isUp == true) AuraView.Mood.CONNECTED else AuraView.Mood.APART
        return willy
    }

    /** iOS 26's toolbar button: an icon in a round pane of glass, on the page (no lift: it does not float). */
    private fun roundButton(icon: Int, description: String?, onClick: () -> Unit) =
        Glass.pane(this, aura, ROUND_DP / 2f, press = true, overLight = true).apply {
            addView(ImageView(context).apply { setImageResource(icon); imageTintList = ColorStateList.valueOf(col(R.color.text)) },
                android.widget.FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER))
            contentDescription = description
            accessibilityDelegate = ButtonRole
            layoutParams = LinearLayout.LayoutParams(dp(ROUND_DP), dp(ROUND_DP)).apply { marginStart = dp(8) }
            setOnClickListener { onClick() }
        }

    /** An inset-grouped card, as in iOS Settings: white on the grey page, rows divided by hairlines. */
    protected fun card(parent: LinearLayout = content, tone: Tone? = null): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(16), dp(6), dp(16), dp(6))
        background = if (tone == null) shape(R.color.ios_card, CARD_RADIUS_DP) else toneShape(tone, CARD_RADIUS_DP, 36)
        parent.addView(this, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(16) })
    }

    protected fun header(card: LinearLayout, t: String) =
        card.addView(text(t, 12f, R.color.muted, medium = true).apply { setPadding(0, dp(4), 0, dp(4)) })

    /** iOS Settings' icon: a white glyph on a rounded square in the tone's colour. */
    protected fun iconTile(icon: Int, tone: Tone, sizeDp: Int = 30) = ImageView(this).apply {
        setImageResource(icon)
        imageTintList = ColorStateList.valueOf(android.graphics.Color.WHITE)
        background = GradientDrawable().apply { setColor(toneColor(tone)); cornerRadius = dp(sizeDp) * TILE_ROUNDNESS }
        val pad = sizeDp / 5
        setPadding(dp(pad), dp(pad), dp(pad), dp(pad))
        layoutParams = LinearLayout.LayoutParams(dp(sizeDp), dp(sizeDp))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /**
     * One line of a card: an icon in a tinted circle, a title with an optional line under it, and something at the
     * end (a value, a switch, a chevron). Rows after the first get a hairline above them.
     */
    protected fun row(card: LinearLayout, icon: Int?, tone: Tone, title: CharSequence, sub: CharSequence? = null,
                      subTone: Tone? = null, end: View? = null, onClick: (() -> Unit)? = null): LinearLayout {
        if (card.childCount > 0 && card.getChildAt(card.childCount - 1).tag == ROW) {
            card.addView(View(this).apply { background = shape(R.color.line, 0) }, LinearLayout.LayoutParams(-1, 1))
        }
        val r = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; minimumHeight = dp(48)
            setPadding(0, dp(6), 0, dp(6)); tag = ROW
            if (onClick != null) { pressable(Press.ROW); setOnClickListener { onClick() } }
        }
        if (icon != null) r.addView(iconTile(icon, tone).apply {
            (layoutParams as LinearLayout.LayoutParams).marginEnd = dp(12)
        })
        val texts = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        texts.addView(text(title, 16f))
        if (sub != null) texts.addView(text(sub, 12f, if (subTone == null) R.color.muted else toneColorId(subTone)))
        r.addView(texts, LinearLayout.LayoutParams(0, -2, 1f))
        if (end != null) r.addView(end.apply {
            (layoutParams as? LinearLayout.LayoutParams ?: LinearLayout.LayoutParams(-2, -2).also { layoutParams = it }).marginStart = dp(8)
        })
        card.addView(r, LinearLayout.LayoutParams(-1, -2))
        return r
    }

    private fun toneColorId(t: Tone) = when (t) {
        Tone.ACCENT -> R.color.accent; Tone.OK -> R.color.ok; Tone.WARN -> R.color.warn; Tone.BAD -> R.color.bad
        Tone.NEUTRAL -> R.color.muted
    }

    protected fun chevron() = ImageView(this).apply {
        setImageResource(R.drawable.ic_ui_chevron_right); imageTintList = ColorStateList.valueOf(col(R.color.muted))
        layoutParams = LinearLayout.LayoutParams(dp(20), dp(20)); importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** A row's chevron, with iOS's blue dot before it when something there is new. */
    protected fun withDot(on: Boolean): View {
        if (!on) return chevron()
        return LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            addView(View(context).apply { background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(col(R.color.accent)) } },
                LinearLayout.LayoutParams(dp(10), dp(10)).apply { marginEnd = dp(6) })
            addView(chevron())
        }
    }

    protected fun value(t: CharSequence, tone: Tone? = null) = text(t, 12f, if (tone == null) R.color.muted else toneColorId(tone))

    protected fun link(t: String, onClick: () -> Unit) = text(t, 12f, R.color.accent, medium = true).apply {
        setPadding(dp(8), dp(12), dp(8), dp(12)); pressable(); setOnClickListener { onClick() }
    }

    /** iOS's switch: a white knob on a green (on) or grey (off) capsule, 51 by 31. */
    protected fun toggle(on: Boolean, description: String, onChange: (Boolean) -> Unit) = Switch(this).apply {
        isChecked = on; contentDescription = description; showText = false
        thumbDrawable = android.graphics.drawable.InsetDrawable(GradientDrawable().apply {
            shape = GradientDrawable.OVAL; setColor(android.graphics.Color.WHITE); setStroke(1, col(R.color.line))
            setSize(dp(27), dp(27))
        }, dp(2))
        trackDrawable = android.graphics.drawable.StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_checked), capsule(R.color.ok))
            addState(intArrayOf(), capsule(R.color.ios_key))
        }
        setOnCheckedChangeListener { _, v -> onChange(v) }
    }

    private fun capsule(colorId: Int) = shape(colorId, 16).apply { setSize(dp(51), dp(31)) }

    // ------------------------------------------------------------------ buttons

    /**
     * The screen's one filled button: a full-width capsule of glass tinted in the accent. In the floating bar it bends
     * the page scrolling under it, as the dock does; inside the page it takes the light, never an ancestor of its own.
     */
    protected fun primary(t: String, parent: LinearLayout = bottom, onClick: () -> Unit) = parent.addView(
        Glass.pane(this, if (parent === bottom) backdrop else aura, PRIMARY_DP / 2f, tint = col(R.color.accent), press = true,
            overLight = parent === bottom).apply {
            addView(text(t, 17f, android.R.color.white, medium = true).apply {
                gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER; setPadding(dp(16), 0, dp(16), 0)
            }, android.widget.FrameLayout.LayoutParams(-1, -1))
            setOnClickListener { onClick() }
            accessibilityDelegate = ButtonRole
        }, LinearLayout.LayoutParams(-1, dp(PRIMARY_DP)).apply { topMargin = dp(8) })

    /** A text button under the filled one (Later, Done). */
    protected fun secondary(t: String, parent: LinearLayout = bottom, onClick: () -> Unit) = parent.addView(
        text(t, 14f, R.color.accent, medium = true).apply {
            gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER; minHeight = dp(48)
            setPadding(dp(16), dp(12), dp(16), dp(12)); pressable(); setOnClickListener { onClick() }
            accessibilityDelegate = ButtonRole
        }, LinearLayout.LayoutParams(-1, -2))

    /** A small tinted button inside a card. */
    protected fun chip(t: String, icon: Int? = null, onClick: () -> Unit) = TextView(this).apply {
        text = t; textSize = 12f; setTextColor(col(R.color.accent)); typeface = Fonts.bold(context)
        gravity = Gravity.CENTER_VERTICAL; minHeight = dp(40); setPadding(dp(16), dp(8), dp(16), dp(8))
        background = toneShape(Tone.ACCENT, 20, 36); pressable()
        if (icon != null) {
            val d = getDrawable(icon)!!.mutate().apply { setTint(col(R.color.accent)); setBounds(0, 0, dp(16), dp(16)) }
            setCompoundDrawablesRelative(d, null, null, null); compoundDrawablePadding = dp(6)
        }
        setOnClickListener { onClick() }; accessibilityDelegate = ButtonRole
    }

    protected fun chips(parent: LinearLayout, vararg views: View) = parent.addView(LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        views.forEachIndexed { i, v -> addView(v, LinearLayout.LayoutParams(-2, -2).apply { if (i > 0) marginStart = dp(8) }) }
    }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(12) })

    /** A warning card: what is wrong, in a line or two, and the one thing to do about it. */
    protected fun banner(icon: Int, title: String, body: String?, action: String? = null, onAction: (() -> Unit)? = null) {
        val c = card(tone = Tone.WARN)
        val r = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            // On top of the card's own 16/6 dp: 20 dp on every side, as the card's 22 dp corners need.
            setPadding(dp(4), dp(14), dp(4), dp(14))
        }
        r.addView(ImageView(this).apply {
            setImageResource(icon); imageTintList = ColorStateList.valueOf(col(R.color.warn))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(dp(24), dp(24)).apply { marginEnd = dp(12); topMargin = dp(2) })
        val texts = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        texts.addView(text(title, 14f, medium = true))
        if (body != null) texts.addView(text(body, 12f, R.color.muted), LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(2) })
        if (action != null && onAction != null) texts.addView(chip(action) { onAction() }, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(12) })
        r.addView(texts, LinearLayout.LayoutParams(0, -2, 1f))
        c.addView(r)
    }

    protected fun spacer(h: Int) = content.addView(View(this), LinearLayout.LayoutParams(-1, dp(h)))

    // ------------------------------------------------------------------ shared actions

    /**
     * What stands between this phone and call audio, most urgent first: Android too old, the phone blocking it, the
     * helper unable to start without Wi-Fi, or likely to stop. Shown as banners on Home and in Help.
     */
    protected fun audioProblems(): List<Problem> {
        val out = ArrayList<Problem>()
        val h = app.hub.audio.helperStatus()
        when (app.hub.helper.audioLevel()) {
            "unavailable" -> out += Problem(R.drawable.ic_ui_mic_off, getString(R.string.ui_audio_unavailable_title), getString(R.string.audio_needs_root),
                getString(R.string.action_check_root)) { checkRoot() }
            "blocked" -> out += Problem(R.drawable.ic_ui_mic_off, getString(R.string.ui_audio_blocked_title), getString(R.string.audio_blocked))
        }
        // Before call audio is set up, the setup step says what to do; the warning is for a set-up phone that lost it.
        val audioSetUp = wirelessDebuggingDone() || tcpDebuggingOn()
        if (audioSetUp && h.optString("why") == "wifi") out += Problem(R.drawable.ic_ui_mic_off, getString(R.string.ui_no_audio_title),
            getString(R.string.ui_no_audio_wifi), getString(R.string.ui_use_tcp)) { enableTcpAdb() }
        // Read live: the stored status lags until the helper next reports, and the owner may have just turned it on.
        if (h.optBoolean("needsWifi") && !Adb.usbDebugging(this)) out += Problem(R.drawable.ic_ui_wifi, getString(R.string.ui_audio_needs_wifi_title),
            getString(R.string.ui_audio_needs_wifi), getString(R.string.action_usb_debugging)) { turnOnUsbDebugging() }
        if (h.optBoolean("stopsOnUnplug")) out += Problem(R.drawable.ic_ui_warning, getString(R.string.ui_unplug_title), getString(R.string.helper_stops_on_unplug))
        // A call-forwarding mode that may be left on with nothing able to switch it off.
        if (app.hub.audio.callFwdNotice && !helperRunning()) out += Problem(R.drawable.ic_ui_warning, getString(R.string.ui_callfwd_title), getString(R.string.ui_callfwd_body))
        return out
    }

    class Problem(val icon: Int, val title: String, val body: String, val action: String? = null, val onAction: (() -> Unit)? = null)

    protected fun showProblems() = audioProblems().forEach { banner(it.icon, it.title, it.body, it.action, it.onAction) }

    protected fun helperRunning() = app.hub.audio.helperStatus().optString("state") == "running"

    protected fun wirelessDebuggingDone() = Adb.hasSecureSettings(this) && app.prefs.getBoolean("adb_paired", false)

    protected fun tcpDebuggingOn() = app.prefs.getBoolean(Adb.PREF_LEGACY, false)

    protected fun tcpPort() = app.prefs.getInt(Adb.PREF_LEGACY_PORT, ConnectOrder.DEFAULT_LEGACY_PORT)

    protected fun startWirelessDebuggingPairing() {
        Adb.showPairingNotification(this)
        runCatching { startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)) }
    }

    /** Asks for root (Android 10 and below), starts the helper with it and says how it went. */
    protected fun checkRoot() {
        android.widget.Toast.makeText(this, R.string.root_checking, android.widget.Toast.LENGTH_SHORT).show()
        Thread {
            val granted = app.hub.helper.askRoot()
            val error = if (granted) app.hub.helper.ensureRunning() else null
            app.hub.refresh(); app.hub.pushStatus()
            val message = when {
                !granted -> getString(R.string.root_missing)
                error != null -> getString(R.string.helper_failed, error)
                else -> getString(R.string.root_granted)
            }
            main.post { android.widget.Toast.makeText(this, message, android.widget.Toast.LENGTH_LONG).show(); render() }
        }.start()
    }

    protected fun turnOnUsbDebugging() {
        val done = Adb.enableUsbDebugging(this)
        if (done) Thread { app.hub.pushStatus() }.start()
        else runCatching { startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)) }
            .onFailure { runCatching { startActivity(Intent(android.provider.Settings.ACTION_SETTINGS)) } }
        android.widget.Toast.makeText(this, if (done) R.string.usb_debugging_on else R.string.usb_debugging_manual, android.widget.Toast.LENGTH_LONG).show()
        render()
    }

    /** Explains the steps, then (on Enable) connects to adbd's TCP mode, grants what the app needs and starts the helper. */
    protected fun enableTcpAdb() {
        val port = tcpPort()
        android.app.AlertDialog.Builder(this).setMessage(getString(R.string.adb_tcp_howto))
            .setPositiveButton(R.string.action_enable) { _, _ ->
                app.prefs.edit().putBoolean(Adb.PREF_LEGACY, true).apply()
                android.widget.Toast.makeText(this, R.string.adb_tcp_connecting, android.widget.Toast.LENGTH_SHORT).show()
                Thread {
                    Adb.reset()
                    val ok = try { Adb.get(this).ensureConnected() } catch (_: Throwable) { false }
                    if (ok) {
                        runCatching { Adb.bootstrap(this) }
                        app.prefs.edit().putBoolean("adb_paired", true).apply()
                        app.hub.helper.ensureRunning(); app.hub.refresh()
                    }
                    main.post {
                        android.widget.Toast.makeText(this, if (ok) getString(R.string.adb_tcp_connected) else getString(R.string.adb_tcp_failed, port),
                            android.widget.Toast.LENGTH_LONG).show()
                        render()
                    }
                }.start()
            }
            .setNegativeButton(android.R.string.cancel, null).show()
    }

    protected fun turnOffTcpAdb() {
        app.prefs.edit().putBoolean(Adb.PREF_LEGACY, false).apply()
        Adb.reset()
        render()
    }

    /**
     * The link log (the same lines as `tools/dbg.sh linklog`: link, call-audio and mic events, no message text, no
     * numbers), with Share and Copy, so a bug report needs no computer. A header says which app, phone and Android.
     */
    protected fun showLinkLog() {
        LinkLog.init(this)
        val body = LinkLog.tail(600)
        val header = "ymessage ${versionName()} · ${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})"
        val log = header + "\n\n" + body.ifEmpty { getString(R.string.link_log_empty) }
        val view = TextView(this).apply {
            text = log; textSize = 11f; typeface = Typeface.MONOSPACE; setTextIsSelectable(true)
            textDirection = View.TEXT_DIRECTION_LTR; textAlignment = View.TEXT_ALIGNMENT_VIEW_START
            setPadding(dp(16), dp(8), dp(16), dp(8))
        }
        android.app.AlertDialog.Builder(this).setTitle(R.string.link_log).setView(ScrollView(this).apply { addView(view) })
            .setPositiveButton(R.string.action_share) { _, _ ->
                val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_SUBJECT, "ymessage link log").putExtra(Intent.EXTRA_TEXT, log)
                runCatching { startActivity(Intent.createChooser(send, getString(R.string.link_log))) }
            }
            .setNeutralButton(R.string.action_copy) { _, _ ->
                getSystemService(android.content.ClipboardManager::class.java)
                    .setPrimaryClip(android.content.ClipData.newPlainText("ymessage link log", log))
                android.widget.Toast.makeText(this, R.string.copied, android.widget.Toast.LENGTH_SHORT).show()
            }
            .setNegativeButton(android.R.string.cancel, null)
            .show()
    }

    protected fun versionName(): String = runCatching { packageManager.getPackageInfo(packageName, 0).versionName }.getOrNull() ?: "?"

    /** TalkBack says "button" for the text views drawn as buttons. */
    private object ButtonRole : View.AccessibilityDelegate() {
        override fun onInitializeAccessibilityNodeInfo(host: View, info: android.view.accessibility.AccessibilityNodeInfo) {
            super.onInitializeAccessibilityNodeInfo(host, info)
            info.className = android.widget.Button::class.java.name
        }
    }

    companion object {
        private const val ROW = "row"
        private const val ROUND_DP = 44
        private const val PRIMARY_DP = 52
        /** The font's own line height is tall: a two-line large title sits tight, as in iOS. */
        private const val TITLE_LINE_SPACING = .82f
        private const val SWITCHED = "section_switch"
        private const val HELP_TAB = 2
        private const val TICKET_CHECK_MS = 60_000L
        /** Shared by every screen: one check a minute, wherever the user goes. */
        private var lastTicketCheck = -TICKET_CHECK_MS

        /** Opens a section the way the tabs do: no window motion, the page rises in place. */
        fun switching(open: Intent): Intent = open.putExtra(SWITCHED, true)
        /** Long enough for the pill to slide to the new tab before the page changes. */
        private const val PILL_MS = 220L
        private val SECTION_TABS = listOf(
            Triple(R.drawable.ic_ui_link, R.string.tab_link, MainActivity::class.java),
            Triple(R.drawable.ic_ui_devices, R.string.dock_devices, PairActivity::class.java),
            Triple(R.drawable.ic_ui_help, R.string.dock_help, HelpActivity::class.java),
        )
        private const val CARD_RADIUS_DP = 22
        private const val TILE_ROUNDNESS = .23f
        /** The small light beside a title, and Home's large one it is scaled from. */
        private const val WILLY_DP = 72
        /** The small light glows a little tighter than Home's, so it stays clear of the title and the cards. */
        private const val WILLY_GLOW = .8f
        private const val HOME_WILLY_DP = 212f
    }
}
