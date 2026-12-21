package online.ymessage.ui

import android.media.AudioManager
import android.media.ToneGenerator
import android.provider.Settings
import android.text.Editable
import android.text.InputFilter
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.TextView
import online.ymessage.R
import online.ymessage.data.UssdCode
import org.json.JSONObject

/**
 * iOS's Keypad: the SIM to call from (on a dual-SIM phone), the number in large digits with the contact it belongs to
 * under it, twelve round grey keys with a glass rim, and one green Call button with delete beside it. Always left to
 * right. The keys are library glass over [ground], a plain view under the keypad: glass that sampled its own parent
 * turned the keypad black.
 */
internal class DialerKeypad(private val host: DialerActivity, private val ground: View) : LinearLayout(host) {
    private val sims = runCatching { host.app.sims.sims() }.getOrDefault(emptyList()).sortedBy { it.optInt("slot") }
    private var sim: JSONObject? = sims.firstOrNull()
    private val simPill = host.label("", 13f, R.color.text)
    private val number = EditText(host)
    private val match = host.label("", 15f, R.color.ios_blue)
    private val delete = host.icon(R.drawable.ic_ui_backspace, R.color.text, 30)
    private var tones: ToneGenerator? = null

    init {
        orientation = VERTICAL; gravity = Gravity.CENTER_HORIZONTAL; layoutDirection = View.LAYOUT_DIRECTION_LTR
        addView(View(host), LayoutParams(1, 0, 1f))
        if (sims.size > 1) addView(android.widget.FrameLayout(host).apply {
            background = android.graphics.drawable.GradientDrawable().apply { cornerRadius = host.dp(16).toFloat(); setColor(host.getColor(R.color.ios_fill)) }
            addView(simPill.apply { setPadding(host.dp(14), host.dp(6), host.dp(14), host.dp(6)) })
            pressable(Press.ROW)
            setOnClickListener { pickSim() }
        }, LayoutParams(-2, -2).apply { bottomMargin = host.dp(8) })
        showSim()
        addView(number.apply {
            tag = NUMBER_TAG; showSoftInputOnFocus = false; isSingleLine = true; background = null; setPadding(0, 0, 0, 0)
            setTextColor(host.getColor(R.color.text)); typeface = Fonts.regular(host); filters = arrayOf(DIALABLE); gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER; textDirection = View.TEXT_DIRECTION_LTR
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
                override fun afterTextChanged(s: Editable) = typed()
            })
        }, LayoutParams(-1, host.dp(52)).apply { marginStart = host.dp(24); marginEnd = host.dp(24) })
        addView(match.apply { gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER; textDirection = View.TEXT_DIRECTION_FIRST_STRONG; visibility = View.INVISIBLE; pressable(Press.ROW) },
            LayoutParams(-2, host.dp(26)).apply { bottomMargin = host.dp(12) })
        for (line in listOf("123", "456", "789", "*0#")) addView(LinearLayout(host).apply {
            orientation = HORIZONTAL; gravity = Gravity.CENTER
            for (d in line) addView(key(d), keyParams())
        })
        addView(LinearLayout(host).apply {
            orientation = HORIZONTAL; gravity = Gravity.CENTER
            addView(View(host), keyParams())
            addView(callKey(), keyParams())
            addView(delete.apply {
                scaleType = android.widget.ImageView.ScaleType.CENTER; visibility = View.INVISIBLE; pressable()
                contentDescription = host.getString(R.string.dial_delete)
                setOnClickListener { erase() }
                setOnLongClickListener { setNumber(""); true }
            }, keyParams())
        })
        addView(View(host), LayoutParams(1, 0, .4f))
    }

    fun inset(top: Int, bottom: Int) = setPadding(0, top, 0, bottom)

    fun setNumber(n: String) {
        number.setText(n)
        number.setSelection(number.length())
    }

    fun bookChanged() = typed()

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val wanted = Settings.System.getInt(host.contentResolver, Settings.System.DTMF_TONE_WHEN_DIALING, 1) == 1
        if (wanted) tones = runCatching { ToneGenerator(AudioManager.STREAM_DTMF, TONE_VOLUME) }.getOrNull()
    }

    override fun onDetachedFromWindow() {
        tones?.release(); tones = null
        super.onDetachedFromWindow()
    }

    private fun typed() {
        val n = number.text.toString()
        delete.visibility = if (n.isEmpty()) View.INVISIBLE else View.VISIBLE
        number.textSize = if (n.length > LONG_NUMBER) 24f else 36f
        val best = DialMatch.find(n, host.book.entries).firstOrNull()
        val addable = best == null && n.length >= 3 && host.book.forNumber(n) == null && !UssdCode.valid(n)
        match.visibility = if (best == null && !addable) View.INVISIBLE else View.VISIBLE
        match.text = best?.name ?: host.getString(R.string.dialer_add_contact)
        match.setOnClickListener { if (best != null) setNumber(best.number) else host.addContact(n) }
    }

    private fun type(c: Char) {
        val (from, to) = selection()
        number.text.replace(from, to, c.toString())
        TONES[c]?.let { tones?.startTone(it, TONE_MS) }
    }

    private fun erase() {
        val (from, to) = selection()
        if (from != to) number.text.delete(from, to) else if (from > 0) number.text.delete(from - 1, from)
    }

    private fun selection(): Pair<Int, Int> {
        val a = number.selectionStart.coerceAtLeast(0)
        val b = number.selectionEnd.coerceAtLeast(0)
        return minOf(a, b) to maxOf(a, b)
    }

    /** iOS: Call with nothing typed brings back the last number called; a second tap calls it. */
    private fun call() {
        val n = number.text.toString()
        if (n.isEmpty()) { host.lastDialed()?.let(::setNumber); return }
        if (host.place(n, sim?.optInt("sub"))) setNumber("")
    }

    private fun showSim() {
        val s = sim ?: return
        val carrier = s.optString("name").takeIf { it.isNotBlank() }
        simPill.text = listOfNotNull(host.getString(R.string.dial_sim, s.optInt("slot") + 1), carrier).joinToString(" · ")
    }

    private fun pickSim() = PopupMenu(host, simPill).apply {
        sims.forEachIndexed { i, s ->
            menu.add(0, i, i, listOfNotNull(host.getString(R.string.dial_sim, s.optInt("slot") + 1), s.optString("name").takeIf { it.isNotBlank() }).joinToString(" · "))
        }
        setOnMenuItemClickListener { sim = sims[it.itemId]; showSim(); true }
    }.show()

    private fun keyParams() = LayoutParams(host.dp(KEY_DP), host.dp(KEY_DP)).apply { setMargins(host.dp(14), host.dp(8), host.dp(14), host.dp(8)) }

    /** A round glass key: the digit with its letters tight under it; long presses give + on 0 and voicemail on 1. */
    private fun key(d: Char) = glassKey(R.color.ios_key_glass).apply {
        contentDescription = d.toString()
        val face = LinearLayout(host).apply { orientation = VERTICAL; gravity = Gravity.CENTER }
        addView(face, android.widget.FrameLayout.LayoutParams(-2, -2, Gravity.CENTER))
        face.addView(TextView(host).apply {
            text = d.toString(); textSize = DIGIT_SP[d] ?: DIGIT_SP_PLAIN; typeface = Fonts.regular(host); setTextColor(host.getColor(R.color.text))
            gravity = Gravity.CENTER; includeFontPadding = false
            if (d == '*') translationY = host.dp(STAR_DROP_DP).toFloat()   // the font sets * high; iOS centres it
        }, LayoutParams(-2, -2))
        LETTERS[d]?.let { l ->
            face.addView(TextView(host).apply {
                text = l; textSize = if (d == '0') PLUS_SP else LETTERS_SP; letterSpacing = if (d == '0') 0f else .16f
                typeface = if (d == '0') Fonts.regular(host) else Fonts.bold(host); setTextColor(host.getColor(R.color.text))
                gravity = Gravity.CENTER; includeFontPadding = false
            }, LayoutParams(-2, -2).apply { topMargin = -host.dp(LETTERS_LIFT_DP) })
        }
        setOnClickListener { type(d) }
        when (d) {
            '0' -> Glass.onHold(this) { type('+') }
            '1' -> Glass.onHold(this) { host.voicemail() }
        }
    }

    /** iOS's green Call button: the same glass, in green. */
    private fun callKey() = glassKey(R.color.ok).apply {
        contentDescription = host.getString(R.string.dial)
        addView(host.icon(R.drawable.ic_ui_call, android.R.color.white, 34), android.widget.FrameLayout.LayoutParams(host.dp(34), host.dp(34), Gravity.CENTER))
        setOnClickListener { call() }
    }

    /** A round key of iOS 26's Liquid Glass in [colorId], swelling under the finger. */
    private fun glassKey(colorId: Int) = Glass.pane(host, ground, KEY_DP / 2f, tint = host.getColor(colorId), press = true)

    companion object {
        /** Finds the typed number in tests. */
        const val NUMBER_TAG = "dial_number"
        private const val LONG_NUMBER = 14
        /** Typed or pasted: only what can be dialed, Persian and Arabic digits turned into Latin ones. */
        private val DIALABLE = InputFilter { src, start, end, _, _, _ ->
            val kept = buildString {
                for (i in start until end) {
                    val c = src[i]
                    val digit = Character.digit(c, 10)
                    if (digit >= 0) append(digit) else if (c in "+*#") append(c)
                }
            }
            if (kept == src.subSequence(start, end).toString()) null else kept
        }
        private const val KEY_DP = 78
        private const val DIGIT_SP_PLAIN = 36f
        private val DIGIT_SP = mapOf('*' to 46f, '#' to 34f)
        private const val STAR_DROP_DP = 7
        private const val LETTERS_SP = 10f
        private const val PLUS_SP = 17f
        /** The digit's line leaves room under it for descenders it never has: iOS sets the letters right under the digit. */
        private const val LETTERS_LIFT_DP = 5
        private const val TONE_VOLUME = 80
        private const val TONE_MS = 120
        private val LETTERS = mapOf('2' to "ABC", '3' to "DEF", '4' to "GHI", '5' to "JKL", '6' to "MNO", '7' to "PQRS", '8' to "TUV", '9' to "WXYZ", '0' to "+", '1' to " ")
        private val TONES = mapOf('0' to ToneGenerator.TONE_DTMF_0, '1' to ToneGenerator.TONE_DTMF_1, '2' to ToneGenerator.TONE_DTMF_2,
            '3' to ToneGenerator.TONE_DTMF_3, '4' to ToneGenerator.TONE_DTMF_4, '5' to ToneGenerator.TONE_DTMF_5, '6' to ToneGenerator.TONE_DTMF_6,
            '7' to ToneGenerator.TONE_DTMF_7, '8' to ToneGenerator.TONE_DTMF_8, '9' to ToneGenerator.TONE_DTMF_9,
            '*' to ToneGenerator.TONE_DTMF_S, '#' to ToneGenerator.TONE_DTMF_P)
    }
}
