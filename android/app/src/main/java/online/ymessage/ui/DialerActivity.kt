package online.ymessage.ui

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.Toast
import online.ymessage.R
import online.ymessage.YMApp
import online.ymessage.core.CallEntry
import online.ymessage.core.Contact
import online.ymessage.data.Ussd
import online.ymessage.data.UssdCode
import online.ymessage.data.UssdRoute
import online.ymessage.telecom.CallRegistry
import online.ymessage.telecom.CallScreen
import org.json.JSONObject

/**
 * The Android phone's own Phone app (ACTION_DIAL, tel: links, the call log view, the missed-call notification), laid out
 * as iOS's: Calls (favourites and recents), Contacts and Keypad under a floating glass tab bar. Carrier codes show their
 * answer here, dialer secret codes go to their app, a long press of 1 calls voicemail.
 */
class DialerActivity : Activity() {
    internal lateinit var app: YMApp
    internal var book = DialerBook(cached)
        private set

    /** What the pages show now: coming back from Home reads the same data again, and rebuilding every row made scrolling stutter. */
    private var shownCalls: List<CallEntry>? = null
    private var shownContacts: List<Contact>? = null
    private lateinit var pages: FrameLayout
    private lateinit var calls: DialerCalls
    private lateinit var contacts: DialerContacts
    private lateinit var keypad: DialerKeypad
    private var card: ContactCard? = null
    private lateinit var tabBar: FloatingTabs
    private var insetTop = 0
    private var insetBottom = 0
    private val main = Handler(Looper.getMainLooper())
    private var quietly = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!ScreenMotion.revealing(this)) ScreenMotion.screen(this)
        app = application as YMApp
        calls = DialerCalls(this)
        contacts = DialerContacts(this)
        // The page's colour as a view of its own, under the pages: what the keypad's glass keys bend.
        val ground = View(this).apply { setBackgroundColor(getColor(R.color.ios_bg)) }
        keypad = DialerKeypad(this, ground)
        pages = FrameLayout(this).apply {
            setBackgroundColor(getColor(R.color.ios_bg))
            for (p in listOf(ground, calls, contacts, keypad)) addView(p, FrameLayout.LayoutParams(-1, -1))
        }
        val bar = bottomBar().view
        val root = FrameLayout(this).apply {
            addView(pages, FrameLayout.LayoutParams(-1, -1))
            addView(bar, FrameLayout.LayoutParams(-1, dp(FloatingTabs.HEIGHT_DP), Gravity.BOTTOM).apply {
                marginStart = dp(FloatingTabs.SIDE_DP); marginEnd = dp(FloatingTabs.SIDE_DP); bottomMargin = dp(FloatingTabs.GAP_DP)
            })
            clipChildren = false   // the tab bar's shadow falls below it
        }
        root.setOnApplyWindowInsetsListener { _, insets ->
            @Suppress("DEPRECATION") val top = insets.systemWindowInsetTop
            @Suppress("DEPRECATION") val bot = insets.systemWindowInsetBottom
            (bar.layoutParams as FrameLayout.LayoutParams).bottomMargin = bot + dp(FloatingTabs.GAP_DP)
            bar.requestLayout()
            insetTop = top; insetBottom = bot + dp(FloatingTabs.HEIGHT_DP + 16)
            applyInsets()
            insets
        }
        setContentView(root)
        ScreenMotion.grow(this, root)
        if (android.os.Build.VERSION.SDK_INT >= 27 && resources.getBoolean(R.bool.light_bars)) @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = window.decorView.systemUiVisibility or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
        select(getPreferences(MODE_PRIVATE).getInt(TAB_KEY, TAB_KEYPAD), slide = false)
        fill(intent)
    }

    @SuppressLint("MissingPermission")   // MODIFY_PHONE_STATE or the default phone app: ymessage is the latter
    override fun onResume() {
        super.onResume()
        app.onTextReceived = { sms -> main.post { calls.textArrived(sms) } }
        loadCalls()
        loadContacts()
        // Seen here: Android marks the missed calls read and takes their notification back (MissedCalls).
        runCatching { getSystemService(TelecomManager::class.java).cancelMissedCallsNotification() }
    }

    override fun onPause() {
        app.onTextReceived = null
        super.onPause()
    }

    override fun finish() {
        super.finish()
        if (quietly) ScreenMotion.quiet(this) else ScreenMotion.closed(this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        fill(intent)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (card != null) closeContact() else @Suppress("DEPRECATION") super.onBackPressed()
    }

    /** A tel: link opens the keypad with its number. */
    private fun fill(i: Intent?) {
        val n = i?.data?.takeIf { it.scheme == "tel" }?.schemeSpecificPart ?: return
        toKeypad(n)
    }

    private fun applyInsets() {
        calls.inset(insetTop, insetBottom)
        contacts.inset(insetTop, insetBottom)
        keypad.inset(insetTop, insetBottom)
        card?.inset(insetTop, insetBottom)
    }

    // ------------------------------------------------------------------ the pages' requests

    internal fun toKeypad(number: String) {
        closeContact()
        keypad.setNumber(number)
        select(TAB_KEYPAD)
    }

    internal fun openContact(c: Contact) {
        closeContact()
        hideKeyboard()
        card = ContactCard(this, c).also {
            pages.addView(it, FrameLayout.LayoutParams(-1, -1))
            it.inset(insetTop, insetBottom)
            it.translationX = pages.width * if (pages.layoutDirection == View.LAYOUT_DIRECTION_RTL) -1f else 1f
            it.animate().translationX(0f).setDuration(260).setInterpolator(android.view.animation.DecelerateInterpolator(1.6f)).start()
        }
    }

    private fun hideKeyboard() {
        val focused = currentFocus ?: return
        focused.clearFocus()
        getSystemService(android.view.inputmethod.InputMethodManager::class.java).hideSoftInputFromWindow(focused.windowToken, 0)
    }

    internal fun closeContact() {
        card?.let { pages.removeView(it) }
        card = null
    }

    internal fun setFavourite(c: Contact, on: Boolean) = Thread {
        runCatching { app.contacts.setStarred(c.id, on) }
        main.post { if (!isFinishing) loadContacts() }
    }.start()

    internal fun confirmDelete(c: Contact) {
        AlertDialog.Builder(this).setTitle(c.name).setMessage(R.string.contact_delete_confirm)
            .setNegativeButton(android.R.string.cancel, null)
            .setPositiveButton(R.string.contact_delete) { _, _ -> delete(c) }
            .show()
    }

    private fun delete(c: Contact) {
        closeContact()
        Thread {
            runCatching { app.contacts.delete(c.id) }
            main.post { if (!isFinishing) loadContacts() }
        }.start()
    }

    internal fun lastDialed() = calls.lastDialed()

    private val simNames by lazy {
        runCatching { app.sims.sims() }.getOrDefault(emptyList()).takeIf { it.size > 1 }
            ?.associate { it.optInt("sub") to getString(R.string.dial_sim, it.optInt("slot") + 1) } ?: emptyMap()
    }

    internal fun simName(sub: Int?): String? = sub?.let { simNames[it] }

    /** Places the number on the SIM given (or the phone's default); true when it went out, so the keypad can clear. */
    internal fun place(n: String, sub: Int?): Boolean {
        val number = n.trim()
        if (number.isEmpty()) return false
        // *#*#…#*#*: the code goes to the app that registered it, as the phone's own dialer would send it.
        // Android 6 and 7 have neither this nor the USSD request below: codes are dialed there.
        val sendsCodes = android.os.Build.VERSION.SDK_INT >= 26
        if (sendsCodes) CallScreen.secretCode(number)?.let { code ->
            runCatching { getSystemService(TelephonyManager::class.java).sendDialerSpecialCode(code) }
                .onFailure { Toast.makeText(this, getString(R.string.dial_failed, it.javaClass.simpleName), Toast.LENGTH_LONG).show() }
            return true
        }
        // A carrier code (*123#): sent as a USSD request so its answer shows here, whatever this phone's telephony does
        // with codes dialed as calls.
        if (sendsCodes && UssdCode.valid(number)) { ussd(number, sub); return true }
        val err = CallRegistry.dial(this, number, sub) ?: return true
        Toast.makeText(this, getString(R.string.dial_failed, err), Toast.LENGTH_LONG).show()
        return false
    }

    private fun ussd(code: String, sub: Int?) {
        val dialog = AlertDialog.Builder(this).setTitle(code).setMessage(R.string.ussd_waiting)
            .setPositiveButton(android.R.string.ok, null).show()
        Thread {
            val r: JSONObject = Ussd(this).send(code, sub)
            main.post {
                if (isFinishing) return@post
                // Refused by the carrier: nothing ran, so the code is dialed as the phone's own dialer does and the phone
                // service shows the carrier's answer itself.
                if (r.optString("err") == UssdRoute.REFUSED) { dialog.dismiss(); dialCode(code, sub); return@post }
                dialog.setMessage(if (r.optBoolean("ok")) r.optString("text") else getString(R.string.ussd_failed) + "\n" + r.optString("err"))
            }
        }.start()
    }

    @SuppressLint("MissingPermission")
    private fun dialCode(code: String, sub: Int?) {
        val extras = Bundle()
        app.sims.accountFor(sub)?.let { extras.putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, it) }
        runCatching { getSystemService(TelecomManager::class.java).placeCall(Uri.fromParts("tel", code, null), extras) }
            .onFailure { Toast.makeText(this, getString(R.string.dial_failed, it.message ?: it.javaClass.simpleName), Toast.LENGTH_LONG).show() }
    }

    @SuppressLint("MissingPermission")
    internal fun voicemail() {
        val extras = Bundle()
        app.sims.accountFor(null)?.let { extras.putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, it) }
        runCatching { getSystemService(TelecomManager::class.java).placeCall(Uri.fromParts("voicemail", "", null), extras) }
            .onFailure { Toast.makeText(this, getString(R.string.dial_failed, it.message ?: it.javaClass.simpleName), Toast.LENGTH_LONG).show() }
    }

    // ------------------------------------------------------------------ data

    private fun loadCalls() = Thread {
        val list = runCatching { app.callLog.since(0, RECENTS).reversed() }.getOrDefault(emptyList())
        main.post { if (!isFinishing && list != shownCalls) { shownCalls = list; calls.setCalls(list) } }
    }.start()

    /** Read off the main thread, photos included; kept for the next opening so the pages come up filled. */
    private fun loadContacts() = Thread {
        val all = runCatching { app.contacts.all(withPhotos = true) }.getOrDefault(emptyList())
        main.post {
            if (isFinishing || all == shownContacts) return@post
            shownContacts = all
            cached = all
            book = DialerBook(all)
            calls.bookChanged(); contacts.bookChanged(); keypad.bookChanged()
        }
    }.start()

    // ------------------------------------------------------------------ tab bar

    /** Calls, Contacts and Keypad, and apart from them the round button back to the app's Home. */
    private fun bottomBar() = FloatingTabs(this, pages,
        listOf(R.drawable.ic_ui_clock_fill to R.string.tab_calls, R.drawable.ic_ui_person to R.string.tab_contacts,
            R.drawable.ic_ui_dialpad to R.string.tab_keypad),
        round = R.drawable.ic_ui_home to R.string.app_name,
        onRound = ::goHome,
        onTab = { closeContact(); show(it) },
    ).also { tabBar = it }

    /** Home: over it, the dialer shrinks back into the round button; opened straight from the icon, Home simply opens. */
    private fun goHome() {
        val home = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (isTaskRoot) { startActivity(Screen.switching(home), ScreenMotion.still(this)); return }
        if (quietly) return
        quietly = true
        ScreenMotion.shrink(window.decorView.findViewById(android.R.id.content), tabBar.round) {
            startActivity(home, ScreenMotion.still(this))
            ScreenMotion.quiet(this)
        }
    }

    private fun select(tab: Int, slide: Boolean = true) {
        tabBar.select(tab, slide)
        show(tab, slide)
    }

    /** With [slide] false (the dialer just opened) the page is simply there: the screen's own motion is enough. */
    private fun show(tab: Int, slide: Boolean = true) {
        val shown = tab.coerceIn(0, 2)
        val pages = listOf(calls, contacts, keypad)
        val next = pages[shown]
        if (!slide) pages.forEach { ScreenMotion.settle(it); it.visibility = if (it === next) View.VISIBLE else View.GONE }
        val leaving = pages.firstOrNull { it !== next && it.visibility == View.VISIBLE }
        pages.forEach { it.animate().cancel() }
        pages.filter { it !== next && it !== leaving }.forEach { ScreenMotion.settle(it); it.visibility = View.GONE }
        if (leaving == null) {
            if (next.visibility != View.VISIBLE || next.alpha < 1f) { next.visibility = View.VISIBLE; ScreenMotion.page(next) }
        } else {
            // As Phone does: the page sinks away first, then the next one rises.
            next.visibility = View.GONE
            ScreenMotion.leave(leaving) {
                leaving.visibility = View.GONE
                ScreenMotion.settle(leaving)
                next.visibility = View.VISIBLE
                ScreenMotion.page(next)
            }
        }
        tabBar.paint(shown)
        getPreferences(MODE_PRIVATE).edit().putInt(TAB_KEY, shown).apply()
    }

    private companion object {
        const val TAB_KEY = "tab"
        const val TAB_KEYPAD = 2
        const val RECENTS = 60
        @Volatile var cached: List<Contact> = emptyList()
    }
}
