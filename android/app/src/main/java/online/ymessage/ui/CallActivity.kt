package online.ymessage.ui

import android.app.Activity
import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.telecom.CallAudioState
import android.text.format.DateUtils
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import online.ymessage.R
import online.ymessage.YMApp
import online.ymessage.core.CallInfo
import online.ymessage.telecom.CallRegistry
import online.ymessage.telecom.CallScreen

/**
 * The Android phone's own call screen. A call on the phone itself (answered or dialed here, or with no client linked)
 * gets what a phone app owes: mute, keypad (DTMF), hold / swap, the audio route (earpiece, speaker, Bluetooth), call
 * waiting, the SIM choice and the screen going dark at the ear. A call bridged to a client keeps Speaker and End.
 * Laid out like the iPhone's call screen; the plsV light in the middle follows the call: lively while it rings, green
 * when it connects, dim on hold, red when it ends, and a ring goes out on a tap (mute, keypad).
 */
class CallActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var title: TextView
    private lateinit var addContact: TextView
    private lateinit var state: TextView
    private lateinit var second: TextView
    private lateinit var digits: TextView
    private lateinit var buttons: LinearLayout
    private lateinit var aura: AuraView
    private lateinit var orb: View
    private var ending = false
    private var lookedUp: String? = null
    private var lookedUpName: String? = null
    /** What the buttons were built for; they are rebuilt only when it changes (the keypad must keep its taps). */
    private var shape = ""
    private var shownCid: String? = null
    private var keypad = false
    /** A call on a client keeps its buttons behind a slide, and the screen dim, until the owner slides it open. */
    private var controlsOpen = false
    private var dimmed = false
    private var proximity: PowerManager.WakeLock? = null
    private var started = false
    private val tick = Runnable { refresh() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ScreenMotion.screen(this)
        // The manifest's showWhenLocked / turnScreenOn exist from Android 8.1; on 8.0 the window flags do the same.
        @Suppress("DEPRECATION")
        if (android.os.Build.VERSION.SDK_INT < 27) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
            android.view.WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
            // The name sits below the band where Android drops its call notification while a call starts.
            setPadding(dp(24), dp(NAME_TOP_DP), dp(24), dp(40))
        }
        title = TextView(this).apply {
            textSize = 32f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.text)); gravity = Gravity.CENTER
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG_LTR   // a bare number reads "+1…", a Persian name right to left
            maxLines = 2
        }
        state = TextView(this).apply { textSize = 16f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.muted)); gravity = Gravity.CENTER; setPadding(0, dp(6), 0, 0) }
        second = TextView(this).apply { textSize = 14f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.muted)); gravity = Gravity.CENTER; setPadding(0, dp(6), 0, 0) }
        digits = TextView(this).apply {
            textSize = 28f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.text)); gravity = Gravity.CENTER
            textDirection = View.TEXT_DIRECTION_LTR; setPadding(0, dp(8), 0, 0)
        }
        orb = View(this)
        val middle = FrameLayout(this).apply {
            addView(orb, FrameLayout.LayoutParams(dp(ORB_DP), dp(ORB_DP), Gravity.CENTER))
        }
        buttons = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER }
        addContact = TextView(this).apply {
            text = getString(R.string.dialer_add_contact); textSize = 15f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.ios_blue))
            gravity = Gravity.CENTER; setPadding(dp(16), dp(8), dp(16), dp(8)); visibility = View.GONE
        }
        root.addView(title, LinearLayout.LayoutParams(-1, -2)); root.addView(addContact, LinearLayout.LayoutParams(-2, -2)); root.addView(state); root.addView(second); root.addView(digits)
        root.addView(middle, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(buttons, LinearLayout.LayoutParams(-1, -2))
        aura = AuraView(this).apply {
            face = true; anchor = orb; mood = AuraView.Mood.WAITING
            dance = CallDance.forCall((application as YMApp).prefs)
        }
        setContentView(AuraView.under(root, aura))
        handle(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handle(intent)
    }

    private fun handle(i: Intent) {
        val cid = i.getStringExtra("cid")
        when (i.getStringExtra("action")) {
            "answer" -> cid?.let(CallRegistry::answer)
            "decline" -> cid?.let(CallRegistry::reject)
            "end" -> cid?.let(CallRegistry::end)
        }
        if (i.getBooleanExtra("keypad", false)) { keypad = true; shape = "" }
    }

    // The screen keeps itself current from start to stop, not resume to pause: the proximity sensor's dark screen must
    // not end what turns it dark (Android's own in-call screen releases it in onStop too).
    override fun onStart() { super.onStart(); started = true; refresh() }
    override fun onStop() {
        started = false
        controlsOpen = false   // the screen went off or away: the buttons lock again
        main.removeCallbacks(tick)
        proximity(false)
        super.onStop()
    }

    private fun hub() = runCatching { (application as YMApp).hub }.getOrNull()

    private fun refresh() {
        main.removeCallbacks(tick)
        if (!started) return
        val calls = CallRegistry.list()
        val call = CallScreen.main(calls)
        if (ending) return
        if (call == null || call.state == "ended") { hangUp(); return }
        // Opened by the call pop-up and the call is now with a client: the owner chose not to see the phone's screen.
        if (intent?.getBooleanExtra("auto", false) == true && hub()?.showsCallScreen() == false) { finish(); return }
        val other = CallScreen.other(calls, call)
        val onPhone = hub()?.callOnPhone() ?: true
        val audio = CallRegistry.audioNow()
        if (call.cid != shownCid) { shownCid = call.cid; digits.text = ""; controlsOpen = false; if (call.state == "ringing") keypad = false }
        val locked = getSystemService(KeyguardManager::class.java)?.isKeyguardLocked == true
        val onClient = !onPhone && call.state != "ringing"
        dim(onClient && !controlsOpen)
        if (call.name == null && call.num.isNotEmpty() && lookedUp != call.num) {
            lookedUp = call.num; lookedUpName = null
            Thread { val n = (application as YMApp).contacts.nameFor(call.num); main.post { lookedUpName = n } }.start()
        }
        title.text = nameOf(call, if (lookedUp == call.num) lookedUpName else null)
        val unknown = call.name == null && call.num.isNotEmpty() && lookedUp == call.num && lookedUpName == null
        addContact.visibility = if (unknown) View.VISIBLE else View.GONE
        addContact.setOnClickListener { addContact(call.num) }
        state.text = stateLine(call, onPhone)
        second.text = other?.let { getString(R.string.call_second, nameOf(it, null), getString(stateText(it.state))) } ?: ""
        second.visibility = if (other == null) View.GONE else View.VISIBLE
        digits.visibility = if (keypad && digits.text.isNotEmpty()) View.VISIBLE else View.GONE
        val needsSim = CallRegistry.needsAccount(call.cid)
        val now = listOf(call.cid, call.state, call.hold, other?.cid, other?.state, other?.hold, onPhone, keypad, needsSim,
            audio?.route, audio?.mask, audio?.muted, locked, controlsOpen).joinToString("|")
        if (now != shape) { shape = now; build(call, other, onPhone, needsSim, audio, locked) }
        aura.mood = if (needsSim) AuraView.Mood.WAITING else moodOf(call.state)
        orb.layoutParams = orb.layoutParams.apply { width = dp(if (keypad) ORB_DP / 2 else ORB_DP); height = width }
        proximity(CallScreen.proximity(onPhone, call.state, audio?.route) && !keypad)
        main.postDelayed(tick, 500)
    }

    private fun nameOf(c: CallInfo, looked: String?) =
        c.name ?: looked ?: if (c.num.isEmpty()) getString(R.string.unknown_caller) else displayNumber(c.num)

    private fun stateText(s: String) = when (s) {
        "ringing" -> R.string.call_incoming
        "dialing", "connecting" -> R.string.call_outgoing
        "holding" -> R.string.call_holding
        "ended" -> R.string.call_ended
        else -> R.string.call_active
    }

    /** "On call · 1:23"; a bridged call says where it is instead ("Call on iPhone · 1:23"). */
    private fun stateLine(c: CallInfo, onPhone: Boolean): String {
        val client = if (!onPhone && c.state != "ringing") hub()?.callClientName() else null
        var s = client?.let { getString(R.string.call_from_client, it) } ?: getString(stateText(c.state))
        val since = c.since
        if (c.state == "active" && since != null && since > 0)
            s += " · " + DateUtils.formatElapsedTime(((System.currentTimeMillis() - since) / 1000).coerceAtLeast(0))
        return s
    }

    /** A call on a client needs nothing here: the screen dims until the owner slides its buttons open. */
    private fun dim(on: Boolean) {
        if (on == dimmed) return
        dimmed = on
        window.attributes = window.attributes.apply {
            screenBrightness = if (on) DIM_BRIGHTNESS else android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
        }
    }

    private fun moodOf(state: String) = when (state) {
        "ringing" -> AuraView.Mood.RINGING
        "dialing", "connecting" -> AuraView.Mood.WAITING
        "holding" -> AuraView.Mood.HOLD
        "ended" -> AuraView.Mood.ENDED
        else -> AuraView.Mood.TALKING
    }

    /** The call is gone: the light turns red and the face drops for a moment, then the screen closes. */
    private fun hangUp() {
        proximity(false)
        if (shownCid == null) { finish(); return }
        ending = true
        aura.mood = AuraView.Mood.ENDED
        state.text = getString(R.string.call_ended)
        second.visibility = View.GONE; digits.visibility = View.GONE
        buttons.animate().alpha(0f).setDuration(250).start()
        main.postDelayed({ finish() }, ENDED_MS)
    }

    private fun build(call: CallInfo, other: CallInfo?, onPhone: Boolean, needsSim: Boolean, audio: CallRegistry.AudioNow?, locked: Boolean) {
        buttons.removeAllViews()
        val cid = call.cid
        when {
            needsSim -> {
                buttons.addView(label(getString(R.string.call_choose_sim)))
                val sims = runCatching { (application as YMApp).sims.sims() }.getOrDefault(emptyList())
                buttons.addView(row(sims.map { s -> simPill(s.optString("name")) { CallRegistry.selectAccount(cid, s.optInt("sub")) } }))
                buttons.addView(row(listOf(endButton(cid))))
            }
            // Locked, as the iPhone: a slide answers (a waiting call keeps its choices).
            call.state == "ringing" && locked && CallScreen.answers(call, other) == listOf(CallScreen.Answer.ANSWER) ->
                buttons.addView(slide(getString(R.string.slide_to_answer), getColor(R.color.call_accept), R.drawable.ic_ui_call,
                    android.graphics.Color.WHITE) { CallRegistry.answer(cid) })
            call.state == "ringing" -> {
                val answers = CallScreen.answers(call, other).map { a ->
                    when (a) {
                        CallScreen.Answer.ANSWER -> action(R.drawable.ic_ui_call, getString(R.string.answer), R.color.call_accept) { CallRegistry.answer(cid) }
                        CallScreen.Answer.HOLD_AND_ANSWER -> action(R.drawable.ic_ui_pause, getString(R.string.call_hold_answer), R.color.call_accept) { CallRegistry.answer(cid) }
                        CallScreen.Answer.END_AND_ANSWER -> action(R.drawable.ic_ui_call_end, getString(R.string.call_end_answer), R.color.warn) { CallRegistry.endActiveAndAnswer(cid) }
                    }
                }
                val decline = action(R.drawable.ic_ui_call_end, getString(R.string.decline), R.color.call_end) { CallRegistry.reject(cid) }
                // Decline on the left, Accept on the right in every language, as on the iPhone; far apart unless call waiting adds one.
                buttons.addView(row(if (answers.size == 1) listOf(decline, spacer(), answers[0]) else listOf(decline) + answers).apply {
                    layoutDirection = View.LAYOUT_DIRECTION_LTR
                })
            }
            !onPhone && !controlsOpen ->
                buttons.addView(slide(getString(R.string.slide_to_unlock_buttons), getColor(R.color.text), R.drawable.ic_ui_lock,
                    getColor(R.color.background)) { controlsOpen = true })
            !onPhone -> {
                // Bridged to a client: as before 1.3.1, Speaker and End only (the client has mute, keypad and hold).
                val speaker = audio?.route == CallAudioState.ROUTE_SPEAKER
                buttons.addView(row(listOf(
                    control(R.drawable.ic_ui_volume_up, getString(R.string.speaker), speaker) { CallRegistry.speaker(!speaker) },
                    endButton(cid))))
            }
            keypad -> {
                for (line in listOf("123", "456", "789", "*0#")) buttons.addView(row(line.map { d ->
                    key(d) {
                        if (CallRegistry.dtmf(cid, d)) { digits.append(d.toString()); digits.visibility = View.VISIBLE; aura.ripple() }
                    }
                }).apply { layoutDirection = View.LAYOUT_DIRECTION_LTR })
                val hide = label(getString(R.string.call_keypad_hide)).apply {
                    setPadding(0, 0, 0, 0); pressable(Press.ROW)
                    setOnClickListener { keypad = false; digits.text = ""; shape = ""; soon() }
                }
                buttons.addView(row(listOf(spacer(), endButton(cid), cell(hide))))
            }
            else -> {
                val muted = audio?.muted == true
                val mask = audio?.mask ?: 0
                val route = audio?.route ?: CallScreen.PHONE
                val routeButton = if (CallScreen.cycles(mask)) {
                    val (icon, name) = when (route) {
                        CallAudioState.ROUTE_SPEAKER -> R.drawable.ic_ui_volume_up to R.string.speaker
                        CallAudioState.ROUTE_BLUETOOTH -> R.drawable.ic_ui_graphic_eq to R.string.call_route_bluetooth
                        CallAudioState.ROUTE_WIRED_HEADSET -> R.drawable.ic_ui_graphic_eq to R.string.call_route_headset
                        else -> R.drawable.ic_ui_smartphone to R.string.call_route_phone
                    }
                    control(icon, getString(name), route != CallAudioState.ROUTE_EARPIECE) { CallRegistry.route(CallScreen.nextRoute(route, mask)) }
                } else {
                    val speaker = route == CallAudioState.ROUTE_SPEAKER
                    control(R.drawable.ic_ui_volume_up, getString(R.string.speaker), speaker) { CallRegistry.speaker(!speaker) }
                }
                buttons.addView(row(listOf(
                    routeButton,
                    control(if (muted) R.drawable.ic_ui_mic_off else R.drawable.ic_ui_mic, getString(R.string.call_mute), muted) {
                        CallRegistry.mute(!muted); aura.ripple()
                    },
                    control(R.drawable.ic_ui_dialpad, getString(R.string.call_keypad), false, enabled = call.state == "active") { keypad = true })))
                val held = call.state == "holding"
                val hold = if (CallScreen.canHold(call, other))
                    control(R.drawable.ic_ui_pause, getString(if (held) R.string.call_resume else R.string.call_hold), held) { CallRegistry.hold(cid, !held) }
                else spacer()
                val swap = if (CallScreen.canSwap(call, other))
                    control(R.drawable.ic_ui_swap_calls, getString(R.string.call_swap), false) { CallRegistry.hold(other!!.cid, false) }
                else spacer()
                buttons.addView(row(listOf(hold, endButton(cid), swap)))
            }
        }
    }

    /** The screen goes dark at the ear ([CallScreen.proximity]); it comes back once the phone leaves the ear. */
    private fun proximity(on: Boolean) {
        val pm = getSystemService(PowerManager::class.java) ?: return
        if (on) {
            if (proximity == null && pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK))
                proximity = pm.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "ymessage:call-proximity").apply { setReferenceCounted(false) }
            // A long call renews it (refresh runs every 500 ms); the timeout only bounds a lock nothing released.
            proximity?.takeIf { !it.isHeld }?.acquire(3 * 60 * 60 * 1000L)
        } else proximity?.takeIf { it.isHeld }?.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
    }

    /** Right after a tap: Telecom's answer takes a moment. */
    private fun soon() { main.removeCallbacks(tick); main.postDelayed(tick, 200) }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private fun label(t: String) = TextView(this).apply {
        text = t; textSize = 15f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.text)); gravity = Gravity.CENTER; setPadding(0, 0, 0, dp(12))
    }

    /** Three equal cells, as the iPhone's grid; fewer views keep their cells. */
    private fun row(views: List<View>) = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
        setPadding(0, dp(8), 0, dp(8))
        for (v in views) addView(v, LinearLayout.LayoutParams(0, -2, 1f))
    }

    private fun spacer() = android.widget.Space(this)

    private fun slide(t: String, knobColor: Int, icon: Int, iconColor: Int, onDone: () -> Unit) =
        SlideTrack(this, aura, t, knobColor, icon, iconColor) { onDone(); shape = ""; soon() }.apply {
            layoutParams = LinearLayout.LayoutParams(-1, -2).apply { setMargins(dp(12), dp(8), dp(12), dp(24)) }
        }

    private fun cell(v: View, size: Int = -2) = FrameLayout(this).apply { addView(v, FrameLayout.LayoutParams(size, size, Gravity.CENTER)) }

    /**
     * A round glass button with its name under it. Library glass takes the touches on its circle and clicks itself, so
     * the circle and the whole button (a tap on the name, TalkBack) both run [onClick].
     */
    private fun labelled(circle: View, t: String, enabled: Boolean = true, onClick: () -> Unit) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
        isEnabled = enabled; alpha = if (enabled) 1f else .4f; contentDescription = t
        addView(circle, LinearLayout.LayoutParams(dp(BUTTON_DP), dp(BUTTON_DP)))
        addView(TextView(context).apply {
            text = t; textSize = 12f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.text)); gravity = Gravity.CENTER
            setPadding(0, dp(6), 0, 0); maxLines = 2
        })
        val act = View.OnClickListener { onClick(); shape = ""; soon() }
        if (enabled) { setOnClickListener(act); circle.setOnClickListener(act) } else circle.isClickable = false
    }

    /** iOS 26's Liquid Glass circle with an icon; [tint] colours the glass (clear when transparent). */
    private fun glassCircle(res: Int, iconTint: Int, tint: Int, enabled: Boolean) =
        Glass.pane(this, aura, BUTTON_DP / 2f, tint = tint, press = enabled).apply {
            addView(icon(res, iconTint), FrameLayout.LayoutParams(-1, -1))
        }

    private fun icon(res: Int, tint: Int) = ImageView(this).apply {
        setImageResource(res); imageTintList = android.content.res.ColorStateList.valueOf(tint)
        scaleType = ImageView.ScaleType.CENTER_INSIDE; setPadding(dp(22), dp(22), dp(22), dp(22))
    }

    /** A call control: clear glass, filled with the text colour while it is on (Mute, Speaker, Hold), as on the iPhone. */
    private fun control(res: Int, t: String, on: Boolean, enabled: Boolean = true, onClick: () -> Unit) = labelled(
        glassCircle(res, getColor(if (on) R.color.background else R.color.text), if (on) getColor(R.color.text) else Color.TRANSPARENT, enabled),
        t, enabled, onClick)

    /** A main action: glass in its colour with a white icon (Accept, Decline, End). */
    private fun action(res: Int, t: String, colorId: Int, onClick: () -> Unit) =
        labelled(glassCircle(res, Color.WHITE, getColor(colorId), enabled = true), t, onClick = onClick)

    private fun endButton(cid: String) = action(R.drawable.ic_ui_call_end, getString(R.string.end_call), R.color.call_end) { CallRegistry.end(cid) }

    /** A SIM to place the call on: a glass pill with its name. */
    private fun simPill(t: String, onClick: () -> Unit) = cell(Glass.pane(this, aura, PILL_DP / 2f, press = true).apply {
        addView(TextView(context).apply {
            text = t; textSize = 15f; typeface = Fonts.bold(context); setTextColor(getColor(R.color.text)); gravity = Gravity.CENTER
            setPadding(dp(20), dp(12), dp(20), dp(12))
        })
        setOnClickListener { onClick(); shape = ""; soon() }
    })

    /** A keypad key: the digit and its letters on glass; plays the tone and leaves the buttons as they are. */
    private fun key(d: Char, onClick: () -> Unit) = cell(Glass.pane(this, aura, BUTTON_DP / 2f, press = true).apply {
        addView(LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
            addView(TextView(context).apply { text = d.toString(); textSize = 28f; typeface = Fonts.regular(context); setTextColor(getColor(R.color.text)); gravity = Gravity.CENTER })
            LETTERS[d]?.let { l -> addView(TextView(context).apply { text = l; textSize = 9f; letterSpacing = .2f; setTextColor(getColor(R.color.text)); gravity = Gravity.CENTER }) }
        }, FrameLayout.LayoutParams(-1, -1))
        contentDescription = d.toString()
        setOnClickListener { onClick() }
    }, dp(BUTTON_DP))

    private companion object {
        const val ORB_DP = 150
        const val PILL_DP = 48
        const val NAME_TOP_DP = 168
        const val BUTTON_DP = 76
        const val ENDED_MS = 1500L
        const val DIM_BRIGHTNESS = .04f
        val LETTERS = mapOf('2' to "ABC", '3' to "DEF", '4' to "GHI", '5' to "JKL", '6' to "MNO", '7' to "PQRS", '8' to "TUV", '9' to "WXYZ", '0' to "+")
    }
}

/** The number grouped for display by the SIM / network country ("+98 912 345 6789"); unchanged when Android cannot. */
internal fun Activity.displayNumber(n: String): String {
    val tm = getSystemService(android.telephony.TelephonyManager::class.java)
    val iso = (tm?.simCountryIso?.takeIf { it.isNotBlank() } ?: tm?.networkCountryIso?.takeIf { it.isNotBlank() }
        ?: java.util.Locale.getDefault().country).uppercase()
    return android.telephony.PhoneNumberUtils.formatNumber(n, iso) ?: n
}
