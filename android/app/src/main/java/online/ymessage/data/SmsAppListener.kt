package online.ymessage.data

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.provider.Telephony
import android.service.notification.NotificationListenerService
import android.util.Log

/**
 * Sees the default SMS app's notifications (Google Messages and the like) so that a text read on the iPhone is read
 * there too. Those apps keep their own read state and never pick up the system flag ymessage writes, so the only way in
 * is the app's own "Mark as read" button on its notification, pressed here for the user. Other apps are ignored.
 */
class SmsAppListener : NotificationListenerService() {
    override fun onListenerConnected() { live = this }

    override fun onListenerDisconnected() { if (live === this) live = null }

    companion object {
        @Volatile private var live: SmsAppListener? = null

        fun component(ctx: Context) = ComponentName(ctx, SmsAppListener::class.java)

        /**
         * Presses "Mark as read" on each of the SMS app's notifications whose texts are all among [read] (the texts of
         * a conversation the user has just read elsewhere). Returns how many it pressed, or -1 when not listening.
         */
        fun markRead(ctx: Context, read: List<String>): Int {
            val listener = live ?: return -1
            if (Build.VERSION.SDK_INT < 28 || read.isEmpty()) return 0
            val pkg = Telephony.Sms.getDefaultSmsPackage(ctx) ?: return 0
            val known = read.map(::plain).toSet()
            val shown = runCatching { listener.activeNotifications }.getOrNull() ?: return 0
            var pressed = 0
            for (sbn in shown) {
                if (sbn.packageName != pkg) continue
                val texts = textsOf(sbn.notification)
                if (texts.isEmpty() || !texts.all { it in known }) continue
                val action = sbn.notification.actions?.firstOrNull { it.semanticAction == Notification.Action.SEMANTIC_ACTION_MARK_AS_READ } ?: continue
                runCatching { action.actionIntent.send() }
                    .onSuccess { pressed++ }
                    .onFailure { Log.w("ymessage", "sms app mark-read refused: ${it.message}") }
            }
            return pressed
        }

        /** The texts a message notification shows: its conversation lines, or its one line of text. */
        private fun textsOf(n: Notification): List<String> {
            val lines = n.extras.getParcelableArray(Notification.EXTRA_MESSAGES)
                ?.let { Notification.MessagingStyle.Message.getMessagesFromBundleArray(it) }
                ?.mapNotNull { it.text?.toString() }
            return (lines?.takeIf { it.isNotEmpty() } ?: listOfNotNull(n.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()))
                .map(::plain)
        }

        private fun plain(s: String) = s.trim().replace(Regex("\\s+"), " ")
    }
}
