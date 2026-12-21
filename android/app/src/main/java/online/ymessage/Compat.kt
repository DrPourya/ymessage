package online.ymessage

import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import java.util.Locale

/** Calls that changed in Android 7 and 8, with what Android 6 and 7 have instead. */

/** Before Android 8 there are no channels: [channel] then only decides whether the notification pops up. */
@Suppress("DEPRECATION")
fun notificationBuilder(ctx: Context, channel: String): Notification.Builder =
    if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, channel)
    else Notification.Builder(ctx).setPriority(when (channel) {
        YMApp.CH_LINK -> Notification.PRIORITY_LOW
        YMApp.CH_MISSED -> Notification.PRIORITY_DEFAULT
        else -> Notification.PRIORITY_HIGH
    })

fun Context.startForegroundServiceCompat(intent: Intent) {
    if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
}

@Suppress("DEPRECATION")
fun Service.removeForeground() {
    if (Build.VERSION.SDK_INT >= 24) stopForeground(Service.STOP_FOREGROUND_REMOVE) else stopForeground(true)
}

@Suppress("DEPRECATION")
val Configuration.firstLocale: Locale get() = if (Build.VERSION.SDK_INT >= 24) locales[0] else locale

/** Android 6 has one TelephonyManager, for the default SIM. */
fun TelephonyManager.forSub(sub: Int): TelephonyManager =
    if (Build.VERSION.SDK_INT >= 24) createForSubscriptionId(sub) else this

/** The user's default SIM per use; INVALID_SUBSCRIPTION_ID on Android 6, which does not tell. */
object DefaultSub {
    fun voice() = if (Build.VERSION.SDK_INT >= 24) SubscriptionManager.getDefaultVoiceSubscriptionId() else SubscriptionManager.INVALID_SUBSCRIPTION_ID
    fun sms() = if (Build.VERSION.SDK_INT >= 24) SubscriptionManager.getDefaultSmsSubscriptionId() else SubscriptionManager.INVALID_SUBSCRIPTION_ID
    fun data() = if (Build.VERSION.SDK_INT >= 24) SubscriptionManager.getDefaultDataSubscriptionId() else SubscriptionManager.INVALID_SUBSCRIPTION_ID
}
