package online.ymessage.update

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import online.ymessage.R
import online.ymessage.core.isNewerVersion
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Is a newer APK on ymessage.online? Only a version number is read from the server: the download address is fixed
 * here, so the server cannot send anyone elsewhere.
 */
object AppUpdate {
    private const val MANIFEST = "https://ymessage.online/dl/version.json"
    private const val DOWNLOAD = "https://ymessage.online/dl/ymessage-android.apk"
    private const val CHANNEL = "updates"
    private const val NOTIFICATION = 7401
    private const val INTERVAL_MS = 6 * 3600_000L
    private const val MAX_BYTES = 4096

    fun installed(c: Context): String = c.packageManager.getPackageInfo(c.packageName, 0).versionName.orEmpty()

    fun latest(c: Context): String = prefs(c).getString("latest", "").orEmpty()

    fun available(c: Context) = isNewerVersion(latest(c), installed(c))

    fun downloadIntent() = Intent(Intent.ACTION_VIEW, Uri.parse(DOWNLOAD)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    /** Asks the server now; false when it could not be reached or understood. Blocking. */
    fun refresh(c: Context): Boolean = runCatching {
        val http = URL(MANIFEST).openConnection() as HttpURLConnection
        http.connectTimeout = 10_000
        http.readTimeout = 10_000
        http.useCaches = false
        val body = try {
            check(http.responseCode == 200)
            val buffer = ByteArray(MAX_BYTES)
            var size = 0
            http.inputStream.use { input ->
                while (size < MAX_BYTES) size += input.read(buffer, size, MAX_BYTES - size).takeIf { it >= 0 } ?: break
            }
            String(buffer, 0, size)
        } finally { http.disconnect() }
        prefs(c).edit().putString("latest", JSONObject(body).getString("android"))
            .putLong("checkedAt", System.currentTimeMillis()).apply()
    }.isSuccess

    fun isCheckDue(c: Context) = System.currentTimeMillis() - prefs(c).getLong("checkedAt", 0) >= INTERVAL_MS

    /** The automatic check: notifies once for each new version. Blocking. */
    fun checkAndNotify(c: Context) {
        if (isCheckDue(c)) refresh(c)
        if (!available(c) || prefs(c).getString("announced", "") == latest(c)) return
        notify(c, latest(c))
        prefs(c).edit().putString("announced", latest(c)).apply()
    }

    private fun notify(c: Context, version: String) {
        val manager = c.getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, c.getString(R.string.update_title), NotificationManager.IMPORTANCE_DEFAULT))
            Notification.Builder(c, CHANNEL)
        } else @Suppress("DEPRECATION") Notification.Builder(c)
        val open = PendingIntent.getActivity(c, NOTIFICATION, downloadIntent(), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        manager.notify(NOTIFICATION, builder.setSmallIcon(R.drawable.ic_ymessage)
            .setContentTitle(c.getString(R.string.update_title))
            .setContentText(c.getString(R.string.update_new_version, version))
            .setContentIntent(open).setAutoCancel(true).build())
    }

    private fun prefs(c: Context) = c.getSharedPreferences("app_update", Context.MODE_PRIVATE)
}
