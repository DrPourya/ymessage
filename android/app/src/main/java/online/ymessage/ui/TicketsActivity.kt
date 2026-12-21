package online.ymessage.ui

import android.text.format.DateUtils
import online.ymessage.R
import online.ymessage.report.Tickets

/** The reports this phone sent online, newest first, each opening its conversation; a dot marks a new reply. */
class TicketsActivity : Screen() {

    override fun build() {
        topBar(getString(R.string.tickets_title), true)
        val tickets = Tickets.all(this)
        if (tickets.isEmpty()) {
            content.addView(muted(getString(R.string.tickets_none), 14f))
            return
        }
        val list = card()
        for (t in tickets) {
            val sent = DateUtils.formatDateTime(this, t.at, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_ABBREV_MONTH)
            val unread = Tickets.isUnread(this, t)
            row(list, R.drawable.ic_ui_chat, if (unread) Tone.ACCENT else Tone.NEUTRAL, "⁦${t.id}⁩",
                if (unread) getString(R.string.tickets_new_reply) else sent, subTone = if (unread) Tone.ACCENT else null,
                end = withDot(unread)) { TicketChatActivity.open(this, t) }
        }
    }
}
