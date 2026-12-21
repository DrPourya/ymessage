package online.ymessage.ui

import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.text.InputFilter
import android.text.format.DateUtils
import android.view.Gravity
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Toast
import online.ymessage.R
import online.ymessage.report.ChatImage
import online.ymessage.report.PhoneReport
import online.ymessage.report.Tickets
import android.app.Activity
import android.graphics.Bitmap
import android.net.Uri

/**
 * One report as a conversation, as in iMessage: the user's note and messages in blue bubbles at the end side, the
 * team's in white at the start, and a composer under them. Refreshes while open; seeing it marks its replies read.
 */
class TicketChatActivity : Screen() {

    private lateinit var ticket: Tickets.Ticket
    private var state: Tickets.State? = null
    private var failed = false
    private var sending = false
    private val pictures = HashMap<String, Bitmap>()
    private val logSlot by lazy { busySlot(R.drawable.ic_ui_bug_report, R.string.chat_send_log) { sendLog() } }
    private val imageSlot by lazy { busySlot(R.drawable.ic_ui_image, R.string.chat_send_image) { pickImage() } }
    private val composer by lazy { composerView() }
    private val input by lazy { composer.getChildAt(0) as EditText }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        val id = intent.getStringExtra(EXTRA_ID)
        val found = Tickets.all(this).firstOrNull { it.id == id }
        super.onCreate(savedInstanceState)
        if (found == null) { finish(); return }
        ticket = found
    }

    override fun onResume() {
        super.onResume()
        if (::ticket.isInitialized) load()
    }

    override fun build() {
        if (!::ticket.isInitialized) return
        topBar(getString(R.string.tickets_code, "⁦${ticket.id}⁩", stamp(ticket.at)), true)
        val s = state
        content.addView(muted(statusLine(s)).apply { gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER },
            LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(12) })
        if (s != null) {
            if (s.note.isNotEmpty()) bubble(s.note, s.at.takeIf { it > 0 }?.times(1000) ?: ticket.at, mine = true)
            for (r in s.replies) when (r.kind) {
                "log" -> bubble(getString(R.string.chat_log_sent), r.at * 1000, r.fromUser)
                "image" -> pictureBubble(r)
                else -> bubble(r.text, r.at * 1000, r.fromUser)
            }
            if (s.replies.none { !it.fromUser }) content.addView(muted(getString(R.string.chat_waiting)).apply {
                gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER; setPadding(dp(24), dp(12), dp(24), 0)
            })
        }
        (composer.parent as? LinearLayout)?.removeView(composer)
        if (s?.closed == true) bottom.addView(muted(getString(R.string.chat_closed)).apply {
            gravity = Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER; setPadding(0, dp(12), 0, dp(12))
        }) else bottom.addView(composer, LinearLayout.LayoutParams(-1, -2))
        scrollToEnd()
    }

    private fun statusLine(s: Tickets.State?) = getString(when {
        s == null && failed -> R.string.tickets_offline
        s == null -> R.string.chat_loading
        s.closed -> R.string.tickets_closed
        s.status == "answered" -> R.string.tickets_answered
        else -> R.string.tickets_open
    })

    /** A message: a rounded bubble at the end side (the user's, blue) or the start (the team's), its time under it. */
    private fun bubble(t: String, at: Long, mine: Boolean) {
        val side = if (mine) Gravity.END else Gravity.START
        val text = text(t, 16f, if (mine) android.R.color.white else R.color.text).apply {
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG
            setTextIsSelectable(true)
            maxWidth = resources.displayMetrics.widthPixels * 3 / 4
            setPadding(dp(14), dp(9), dp(14), dp(9))
            background = shape(if (mine) R.color.accent else R.color.ios_card, BUBBLE_RADIUS_DP)
        }
        content.addView(text, LinearLayout.LayoutParams(-2, -2).apply { gravity = side; topMargin = dp(6) })
        content.addView(muted(stamp(at), 11f).apply { setPadding(dp(6), dp(2), dp(6), 0) },
            LinearLayout.LayoutParams(-2, -2).apply { gravity = side })
    }

    /** A picture message: a thumbnail loaded in the background (kept for this screen), tap to open it large. */
    private fun pictureBubble(r: Tickets.Reply) {
        val side = if (r.fromUser) Gravity.END else Gravity.START
        val w = resources.displayMetrics.widthPixels * 3 / 5
        val view = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = shape(R.color.ios_card, BUBBLE_RADIUS_DP)
            clipToOutline = true
            pictures[r.file]?.let { setImageBitmap(it) }
        }
        content.addView(view, LinearLayout.LayoutParams(w, w * 3 / 4).apply { gravity = side; topMargin = dp(6) })
        content.addView(muted(stamp(r.at * 1000), 11f).apply { setPadding(dp(6), dp(2), dp(6), 0) },
            LinearLayout.LayoutParams(-2, -2).apply { gravity = side })
        if (pictures[r.file] == null) loadPicture(r.file, w, view)
        view.setOnClickListener { pictures[r.file]?.let { showLarge(r.file) } }
    }

    private fun loadPicture(file: String, width: Int, into: ImageView) = background({
        ChatImage.thumb(Tickets.fetchImage(ticket, file), width * 2)
    }) { r ->
        r.getOrNull()?.let { pictures[file] = it; into.setImageBitmap(it) }
    }

    private fun showLarge(file: String) {
        val view = ImageView(this).apply { setImageBitmap(pictures[file]); adjustViewBounds = true; setPadding(dp(8), dp(8), dp(8), dp(8)) }
        android.app.AlertDialog.Builder(this).setView(view).setPositiveButton(R.string.action_close, null).show()
    }

    /** Builds a fresh report like the Help button does and attaches it to this ticket. */
    private fun sendLog() {
        if (sending) return
        sending = true
        setBusy(logSlot, true)
        background({ Tickets.sendLog(ticket, PhoneReport.build(app).build(MAX_LOG_BYTES)) }) { r -> finished(r) }
    }

    /** A round button that turns into a spinner (see [setBusy]) while its upload runs. */
    private fun busySlot(icon: Int, label: Int, onClick: () -> Unit) = android.widget.FrameLayout(this).apply {
        addView(roundButton(icon, label, false, onClick), android.widget.FrameLayout.LayoutParams(-1, -1))
        addView(android.widget.ProgressBar(context).apply {
            visibility = View.GONE; isIndeterminate = true; setPadding(dp(8), dp(8), dp(8), dp(8))
        }, android.widget.FrameLayout.LayoutParams(-1, -1))
    }

    private fun setBusy(slot: android.widget.FrameLayout, busy: Boolean) {
        slot.getChildAt(0).visibility = if (busy) View.INVISIBLE else View.VISIBLE
        slot.getChildAt(1).visibility = if (busy) View.VISIBLE else View.GONE
    }

    private fun pickImage() {
        if (sending) return
        startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(Intent.CATEGORY_OPENABLE), PICK_IMAGE)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val uri = data?.data
        if (requestCode != PICK_IMAGE || resultCode != Activity.RESULT_OK || uri == null || sending) return
        sending = true
        setBusy(imageSlot, true)
        background({ ChatImage.jpegOf(contentResolver, uri) }) { r ->
            val jpeg = r.getOrNull()
            if (jpeg == null) { sending = false; setBusy(imageSlot, false); Toast.makeText(this, R.string.chat_not_image, Toast.LENGTH_LONG).show() }
            else confirmImage(jpeg)
        }
    }

    /** Shows the picture as it will be sent and uploads it only on the user's OK. */
    private fun confirmImage(jpeg: ByteArray) {
        val preview = ImageView(this).apply {
            adjustViewBounds = true; setPadding(dp(16), dp(12), dp(16), 0)
            setImageBitmap(ChatImage.thumb(jpeg, resources.displayMetrics.widthPixels))
        }
        val cancel = { sending = false; setBusy(imageSlot, false) }
        android.app.AlertDialog.Builder(this).setTitle(R.string.chat_image_ask).setView(preview)
            .setPositiveButton(R.string.chat_send) { _, _ -> background({ Tickets.sendImage(ticket, jpeg) }) { r -> finished(r) } }
            .setNegativeButton(R.string.chat_cancel) { _, _ -> cancel() }
            .setOnCancelListener { cancel() }
            .show()
    }

    /** One upload done: show the saved conversation, or say it failed. */
    private fun finished(r: Result<Tickets.State?>) {
        sending = false
        setBusy(logSlot, false)
        setBusy(imageSlot, false)
        val s = r.getOrNull()
        when {
            r.exceptionOrNull() is Tickets.ClosedException -> state = state?.copy(status = "closed")
            s != null -> show(s)
            else -> Toast.makeText(this, R.string.chat_failed, Toast.LENGTH_LONG).show()
        }
        render()
    }

    private fun roundButton(icon: Int, label: Int, tint: Boolean, onClick: () -> Unit) = ImageView(this).apply {
        setImageResource(icon)
        imageTintList = ColorStateList.valueOf(col(if (tint) android.R.color.white else R.color.accent))
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(col(if (tint) R.color.accent else R.color.ios_card)) }
        setPadding(dp(9), dp(9), dp(9), dp(9))
        contentDescription = getString(label)
        pressable()
        setOnClickListener { onClick() }
    }

    private fun composerView() = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.BOTTOM
        setPadding(0, dp(8), 0, dp(4))
        val gap = LinearLayout.LayoutParams(dp(SEND_DP), dp(SEND_DP))
        addView(logSlot, gap)
        addView(imageSlot,
            LinearLayout.LayoutParams(dp(SEND_DP), dp(SEND_DP)).apply { marginStart = dp(6); marginEnd = dp(6) })
        addView(EditText(context).apply {
            hint = getString(R.string.chat_hint)
            textSize = 16f; setTextColor(col(R.color.text)); setHintTextColor(col(R.color.muted))
            typeface = Fonts.regular(context)
            textDirection = View.TEXT_DIRECTION_FIRST_STRONG
            filters = arrayOf(InputFilter.LengthFilter(Tickets.MAX_MESSAGE))
            maxLines = 5; minHeight = dp(SEND_DP)
            imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI
            setPadding(dp(16), dp(8), dp(16), dp(8))
            background = GradientDrawable().apply {
                setColor(col(R.color.ios_card)); cornerRadius = dp(SEND_DP / 2).toFloat(); setStroke(1, col(R.color.line))
            }
        }, LinearLayout.LayoutParams(0, -2, 1f))
        addView(ImageView(context).apply {
            setImageResource(R.drawable.ic_ui_arrow_back)
            rotation = if (layoutDirection == View.LAYOUT_DIRECTION_RTL) -90f else 90f   // the arrow mirrors itself
            imageTintList = ColorStateList.valueOf(col(android.R.color.white))
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(col(R.color.accent)) }
            setPadding(dp(8), dp(8), dp(8), dp(8))
            contentDescription = getString(R.string.chat_send)
            pressable()
            setOnClickListener { send() }
        }, LinearLayout.LayoutParams(dp(SEND_DP), dp(SEND_DP)).apply { marginStart = dp(8) })
    }

    private fun load(): Unit = background({ Tickets.fetch(ticket) }) { r ->
        val s = r.getOrNull()
        when {
            r.isFailure -> failed = true
            s == null -> { Toast.makeText(this, R.string.tickets_gone, Toast.LENGTH_LONG).show(); finish(); return@background }
            else -> show(s)
        }
        render()
        main.postDelayed({ load() }, REFRESH_MS)
    }

    private fun send() {
        val t = input.text.toString().trim()
        if (t.isEmpty() || sending) return
        sending = true
        background({ Tickets.send(ticket, t) }) { r ->
            sending = false
            val s = r.getOrNull()
            when {
                r.exceptionOrNull() is Tickets.ClosedException -> state = state?.copy(status = "closed")
                s != null -> { input.text.clear(); show(s) }
                else -> Toast.makeText(this, R.string.chat_failed, Toast.LENGTH_LONG).show()
            }
            render()
        }
    }

    private fun show(s: Tickets.State) {
        state = s
        failed = false
        Tickets.markRead(this, ticket, s)
    }

    /** Runs [job] off the main thread, then [done] on it while this screen is still open. */
    private fun <T> background(job: () -> T, done: (Result<T>) -> Unit) = Thread({
        val r = runCatching(job)
        runOnUiThread { if (!isFinishing && !isDestroyed) done(r) }
    }, "ticket").start()

    private fun scrollToEnd() = (content.parent as? ScrollView)?.let { sv -> sv.post { sv.fullScroll(View.FOCUS_DOWN) } }

    private fun stamp(ms: Long) = DateUtils.formatDateTime(this, ms,
        DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_ABBREV_MONTH)

    companion object {
        private const val EXTRA_ID = "ticket"
        private const val BUBBLE_RADIUS_DP = 18
        private const val SEND_DP = 40
        private const val REFRESH_MS = 20_000L
        private const val PICK_IMAGE = 41
        private const val MAX_LOG_BYTES = 1_500_000

        fun open(c: Context, t: Tickets.Ticket) = c.startActivity(Intent(c, TicketChatActivity::class.java).putExtra(EXTRA_ID, t.id))
    }
}
