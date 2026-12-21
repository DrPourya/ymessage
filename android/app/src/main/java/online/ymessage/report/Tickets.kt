package online.ymessage.report

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Problem reports sent online, kept on this phone as tickets: the server's id and the secret token that reads it
 * back at ymessage.online/api/ticket, with the team's replies from the admin panel.
 */
object Tickets {
    data class Ticket(val id: String, val token: String, val at: Long)
    /** One message of the conversation: [fromUser] the phone's own, otherwise the team's. */
    data class Reply(val at: Long, val text: String, val fromUser: Boolean = false, val kind: String = "", val file: String = "")
    data class State(val status: String, val replies: List<Reply>, val note: String = "", val at: Long = 0) {
        val teamReplies get() = replies.count { !it.fromUser }
        val closed get() = status == "closed"
    }

    /** The server refused a message to a closed ticket. */
    class ClosedException : Exception("closed")

    private const val ENDPOINT = "https://ymessage.online/api/ticket"
    private const val PREFS = "tickets"
    private const val KEY = "list"
    private const val SEEN = "seen_"
    private const val TEAM = "team_"
    private const val KEEP = 20
    const val MAX_MESSAGE = 2000
    private val ID = Regex("^([0-9]{8}|[a-f0-9]{12})$")
    private val TOKEN = Regex("^[a-f0-9]{32}$")

    /** Parses the upload reply "id token"; null if it is not one. */
    fun parse(reply: String, now: Long): Ticket? {
        val parts = reply.trim().split(' ')
        if (parts.size != 2 || !ID.matches(parts[0]) || !TOKEN.matches(parts[1])) return null
        return Ticket(parts[0], parts[1], now)
    }

    fun all(c: Context): List<Ticket> {
        val raw = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return emptyList()
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return (0 until arr.length()).mapNotNull { i ->
            arr.optJSONObject(i)?.let { Ticket(it.optString("id"), it.optString("token"), it.optLong("at")) }
        }.filter { ID.matches(it.id) && TOKEN.matches(it.token) }
    }

    fun add(c: Context, t: Ticket) {
        val arr = JSONArray()
        (listOf(t) + all(c)).take(KEEP).forEach { arr.put(JSONObject().put("id", it.id).put("token", it.token).put("at", it.at)) }
        c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, arr.toString()).apply()
    }

    /** The ticket as the server has it now; null if it is gone (deleted in the panel). Blocking. */
    fun fetch(t: Ticket): State? = call(t, null)

    /** Adds the user's [text] to the conversation; returns the ticket as saved. Blocking. */
    fun send(t: Ticket, text: String): State? = call(t, "text=" + URLEncoder.encode(text.take(MAX_MESSAGE), "UTF-8"))

    /** A fresh log (gzip of the report text) on the ticket, so the team sees it after an update. Blocking. */
    fun sendLog(t: Ticket, reportText: String): State? =
        call(t, gzip(reportText.toByteArray(Charsets.UTF_8)), "application/octet-stream", "log")

    /** A picture (JPEG bytes) on the ticket. Blocking. */
    fun sendImage(t: Ticket, jpeg: ByteArray): State? = call(t, jpeg, "image/jpeg", "image")

    /** One of the ticket's pictures, as JPEG bytes. Blocking. */
    fun fetchImage(t: Ticket, file: String): ByteArray {
        val c = URL("$ENDPOINT?id=${t.id}&t=${t.token}&f=$file").openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 15_000
            c.readTimeout = 30_000
            check(c.responseCode == 200) { "HTTP ${c.responseCode}" }
            return c.inputStream.use { it.readBytes() }
        } finally {
            c.disconnect()
        }
    }

    private fun gzip(data: ByteArray): ByteArray =
        java.io.ByteArrayOutputStream().also { out -> java.util.zip.GZIPOutputStream(out).use { it.write(data) } }.toByteArray()

    private fun call(t: Ticket, form: String?): State? =
        call(t, form?.toByteArray(Charsets.UTF_8), "application/x-www-form-urlencoded; charset=utf-8", "text")

    private fun call(t: Ticket, body: ByteArray?, type: String, kind: String): State? {
        val c = URL("$ENDPOINT?id=${t.id}&t=${t.token}&kind=$kind").openConnection() as HttpURLConnection
        try {
            c.connectTimeout = 15_000
            c.readTimeout = 30_000
            if (body != null) {
                c.requestMethod = "POST"
                c.doOutput = true
                c.setFixedLengthStreamingMode(body.size)
                c.setRequestProperty("Content-Type", type)
                c.outputStream.use { it.write(body) }
            }
            val code = c.responseCode
            if (code == 404) return null
            if (code == 409) throw ClosedException()
            check(code == 200) { "HTTP $code" }
            return state(c.inputStream.use { it.readBytes().toString(Charsets.UTF_8) })
        } finally {
            c.disconnect()
        }
    }

    fun state(json: String): State {
        val o = JSONObject(json)
        val arr = o.optJSONArray("replies") ?: JSONArray()
        val replies = (0 until arr.length()).mapNotNull { i ->
            arr.optJSONObject(i)?.let { Reply(it.optLong("at"), it.optString("text"), it.optString("from") == "user", it.optString("kind"), it.optString("file")) }
        }
        return State(o.optString("status", "open"), replies, o.optString("note"), o.optLong("at"))
    }

    // ------------------------------------------------------------------ unread replies

    /** Remembers how many team replies [t] has now, as the last check saw it. */
    fun noteTeamReplies(c: Context, t: Ticket, s: State) = prefs(c).edit().putInt(TEAM + t.id, s.teamReplies).apply()

    /** The user has read [t] as it is in [s]. */
    fun markRead(c: Context, t: Ticket, s: State) =
        prefs(c).edit().putInt(TEAM + t.id, s.teamReplies).putInt(SEEN + t.id, s.teamReplies).apply()

    fun isUnread(c: Context, t: Ticket) = prefs(c).let { it.getInt(TEAM + t.id, 0) > it.getInt(SEEN + t.id, 0) }

    fun anyUnread(c: Context) = all(c).any { isUnread(c, it) }

    /** Asks the server about every ticket and remembers the team's replies; true if the unread state changed. Blocking. */
    fun check(c: Context): Boolean {
        val before = anyUnread(c)
        for (t in all(c)) runCatching { fetch(t) }.getOrNull()?.let { noteTeamReplies(c, t, it) }
        return anyUnread(c) != before
    }

    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
