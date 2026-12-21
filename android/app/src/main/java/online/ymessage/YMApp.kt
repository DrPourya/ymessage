package online.ymessage

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import online.ymessage.data.CallLogRepo
import online.ymessage.data.ContactsRepo
import online.ymessage.data.SimRepo
import online.ymessage.data.SmsRepo
import online.ymessage.link.Hub
import online.ymessage.link.Keys
import online.ymessage.telecom.CallRegistry

class YMApp : Application() {
    lateinit var keys: Keys; private set
    lateinit var sms: SmsRepo; private set
    lateinit var contacts: ContactsRepo; private set
    lateinit var sims: SimRepo; private set
    lateinit var callLog: CallLogRepo; private set
    lateinit var lists: online.ymessage.data.Lists; private set
    lateinit var hub: Hub; private set

    /** Set by the dialer while it is on screen: a received text, so a favourite can show a bubble. */
    @Volatile var onTextReceived: ((online.ymessage.core.Sms) -> Unit)? = null
    /** Texts a client scheduled, sent from here at their time (also without a client). */
    lateinit var scheduled: online.ymessage.data.ScheduledSms; private set
    val prefs by lazy { getSharedPreferences("app", Context.MODE_PRIVATE) }

    override fun onCreate() {
        super.onCreate()
        keys = Keys(this)
        sms = SmsRepo(this)
        contacts = ContactsRepo(this)
        sims = SimRepo(this)
        callLog = CallLogRepo(this, sims)
        lists = online.ymessage.data.Lists(this)
        CallRegistry.app = this
        hub = Hub(this)
        scheduled = online.ymessage.data.ScheduledSms(this)
        // A boot, an update or any start: the alarm for the next scheduled text (alarms do not survive a reboot).
        runCatching { scheduled.arm() }
        if (android.os.Build.VERSION.SDK_INT >= 26) createChannels()
        ensureLinkService()
    }

    @android.annotation.TargetApi(26)
    private fun createChannels() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH_LINK, getString(R.string.channel_link), NotificationManager.IMPORTANCE_LOW))
        nm.createNotificationChannel(NotificationChannel(CH_CALLS, getString(R.string.channel_calls), NotificationManager.IMPORTANCE_HIGH))
        nm.createNotificationChannel(NotificationChannel(CH_SETUP, getString(R.string.channel_setup), NotificationManager.IMPORTANCE_HIGH))
        nm.createNotificationChannel(NotificationChannel(CH_FIND, getString(R.string.channel_find), NotificationManager.IMPORTANCE_HIGH))
        nm.createNotificationChannel(NotificationChannel(CH_MISSED, getString(R.string.channel_missed), NotificationManager.IMPORTANCE_DEFAULT))
    }

    /**
     * Whatever started this process (a call, a notification action, a debug hook, a late boot or update broadcast),
     * the link service should be running once the app is set up: Samsung sometimes holds back MY_PACKAGE_REPLACED
     * after an update, and until then nothing would start it, so the iPhone could not link and calls were not bridged.
     * An app exempt from battery optimisation (part of setup) may start it from the background; refusals are logged.
     */
    private fun ensureLinkService() {
        if (online.ymessage.link.LinkService.running != null) return
        val bt = if (android.os.Build.VERSION.SDK_INT >= 31) android.Manifest.permission.BLUETOOTH_ADVERTISE else android.Manifest.permission.BLUETOOTH
        if (checkSelfPermission(bt) != android.content.pm.PackageManager.PERMISSION_GRANTED) return   // not set up yet
        try { online.ymessage.link.LinkService.start(this) }
        catch (t: Throwable) { android.util.Log.w("ymessage", "link service not started at process start: ${t.javaClass.simpleName}") }
    }

    /** Same path as the notification's RemoteInput: pair with adbd, grant ourselves what we need, start the helper. */
    fun adbPairAndBootstrap(code: String): String {
        online.ymessage.adb.Adb.get(this).pairWithCode(code)
        prefs.edit().putBoolean("adb_paired", true).apply()
        val grants = online.ymessage.adb.Adb.bootstrap(this)
        val helper = hub.helper.ensureRunning() ?: "helper running"
        hub.refresh()
        return "paired; grants: ${grants.trim().ifEmpty { "ok" }}; $helper"
    }

    fun adbShell(cmd: String): String = online.ymessage.adb.Adb.get(this).shell(cmd)

    companion object {
        const val CH_LINK = "link"
        const val CH_CALLS = "calls"
        const val CH_SETUP = "setup"
        const val CH_FIND = "find"
        /** Missed calls on the phone itself (Telecom leaves them to the default phone app: MissedCalls). */
        const val CH_MISSED = "missed"
    }
}
