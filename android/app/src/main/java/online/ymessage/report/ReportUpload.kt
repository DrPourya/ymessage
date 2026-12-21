package online.ymessage.report

import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.zip.GZIPOutputStream

/** Posts a problem report to ymessage.online; returns the server's report id. Blocking: call off the main thread. */
object ReportUpload {
    private const val ENDPOINT = "https://ymessage.online/api/report"
    // Not a secret (it ships in the APK): it only keeps stray traffic out of the report store.
    private const val APP_KEY = "ym-report-1"
    /** Posts [text] with the user's [note]; returns the raw reply "id token" (see [Tickets.parse]). */
    fun send(text: String, version: String, note: String): String {
        val body = gzip(text.toByteArray(Charsets.UTF_8))
        val c = URL(ENDPOINT).openConnection() as HttpURLConnection
        try {
            c.requestMethod = "POST"
            c.connectTimeout = 15_000
            c.readTimeout = 30_000
            c.doOutput = true
            c.setFixedLengthStreamingMode(body.size)
            c.setRequestProperty("Content-Type", "application/octet-stream")
            c.setRequestProperty("X-YM-Key", APP_KEY)
            c.setRequestProperty("X-YM-Version", version.take(32))
            c.setRequestProperty("X-YM-Ticket", "1")
            if (note.isNotEmpty()) c.setRequestProperty("X-YM-Note", URLEncoder.encode(note.take(ReportUi.MAX_NOTE), "UTF-8"))
            c.outputStream.use { it.write(body) }
            val code = c.responseCode
            val reply = (if (code in 200..299) c.inputStream else c.errorStream)?.use { it.readBytes().toString(Charsets.UTF_8).trim() }.orEmpty()
            check(code == 200) { "HTTP $code" }
            return reply
        } finally {
            c.disconnect()
        }
    }

    private fun gzip(data: ByteArray): ByteArray =
        ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(data) } }.toByteArray()
}
