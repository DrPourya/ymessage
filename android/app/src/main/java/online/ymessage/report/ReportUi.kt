package online.ymessage.report

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.text.InputFilter
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.Toast
import online.ymessage.R
import online.ymessage.core.ProblemReport
import online.ymessage.ui.TicketChatActivity
import online.ymessage.ui.TicketsActivity

/**
 * Help › Send a problem report: a short note from the user, then online to ymessage.online as a ticket the phone can
 * follow ([Tickets]).
 */
object ReportUi {
    const val MAX_NOTE = 500
    private const val MAX_ONLINE_BYTES = 1_500_000

    fun send(a: Activity, build: () -> ProblemReport) {
        val note = EditText(a).apply {
            setHint(R.string.report_note_hint)
            filters = arrayOf(InputFilter.LengthFilter(MAX_NOTE))
            minLines = 2
            maxLines = 5
        }
        val box = FrameLayout(a).apply {
            val pad = (20 * a.resources.displayMetrics.density).toInt()
            setPadding(pad, 0, pad, 0)
            addView(note)
        }
        AlertDialog.Builder(a).setTitle(R.string.report_ask_title).setMessage(a.getString(R.string.report_ask_body))
            .setView(box)
            .setPositiveButton(R.string.report_online) { _, _ -> sendOnline(a, note.text.toString().trim(), build) }
            .setNegativeButton(R.string.action_close, null)
            .show()
    }

    /** The report with the user's note on top, so it is the first thing read. */
    private fun withNote(note: String, report: String) = if (note.isEmpty()) report else "User note: $note\n\n$report"

    private fun sendOnline(a: Activity, note: String, build: () -> ProblemReport) = work(a, {
        val reply = ReportUpload.send(withNote(note, build().build(MAX_ONLINE_BYTES)), PhoneReport.versionName(a), note)
        val ticket = Tickets.parse(reply, System.currentTimeMillis()) ?: error("bad reply")
        Tickets.add(a, ticket)
        ticket.id
    }) { id ->
        AlertDialog.Builder(a).setTitle(R.string.report_sent_title).setMessage(a.getString(R.string.report_sent_body, id))
            .setPositiveButton(R.string.action_close, null).show()
    }

    /** Help › My reports: every ticket sent from this phone, with its code, status and the team's replies. */
    /** The user's reports: straight into the conversation when there is one, otherwise the list. */
    fun track(a: Activity) {
        val tickets = Tickets.all(a)
        if (tickets.size == 1) TicketChatActivity.open(a, tickets[0])
        else a.startActivity(Intent(a, TicketsActivity::class.java))
    }

    /** Runs [job] on a worker thread behind a wait dialog, then [done] on the main thread if the screen is still there. */
    private fun <T> work(a: Activity, job: () -> T, done: (T) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        val wait = AlertDialog.Builder(a).setMessage(R.string.report_preparing).setCancelable(false).show()
        Thread({
            val result = runCatching(job)
            main.post {
                runCatching { wait.dismiss() }
                if (a.isFinishing || a.isDestroyed) return@post
                result.onSuccess(done)
                    .onFailure { Toast.makeText(a, a.getString(R.string.report_failed, it.message ?: it.javaClass.simpleName), Toast.LENGTH_LONG).show() }
            }
        }, "report").start()
    }
}
