package online.ymessage.ui

import android.provider.CallLog
import android.text.format.DateUtils
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.ScrollView
import android.widget.TextView
import online.ymessage.R
import online.ymessage.core.CallEntry
import online.ymessage.core.Contact
import online.ymessage.core.Phone
import online.ymessage.core.Sms
import online.ymessage.core.numberKey

/**
 * iOS's Calls page: the large title (Calls, or Missed while filtered), the favourites as photo cards four to a row,
 * then Recents with repeated calls from one number folded into one row, each with its info button.
 */
internal class DialerCalls(private val host: DialerActivity) : ScrollView(host) {
    private val list = LinearLayout(host).apply { orientation = LinearLayout.VERTICAL; setPadding(host.dp(16), 0, host.dp(16), 0) }
    private val title = host.largeTitle(host.getString(R.string.tab_calls))
    private val filter = ImageView(host)
    private val favouritesTitle = host.sectionTitle(host.getString(R.string.dialer_favourites))
    private val favourites = LinearLayout(host).apply { orientation = LinearLayout.VERTICAL }
    private val recents = LinearLayout(host).apply { orientation = LinearLayout.VERTICAL }
    private var calls: List<CallEntry> = emptyList()
    private var missedOnly = false

    init {
        isVerticalScrollBarEnabled = false; isFillViewport = true; clipToPadding = false
        val header = LinearLayout(host).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        header.addView(title, LinearLayout.LayoutParams(0, -2, 1f))
        header.addView(filter.apply {
            setImageResource(R.drawable.ic_ui_filter); scaleType = ImageView.ScaleType.CENTER; pressable()
            contentDescription = host.getString(R.string.dialer_filter)
            setOnClickListener { missedOnly = !missedOnly; showFilter(); showRecents() }
        }, LinearLayout.LayoutParams(host.dp(36), host.dp(36)))
        list.addView(header)
        list.addView(favouritesTitle)
        list.addView(favourites)
        list.addView(host.sectionTitle(host.getString(R.string.dialer_recents)))
        list.addView(recents)
        addView(list)
        showFilter()
    }

    fun inset(top: Int, bottom: Int) = setPadding(0, top, 0, bottom)

    fun setCalls(c: List<CallEntry>) { calls = c; showRecents() }

    fun lastDialed(): String? = calls.firstOrNull { it.type == CallLog.Calls.OUTGOING_TYPE && it.num.isNotEmpty() }?.num

    /** After the contacts are (re)read: names, photos and the favourites all come from them. */
    fun bookChanged() { showFavourites(); showRecents() }

    /** iOS's filter: blue on a filled circle while only missed calls show, and the title says so. */
    private fun showFilter() {
        title.text = host.getString(if (missedOnly) R.string.dialer_missed else R.string.tab_calls)
        filter.imageTintList = android.content.res.ColorStateList.valueOf(host.getColor(if (missedOnly) android.R.color.white else R.color.ios_blue))
        filter.background = android.graphics.drawable.GradientDrawable().apply {
            shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(host.getColor(if (missedOnly) R.color.ios_blue else R.color.ios_fill))
        }
    }

    private fun showFavourites() {
        val arriving = favourites.childCount == 0
        favourites.removeAllViews()
        val all = host.book.favourites
        favouritesTitle.visibility = if (all.isEmpty()) View.GONE else View.VISIBLE
        for (row in all.chunked(COLUMNS)) favourites.addView(LinearLayout(host).apply {
            orientation = LinearLayout.HORIZONTAL
            for (c in row) addView(card(c), LinearLayout.LayoutParams(0, -2, 1f).apply { setMargins(host.dp(5), host.dp(7), host.dp(5), host.dp(7)) })
            repeat(COLUMNS - row.size) { addView(View(host), LinearLayout.LayoutParams(0, 1, 1f).apply { setMargins(host.dp(5), 0, host.dp(5), 0) }) }
        })
        if (arriving && all.isNotEmpty()) arrive()
    }

    /** The cards come in one after another, and the recents below slide down to make room rather than jump. */
    private fun arrive() {
        list.layoutTransition = android.animation.LayoutTransition().apply {
            enableTransitionType(android.animation.LayoutTransition.CHANGING)
            setDuration(ARRIVE_MS); setInterpolator(android.animation.LayoutTransition.CHANGING, EASE)
        }
        favouritesTitle.alpha = 0f
        favouritesTitle.animate().alpha(1f).setDuration(ARRIVE_MS).setInterpolator(EASE).start()
        var i = 0
        for (r in 0 until favourites.childCount) {
            val row = favourites.getChildAt(r) as LinearLayout
            for (k in 0 until row.childCount) {
                val card = row.getChildAt(k)
                card.alpha = 0f; card.scaleX = .9f; card.scaleY = .9f; card.translationY = host.dp(10).toFloat()
                card.animate().alpha(1f).scaleX(1f).scaleY(1f).translationY(0f)
                    .setStartDelay(STAGGER_MS * i++).setDuration(ARRIVE_MS).setInterpolator(EASE)
                    .withEndAction { list.layoutTransition = null }.start()
            }
        }
    }

    /** One favourite: the photo filling a tall rounded card, the name under it beside a small phone; a tap calls. */
    private fun card(c: Contact): View = FrameLayout(host).apply {
        tag = c
        addView(cardBody(c))
        addView(host.label("", 11f, android.R.color.white).apply {
            visibility = View.GONE; maxLines = 2; ellipsize = android.text.TextUtils.TruncateAt.END; gravity = Gravity.CENTER
            setPadding(host.dp(8), host.dp(5), host.dp(8), host.dp(5))
            background = android.graphics.drawable.GradientDrawable().apply { cornerRadius = host.dp(12).toFloat(); setColor(host.getColor(R.color.ios_blue)) }
        }, FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.CENTER_HORIZONTAL).apply { topMargin = host.dp(6); marginStart = host.dp(4); marginEnd = host.dp(4) })
    }

    /** A text from a favourite: a short bubble on their card for a few seconds, as iMessage does on its pins. */
    fun textArrived(sms: Sms) {
        val key = numberKey(sms.addr).takeIf { it.isNotEmpty() } ?: return
        for (r in 0 until favourites.childCount) {
            val row = favourites.getChildAt(r) as LinearLayout
            for (k in 0 until row.childCount) {
                val card = row.getChildAt(k) as? FrameLayout ?: continue
                if ((card.tag as? Contact)?.phones?.none { numberKey(it.n) == key } != false) continue
                showBubble(card.getChildAt(1) as TextView, sms.body.trim().take(BUBBLE_CHARS))
            }
        }
    }

    private fun showBubble(bubble: TextView, text: String) {
        bubble.text = text; bubble.visibility = View.VISIBLE
        bubble.alpha = 0f; bubble.scaleX = .8f; bubble.scaleY = .8f
        bubble.animate().cancel()
        bubble.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(ARRIVE_MS).setInterpolator(EASE).withEndAction {
            bubble.animate().alpha(0f).setStartDelay(BUBBLE_MS).setDuration(ARRIVE_MS).withEndAction { bubble.visibility = View.GONE }.start()
        }.start()
    }

    private fun cardBody(c: Contact) = LinearLayout(host).apply {
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL; pressable(Press.GLASS)
        addView(AvatarView(host, CARD_CORNER_DP, CARD_ASPECT).apply { show(c.name, host.book.photo(c)) }, LinearLayout.LayoutParams(-1, -2))
        addView(LinearLayout(host).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER; setPadding(0, host.dp(6), 0, 0)
            addView(host.icon(R.drawable.ic_ui_call, R.color.muted, 11).apply { (layoutParams as LinearLayout.LayoutParams).marginEnd = host.dp(3) })
            addView(host.label(c.name, 12f, R.color.muted))
        })
        setOnClickListener { c.phones.firstOrNull()?.let { host.place(it.n, null) } }
        setOnLongClickListener { favouriteMenu(this, c); true }
    }

    private fun favouriteMenu(anchor: View, c: Contact) = PopupMenu(host, anchor).apply {
        c.phones.forEachIndexed { i, p -> menu.add(0, i, i, "${host.getString(R.string.dial)} · ⁦${p.n}⁩") }
        menu.add(0, REMOVE, c.phones.size, R.string.fav_remove)
        setOnMenuItemClickListener { item ->
            if (item.itemId == REMOVE) host.setFavourite(c, false) else host.place(c.phones[item.itemId].n, null)
            true
        }
    }.show()

    private fun showRecents() {
        recents.removeAllViews()
        val rows = folded()
        if (rows.isEmpty()) {
            recents.addView(host.label(host.getString(R.string.dialer_recents_empty), 15f, R.color.muted).apply { setPadding(host.dp(4), host.dp(8), 0, 0) })
            return
        }
        for ((i, r) in rows.withIndex()) {
            if (i > 0) recents.addView(host.separator(AVATAR_DP + ROW_GAP_DP))
            recents.addView(recentRow(r.first, r.second))
        }
    }

    /** Calls in a row from one number, all missed or all not, become one row with their count, as iOS shows them. */
    private fun folded(): List<Pair<CallEntry, Int>> {
        val out = ArrayList<Pair<CallEntry, Int>>()
        for (e in calls) {
            if (missedOnly && e.type != CallLog.Calls.MISSED_TYPE) continue
            val last = out.lastOrNull()
            val same = last != null && e.num.isNotEmpty() && numberKey(last.first.num) == numberKey(e.num) &&
                (last.first.type == CallLog.Calls.MISSED_TYPE) == (e.type == CallLog.Calls.MISSED_TYPE)
            if (same) out[out.lastIndex] = last!!.first to last.second + 1 else out += e to 1
        }
        return out
    }

    private fun recentRow(e: CallEntry, count: Int): View {
        val contact = host.book.forNumber(e.num)
        val missed = e.type == CallLog.Calls.MISSED_TYPE
        val name = contact?.name ?: e.name ?: e.num.takeIf { it.isNotEmpty() }?.let { "⁦$it⁩" } ?: host.getString(R.string.unknown_caller)
        val row = LinearLayout(host).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; minimumHeight = host.dp(60); pressable(Press.ROW)
            setOnClickListener { if (e.num.isNotEmpty()) host.place(e.num, e.sub) }
            setOnLongClickListener { recentMenu(this, e, contact); true }
        }
        row.addView(AvatarView(host).apply { show(contact?.name ?: e.name ?: "", contact?.let(host.book::photo)) },
            LinearLayout.LayoutParams(host.dp(AVATAR_DP), host.dp(AVATAR_DP)).apply { marginEnd = host.dp(ROW_GAP_DP) })
        val lines = LinearLayout(host).apply { orientation = LinearLayout.VERTICAL; setPadding(0, host.dp(8), 0, host.dp(8)) }
        lines.addView(host.label(if (count > 1) "$name ($count)" else name, 17f, if (missed) R.color.ios_red else R.color.text))
        lines.addView(host.label(detail(e), 14f, R.color.muted))
        row.addView(lines, LinearLayout.LayoutParams(0, -2, 1f))
        row.addView(host.label(whenText(e.date), 15f, R.color.muted).apply { setPadding(host.dp(8), 0, host.dp(4), 0) })
        row.addView(host.icon(R.drawable.ic_ui_info, R.color.ios_blue, 22).apply {
            contentDescription = host.getString(R.string.dialer_info); pressable()
            setOnClickListener { if (contact != null) host.openContact(contact) else if (e.num.isNotEmpty()) host.openContact(unsaved(e.num)) }
        })
        return row
    }

    /** A number with no contact, shown on the same page as one. */
    private fun unsaved(number: String) = Contact(-1, number, listOf(Phone(number, "mobile")), emptyList(), null, false)

    private fun recentMenu(anchor: View, e: CallEntry, contact: Contact?) = PopupMenu(host, anchor).apply {
        if (e.num.isNotEmpty()) menu.add(0, EDIT, 0, R.string.dialer_edit_number)
        if (contact == null && e.num.isNotEmpty()) menu.add(0, ADD, 2, R.string.dialer_add_contact)
        if (contact != null) menu.add(0, FAVOURITE, 1, if (contact.starred) R.string.fav_remove else R.string.fav_add)
        setOnMenuItemClickListener { item ->
            when (item.itemId) {
                EDIT -> host.toKeypad(e.num)
                ADD -> host.addContact(e.num)
                FAVOURITE -> contact?.let { host.setFavourite(it, !it.starred) }
            }
            true
        }
    }.show()

    /** The kind of call and, on a dual-SIM phone, the SIM it came on. */
    private fun detail(e: CallEntry): String {
        val kind = host.getString(when (e.type) {
            CallLog.Calls.MISSED_TYPE -> R.string.call_type_missed
            CallLog.Calls.OUTGOING_TYPE -> R.string.call_type_out
            CallLog.Calls.REJECTED_TYPE -> R.string.call_type_rejected
            CallLog.Calls.BLOCKED_TYPE -> R.string.call_type_blocked
            else -> R.string.call_type_in
        })
        return listOfNotNull(kind, host.simName(e.sub)).joinToString(" · ")
    }

    private fun whenText(date: Long): String {
        val flags = when {
            DateUtils.isToday(date) -> DateUtils.FORMAT_SHOW_TIME
            System.currentTimeMillis() - date < DateUtils.WEEK_IN_MILLIS -> DateUtils.FORMAT_SHOW_WEEKDAY
            else -> DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_NUMERIC_DATE
        }
        return DateUtils.formatDateTime(host, date, flags)
    }

    private companion object {
        const val ARRIVE_MS = 380L
        const val STAGGER_MS = 45L
        const val BUBBLE_MS = 6000L
        const val BUBBLE_CHARS = 40
        val EASE = android.view.animation.PathInterpolator(.2f, 0f, 0f, 1f)
        const val COLUMNS = 4
        const val CARD_ASPECT = .66f
        const val CARD_CORNER_DP = 16f
        const val AVATAR_DP = 40
        const val ROW_GAP_DP = 12
        const val REMOVE = 1000
        const val EDIT = 1
        const val ADD = 9
        const val FAVOURITE = 2
    }
}
