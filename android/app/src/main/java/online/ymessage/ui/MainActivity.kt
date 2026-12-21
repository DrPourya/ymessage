package online.ymessage.ui

import android.Manifest
import android.app.Activity
import android.app.role.RoleManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.ColorStateList
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import online.ymessage.audio.HelperBridge
import online.ymessage.R
import online.ymessage.adb.Adb
import online.ymessage.data.SmsRepo
import online.ymessage.link.LinkService

/**
 * The app's first screen. Until setup is done (or put off with Later) it is a short run of pages in the manner of
 * Apple's welcome pages: first how ymessage will be used, then access, the phone role, call audio and pairing, each a
 * few ringed rows and Continue. After that it is Home:
 * whether calls work, what is wrong if they do not (with the fix), the paired devices and the call audio, and the way
 * to Pairing, Settings and Help.
 */
class MainActivity : Screen() {
    private var dialerRequestMessage: Int? = null

    /** What the first setup page asks for, grouped as the owner reads it; each group's permissions this Android knows. */
    private class Need(val icon: Int, val title: Int, val body: Int, val perms: List<String>)

    private val basicNeeds = listOfNotNull(
        Need(R.drawable.ic_ui_call, R.string.setup_need_calls, R.string.setup_need_calls_body,
            listOf(Manifest.permission.READ_PHONE_STATE, Manifest.permission.CALL_PHONE, Manifest.permission.READ_CALL_LOG) +
                (if (Build.VERSION.SDK_INT >= 26) listOf(Manifest.permission.READ_PHONE_NUMBERS, Manifest.permission.ANSWER_PHONE_CALLS) else emptyList())),
        Need(R.drawable.ic_ui_person, R.string.setup_need_contacts, R.string.setup_need_contacts_body,
            listOf(Manifest.permission.READ_CONTACTS, Manifest.permission.WRITE_CONTACTS)),
        if (Build.VERSION.SDK_INT >= 31) Need(R.drawable.ic_ui_devices, R.string.setup_need_nearby, R.string.setup_need_nearby_body,
            listOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE)) else null,
        if (Build.VERSION.SDK_INT >= 33) Need(R.drawable.ic_ui_info, R.string.setup_need_notifications, R.string.setup_need_notifications_body,
            listOf(Manifest.permission.POST_NOTIFICATIONS)) else null,
    )
    private val textsNeed = Need(R.drawable.ic_ui_chat, R.string.ui_step_sms_title, R.string.setup_need_texts_body, SmsRepo.PERMS.toList())
    private val perms = basicNeeds.flatMap { it.perms }.toTypedArray()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (missingPerms().isEmpty()) LinkService.start(this)
        if (savedInstanceState == null && fromLauncher() && (later || pages().all { it.done })) openPhone()
    }

    /** Opened from the app icon, the app is the phone: the dialer comes up, Home is a tap away from it. */
    private fun fromLauncher() = intent?.action == Intent.ACTION_MAIN && intent.hasCategory(Intent.CATEGORY_LAUNCHER)

    private fun openPhone() {
        startActivity(Intent(this, DialerActivity::class.java))
        finish()
        overridePendingTransition(0, 0)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode == REQ_SMS) app.hub.setSmsWanted(true)
        LinkService.start(this)
        render()
    }

    private fun missingPerms() = perms.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }.toTypedArray()

    // ------------------------------------------------------------------ setup

    /** One line of a setup page, as on Apple's welcome pages: a glyph in a ring, a title, a line or two under it. */
    private class Row(val icon: Int, val title: String, val body: String, val done: Boolean = false)

    /** A setup page: what it is about, its rows, whether it is done, what Continue does, and an optional way around it. */
    private class Page(val title: String, val body: String?, val rows: List<Row>, val done: Boolean, val note: String? = null,
                       val action: String? = null, val aside: Pair<String, () -> Unit>? = null, val run: () -> Unit)

    /** One system task on a page (a role, a setting): its row, and how to ask for it. */
    private class Task(val row: Row, val run: () -> Unit)

    private var later: Boolean
        get() = app.prefs.getBoolean(PREF_SETUP_LATER, false)
        set(v) { app.prefs.edit().putBoolean(PREF_SETUP_LATER, v).apply() }

    private val modeChosen get() = app.prefs.getBoolean(PREF_MODE_CHOSEN, false)

    /** The mode picked on the first page, kept until Continue. */
    private var textsPicked: Boolean? = null

    /** The page last shown, so only a new page slides in. */
    private var shownPage = -1

    private fun pages(): List<Page> = listOf(accessPage(), phonePage(), audioPage(), pairPage())

    private fun granted(n: Need) = n.perms.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    private fun accessPage(): Page {
        val needs = basicNeeds + listOfNotNull(textsNeed.takeIf { app.sms.wanted })
        val textsMissing = app.sms.wanted && !app.sms.granted()
        return Page(getString(R.string.setup_access_title), getString(R.string.setup_access_body),
            needs.map { Row(it.icon, getString(it.title), getString(it.body), granted(it)) }, needs.all(::granted),
            aside = if (textsMissing) getString(R.string.ui_sms_calls_only) to { app.hub.setSmsWanted(false); render() } else null) {
            val missing = needs.filterNot(::granted).flatMap { it.perms }.toTypedArray()
            requestPermissions(missing, if (textsMissing) REQ_SMS else REQ_PERMS)
        }
    }

    private fun phonePage(): Page {
        val pm = getSystemService(PowerManager::class.java)
        val tasks = listOfNotNull(
            Task(Row(R.drawable.ic_ui_call, getString(R.string.ui_step_dialer_title), getString(R.string.ui_step_dialer_body),
                app.sims.isDialer())) { requestDialerRole() },
            Task(Row(R.drawable.ic_ui_battery_full, getString(R.string.ui_step_battery_title), getString(R.string.ui_step_battery_body),
                pm.isIgnoringBatteryOptimizations(packageName))) {
                startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            },
            if (Build.VERSION.SDK_INT >= 34) Task(Row(R.drawable.ic_ui_lock, getString(R.string.step_full_screen),
                getString(R.string.setup_full_screen_body),
                getSystemService(android.app.NotificationManager::class.java).canUseFullScreenIntent())) {
                runCatching { startActivity(Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:$packageName"))) }
            } else null,
        )
        val note = dialerRequestMessage?.takeIf { !app.sims.isDialer() }?.let(::getString)
        return Page(getString(R.string.setup_phone_title), null, tasks.map { it.row }, tasks.all { it.row.done }, note) {
            tasks.first { !it.row.done }.run()
        }
    }

    private fun audioPage(): Page {
        val title = getString(R.string.ui_step_audio_title)
        if (HelperBridge.needsRoot(Build.VERSION.SDK_INT)) return Page(title, null,
            listOf(Row(R.drawable.ic_ui_graphic_eq, getString(R.string.action_check_root), getString(R.string.audio_needs_root))),
            app.hub.helper.rootAsked, action = getString(R.string.action_check_root)) { checkRoot() }
        return Page(title, getString(R.string.setup_audio_body), listOf(
            Row(R.drawable.ic_ui_settings, getString(R.string.setup_audio_dev),
                getString(R.string.setup_audio_dev_body) + " " + getString(R.string.ui_step_audio_extra)),
            Row(R.drawable.ic_ui_wifi, getString(R.string.setup_audio_wireless), getString(R.string.setup_audio_wireless_body)),
            Row(R.drawable.ic_ui_dialpad, getString(R.string.setup_audio_code), getString(R.string.setup_audio_code_body)),
        ), wirelessDebuggingDone(), aside = getString(R.string.ui_use_tcp) to { enableTcpAdb() }) { startWirelessDebuggingPairing() }
    }

    private fun pairPage() = Page(getString(R.string.ui_step_pair_title), null, listOf(
        Row(R.drawable.ic_ui_smartphone, getString(R.string.setup_pair_open), getString(R.string.setup_pair_open_body)),
        Row(R.drawable.ic_ui_qr_code_2, getString(R.string.setup_pair_scan), getString(R.string.ui_step_pair_body)),
        Row(R.drawable.ic_ui_battery_full, getString(R.string.setup_pair_charge), getString(R.string.ui_keep_charging)),
    ), app.keys.isPaired) { startActivity(Intent(this, PairActivity::class.java)) }

    override fun build() {
        val pages = pages()
        val next = pages.indexOfFirst { !it.done }
        when {
            later || next < 0 -> { shownPage = -1; home(pages.count { !it.done }) }
            !modeChosen -> modePage(pages.size + 1)
            else -> setupPage(pages[next], next + 2, pages.size + 1)
        }
    }

    /** The top of every setup page: the small light with the dialer and Settings, then the page's title, large. */
    private fun setupTop(title: String, at: Int) {
        topBar(title, false,
            R.drawable.ic_ui_dialpad to { startActivity(Intent(this, DialerActivity::class.java)) },
            R.drawable.ic_ui_settings to { startActivity(Intent(this, SettingsActivity::class.java)) })
        if (at != shownPage) { ScreenMotion.page(content); shownPage = at }
    }

    /** The first page: how ymessage will be used. Online sync is coming and cannot be picked yet. */
    private fun modePage(total: Int) {
        val texts = textsPicked ?: app.sms.wanted
        setupTop(getString(R.string.setup_mode_title), 1)
        content.addView(text(getString(R.string.setup_mode_body), 15f, R.color.muted),
            LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(24) })
        option(R.drawable.ic_ui_chat, getString(R.string.setup_mode_full), getString(R.string.setup_mode_full_body), texts) {
            textsPicked = true; render()
        }
        option(R.drawable.ic_ui_call, getString(R.string.ui_sms_calls_only), getString(R.string.setup_mode_calls_body), !texts) {
            textsPicked = false; render()
        }
        option(R.drawable.ic_ui_lan, getString(R.string.setup_mode_online), getString(R.string.setup_mode_online_body), false, null)
        dots(1, total)
        primary(getString(R.string.ui_continue)) {
            app.prefs.edit().putBoolean(PREF_MODE_CHOSEN, true).apply()
            app.hub.setSmsWanted(texts)
            render()
        }
        secondary(getString(R.string.ui_later)) { later = true; render() }
    }

    private fun setupPage(p: Page, at: Int, total: Int) {
        setupTop(p.title, at)
        p.body?.let { content.addView(text(it, 15f, R.color.muted), LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(24) }) }
        p.rows.forEach(::featureRow)
        p.note?.let { content.addView(text(it, 13f, R.color.warn)) }
        dots(at, total)
        primary(p.action ?: getString(R.string.ui_continue)) { p.run() }
        p.aside?.let { (label, run) -> secondary(label) { run() } }
        secondary(getString(R.string.ui_later)) { later = true; render() }
    }

    private fun featureRow(r: Row) {
        val line = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; setPadding(dp(4), 0, 0, 0) }
        line.addView(ring(if (r.done) R.drawable.ic_ui_check else r.icon, if (r.done) R.color.ok else R.color.accent),
            LinearLayout.LayoutParams(dp(RING_DP), dp(RING_DP)).apply { marginEnd = dp(18) })
        line.addView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(text(r.title, 17f, medium = true))
            addView(text(r.body, 15f, R.color.muted), LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(2) })
        }, LinearLayout.LayoutParams(0, -2, 1f))
        content.addView(line, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(24) })
    }

    /** Apple's welcome-page glyph: the icon in its colour inside a thin ring of the same colour. */
    private fun ring(icon: Int, colorId: Int) = ImageView(this).apply {
        setImageResource(icon)
        imageTintList = ColorStateList.valueOf(col(colorId))
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setStroke(dp(2), col(colorId)) }
        setPadding(dp(10), dp(10), dp(10), dp(10))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /** A choice on the first page: a card with the ring, the title and a line, and a round check at the end. */
    private fun option(icon: Int, title: String, body: String, picked: Boolean, onPick: (() -> Unit)?) {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(14))
            background = shape(R.color.ios_card, 22).apply { if (picked) setStroke(dp(2), col(R.color.accent)) }
            contentDescription = "$title. $body"
            isSelected = picked
            if (onPick != null) { pressable(Press.CARD); setOnClickListener { onPick() } } else alpha = DISABLED_ALPHA
        }
        card.addView(ring(icon, if (picked) R.color.accent else R.color.muted),
            LinearLayout.LayoutParams(dp(RING_DP), dp(RING_DP)).apply { marginEnd = dp(14) })
        card.addView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(text(title, 16f, medium = true))
            addView(text(body, 13f, R.color.muted))
            if (onPick == null) addView(text(getString(R.string.setup_soon), 11f, R.color.accent, medium = true).apply {
                background = shape(R.color.accent, 10, 36); setPadding(dp(8), dp(2), dp(8), dp(2))
            }, LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(6) })
        }, LinearLayout.LayoutParams(0, -2, 1f))
        card.addView(ImageView(this).apply {
            if (picked) { setImageResource(R.drawable.ic_ui_check); imageTintList = ColorStateList.valueOf(android.graphics.Color.WHITE) }
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                if (picked) setColor(col(R.color.accent)) else setStroke(dp(2), col(R.color.line))
            }
            setPadding(dp(3), dp(3), dp(3), dp(3))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(dp(24), dp(24)).apply { marginStart = dp(12) })
        content.addView(card, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(12) })
    }

    /** Page dots over Continue: the current one drawn long, as on iOS. */
    private fun dots(at: Int, total: Int) = bottom.addView(LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
        contentDescription = getString(R.string.ui_step_of, at, total)
        for (i in 1..total) addView(View(this@MainActivity).apply {
            background = shape(if (i == at) R.color.accent else R.color.muted, 3, if (i == at) 255 else 90)
        }, LinearLayout.LayoutParams(dp(if (i == at) 18 else 6), dp(6)).apply { if (i > 1) marginStart = dp(6) })
    }, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(4) })

    private fun home(left: Int) {
        // Home's light is the large one under the title, not the small one beside it.
        topBar(getString(R.string.app_name), false,
            R.drawable.ic_ui_settings to { startActivity(Intent(this, SettingsActivity::class.java)) }).visibility = View.GONE

        val bluetoothOff = LinkService.running?.peripheral?.enabled == false
        status()
        if (bluetoothOff) banner(R.drawable.ic_ui_bluetooth_disabled, getString(R.string.ui_bt_off_title),
            getString(R.string.ui_bt_off_body), getString(R.string.ui_open_settings)) {
            runCatching { startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS)) }
        }
        showProblems()
        if (left > 0) {
            val c = card()
            row(c, R.drawable.ic_ui_schedule, Tone.ACCENT, getString(R.string.ui_finish_setup),
                resources.getQuantityString(R.plurals.ui_steps_left, left, left), end = chevron()) { later = false; render() }
        }

        // Two numbers worth a glance: the paired devices and whether call audio works.
        val tiles = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val count = app.keys.centrals().size
        tiles.addView(tile(java.text.NumberFormat.getIntegerInstance().format(count), getString(R.string.ui_paired_devices), null) {
            startActivity(Intent(this, PairActivity::class.java))
        }, LinearLayout.LayoutParams(0, -2, 1f).apply { marginEnd = dp(6) })
        val audio = when {
            app.hub.helper.audioLevel() == "unavailable" -> getString(R.string.ui_audio_none) to Tone.WARN
            helperRunning() -> getString(R.string.ui_audio_working) to Tone.OK
            else -> getString(R.string.ui_audio_stopped) to Tone.WARN
        }
        tiles.addView(tile(audio.first, getString(R.string.ui_call_audio), audio.second) {
            startActivity(Intent(this, HelpActivity::class.java))
        }, LinearLayout.LayoutParams(0, -2, 1f).apply { marginStart = dp(6) })
        content.addView(tiles, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(12) })
        thisPhone()

        content.addView(muted(getString(R.string.ui_keep_charging)).apply {
            textAlignment = View.TEXT_ALIGNMENT_CENTER; setPadding(dp(16), dp(8), dp(16), 0)
        })

        if (!app.keys.isPaired) primary(getString(R.string.ui_pair_iphone)) { startActivity(Intent(this, PairActivity::class.java)) }
        sectionTabs(0)
    }

    /** The one thing to notice first: the light's colour, an icon in it, and the link's state in words. */
    private fun status() {
        val conn = app.hub.conn
        val linked = conn?.isUp == true
        val ready = linked && helperRunning()
        val paired = app.keys.isPaired
        val orb = View(this).apply {
            contentDescription = getString(R.string.app_name)
            if (!linked && paired) setOnClickListener {
                LinkService.running?.wakeNow(); aura.invalidate()
                android.widget.Toast.makeText(context, R.string.ui_retrying, android.widget.Toast.LENGTH_SHORT).show()
            }
        }
        content.addView(orb, LinearLayout.LayoutParams(dp(212), dp(212)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        aura.anchor = orb
        aura.face = true
        aura.scale = 1f
        aura.mood = if (linked) AuraView.Mood.CONNECTED else AuraView.Mood.APART

        val names = app.keys.centrals().filter { c -> app.hub.targets().any { it.peerKey.contentEquals(c.key) } }.joinToString { it.name }
        content.addView(text(getString(when {
            ready -> R.string.ui_ready
            linked -> R.string.ui_linked
            paired -> R.string.ui_waiting
            else -> R.string.state_unpaired
        }), 22f, medium = true).centered())
        content.addView(muted(when {
            linked -> getString(R.string.ui_linked_sub, names.ifEmpty { "–" }, conn!!.transport.label)
            paired -> getString(R.string.ui_waiting_sub)
            else -> getString(R.string.ui_unpaired_sub)
        }, 14f).centered(), LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(4); bottomMargin = dp(24) })
    }

    private fun TextView.centered() = apply { textAlignment = View.TEXT_ALIGNMENT_CENTER }

    private fun TextView.oneLine() = apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }

    /**
     * This phone at a glance, as the iPhone sees it: each SIM's network, type and signal, and the battery. The phone
     * sits in a bag; this is how its owner checks it is still fit to carry the calls.
     */
    private fun thisPhone() {
        val c = card()
        header(c, getString(R.string.ui_this_phone))
        val grid = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val cells = ArrayList<View>()
        for (sim in app.sims.sims()) {
            val service = sim.optString("service", "in") == "in"
            val label = getString(R.string.ui_sim_n, sim.optInt("slot") + 1)
            val sub = if (service) listOfNotNull(sim.optString("net").takeIf { it.isNotEmpty() }).joinToString() else getString(R.string.ui_no_service)
            cells += cell(label, sim.optString("carrier").ifEmpty { sim.optString("name") }, sub, if (service) Tone.OK else Tone.WARN,
                if (service) sim.optInt("signal") else null)
        }
        val bat = registerReceiver(null, android.content.IntentFilter(android.content.Intent.ACTION_BATTERY_CHANGED))
        val level = bat?.let { it.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, 0) * 100 / maxOf(1, it.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, 100)) } ?: 0
        val plugged = (bat?.getIntExtra(android.os.BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
        cells += cell(getString(R.string.ui_battery), java.text.NumberFormat.getPercentInstance().format(level / 100.0),
            getString(if (plugged) R.string.ui_charging else R.string.ui_not_charging), if (plugged || level > 30) Tone.OK else Tone.WARN, null)
        cells.chunked(2).forEach { pair ->
            grid.addView(LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                pair.forEachIndexed { i, v -> addView(v, LinearLayout.LayoutParams(0, -1, 1f).apply { if (i > 0) marginStart = dp(8) }) }
                if (pair.size == 1) addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 0, 1f).apply { marginStart = dp(8) })
            }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        }
        c.addView(grid, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(4) })
    }

    /** One SIM or the battery: a dot and a small label, the value large, a detail under it, and signal bars for a SIM. */
    private fun cell(label: String, valueText: String, detail: String, tone: Tone, signal: Int?) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; setPadding(dp(12), dp(12), dp(12), dp(12))
        background = shape(R.color.surface, 16)
        val head = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        head.addView(View(this@MainActivity).apply {
            background = android.graphics.drawable.GradientDrawable().apply {
                shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(col(if (tone == Tone.OK) R.color.ok else R.color.warn))
            }
        }, LinearLayout.LayoutParams(dp(8), dp(8)).apply { marginEnd = dp(8) })
        head.addView(muted(label).oneLine(), LinearLayout.LayoutParams(0, -2, 1f))
        if (signal != null) head.addView(bars(signal))
        // Same rows in every cell, so the cells come out the same size.
        addView(head, LinearLayout.LayoutParams(-1, dp(16)))
        addView(text(valueText, 16f, medium = true).oneLine(), LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(4) })
        addView(muted(detail.ifEmpty { " " }).oneLine())
    }

    /** Four signal bars, the first [level] (0–4) filled. */
    private fun bars(level: Int) = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.BOTTOM
        layoutDirection = View.LAYOUT_DIRECTION_LTR
        contentDescription = "$level/4"
        for (i in 1..4) addView(View(this@MainActivity).apply {
            background = shape(if (i <= level) R.color.ok else R.color.muted, 1, if (i <= level) 255 else 80)
        }, LinearLayout.LayoutParams(dp(3), dp(3 + i * 3)).apply { if (i > 1) marginStart = dp(2) })
    }

    /** A card with a large value over a small label: the value is what matters. */
    private fun tile(valueText: String, label: String, tone: Tone?, onClick: () -> Unit) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; setPadding(dp(16), dp(12), dp(16), dp(12))
        background = shape(R.color.ios_card, 22)
        pressable(Press.CARD)
        addView(text(valueText, 22f, when (tone) { Tone.OK -> R.color.ok; Tone.WARN -> R.color.warn; else -> R.color.text }, medium = true))
        addView(muted(label))
        setOnClickListener { onClick() }
    }

    // ------------------------------------------------------------------ default phone app

    @Suppress("DEPRECATION") // The platform role and legacy Telecom APIs both return an Activity result.
    private fun requestDialerRole() {
        try {
            val intent = if (Build.VERSION.SDK_INT >= 29) {
                val roles = getSystemService(RoleManager::class.java)
                if (roles == null || !roles.isRoleAvailable(RoleManager.ROLE_DIALER)) {
                    dialerRequestMessage = R.string.dialer_role_unavailable
                    Log.w("ymessage", "Default dialer role unavailable on SDK ${Build.VERSION.SDK_INT}")
                    render()
                    return
                }
                roles.createRequestRoleIntent(RoleManager.ROLE_DIALER)
            } else {
                Intent(android.telecom.TelecomManager.ACTION_CHANGE_DEFAULT_DIALER)
                    .putExtra(android.telecom.TelecomManager.EXTRA_CHANGE_DEFAULT_DIALER_PACKAGE_NAME, packageName)
            }
            dialerRequestMessage = null
            startActivityForResult(intent, REQUEST_DIALER_ROLE)
        } catch (e: ActivityNotFoundException) {
            dialerRequestUnavailable(e)
        } catch (e: SecurityException) {
            dialerRequestUnavailable(e)
        }
    }

    private fun dialerRequestUnavailable(e: RuntimeException) {
        Log.w("ymessage", "Could not open default dialer request", e)
        dialerRequestMessage = R.string.dialer_role_request_failed
        render()
    }

    @Deprecated("The platform role request uses the Activity result API.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_DIALER_ROLE) return
        val held = app.sims.isDialer()
        Log.i("ymessage", "Default dialer request: result=$resultCode held=$held sdk=${Build.VERSION.SDK_INT}")
        dialerRequestMessage = dialerRoleMessage(held, resultCode)
        render()
        if (held) app.hub.refresh()
    }

    private companion object {
        const val REQ_PERMS = 1
        const val REQUEST_DIALER_ROLE = 2
        const val REQ_SMS = 3
        const val PREF_SETUP_LATER = "ui_setup_later"
        const val PREF_MODE_CHOSEN = "ui_setup_mode_chosen"
        const val RING_DP = 44
        const val DISABLED_ALPHA = .45f
    }
}

internal fun dialerRoleMessage(held: Boolean, resultCode: Int): Int? = when {
    held -> null
    resultCode == Activity.RESULT_OK -> R.string.dialer_role_unconfirmed
    else -> R.string.dialer_role_not_granted
}
