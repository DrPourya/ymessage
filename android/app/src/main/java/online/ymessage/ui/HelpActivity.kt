package online.ymessage.ui

import android.graphics.Typeface
import android.os.Build
import android.view.View
import android.widget.LinearLayout
import android.widget.Toast
import online.ymessage.R
import online.ymessage.report.PhoneReport
import online.ymessage.report.ReportUi
import online.ymessage.update.AppUpdate
import online.ymessage.report.Tickets

/**
 * Help and diagnostics: what stands between this phone and call audio (with the fix), the audio helper, the
 * self-test, the link log, the problem report, TCP debugging, and the project on GitHub.
 */
class HelpActivity : Screen() {

    override fun build() {
        topBar(getString(R.string.ui_help), false)
        sectionTabs(2)
        showProblems()

        val audio = card()
        header(audio, getString(R.string.ui_call_audio))
        if (app.hub.helper.audioLevel() == "fallback") audio.addView(muted(getString(R.string.audio_android11_12)).apply { setPadding(0, dp(4), 0, dp(4)) })
        val h = app.hub.audio.helperStatus()
        val running = helperRunning()
        row(audio, R.drawable.ic_ui_graphic_eq, if (running) Tone.OK else Tone.WARN, getString(R.string.step_helper),
            if (running) getString(R.string.helper_running, h.optString("method", "auto")) +
                (h.optString("capture").takeIf { it.isNotEmpty() }?.let { " · " + getString(R.string.helper_capture, it) } ?: "")
            else app.hub.helper.failure?.let { getString(R.string.helper_failed, it) } ?: getString(R.string.helper_stopped),
            end = if (running) null else link(getString(R.string.action_start)) {
                android.widget.Toast.makeText(this, R.string.helper_starting, android.widget.Toast.LENGTH_SHORT).show()
                Thread {
                    val err = app.hub.helper.ensureRunning(); app.hub.refresh()
                    main.post {
                        android.widget.Toast.makeText(this, if (err == null) getString(R.string.helper_started) else getString(R.string.helper_failed, err),
                            android.widget.Toast.LENGTH_LONG).show()
                        render()
                    }
                }.start()
            })
        // Started through Wireless debugging and still failing (not the Wi-Fi case): most often Android has dropped
        // the pairing (it forgets it after some days unused, or when Wireless debugging is reset): pair again.
        if (!running && h.optString("why") != "wifi" && app.hub.helper.failure != null && Build.VERSION.SDK_INT >= 30) {
            audio.addView(muted(getString(R.string.helper_failed_help)).apply { setPadding(0, dp(4), 0, dp(4)) })
            audio.addView(chip(getString(R.string.pair_adb_again), R.drawable.ic_ui_wifi) { startWirelessDebuggingPairing() },
                LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(4); bottomMargin = dp(8) })
        }
        if (Build.VERSION.SDK_INT >= 30) {
            val done = wirelessDebuggingDone()
            row(audio, R.drawable.ic_ui_wifi, if (done) Tone.OK else Tone.NEUTRAL, getString(R.string.step_adb),
                getString(if (done) R.string.ui_paired else R.string.ui_not_set_up),
                end = link(getString(if (done) R.string.ui_pair_again else R.string.action_pair)) { startWirelessDebuggingPairing() })
        }
        val tcp = tcpDebuggingOn()
        row(audio, R.drawable.ic_ui_lan, if (tcp) Tone.OK else Tone.NEUTRAL, getString(R.string.ui_tcp),
            if (tcp) getString(R.string.adb_tcp_on, tcpPort()) else getString(R.string.ui_tcp_sub),
            end = toggle(tcp, getString(R.string.ui_tcp)) { on -> if (on) enableTcpAdb() else turnOffTcpAdb() })

        // The self-test's last result, one line per method, as the helper reports it.
        val test = card()
        header(test, getString(R.string.ui_selftest))
        app.hub.lastSelftest?.let { st ->
            val methods = st.optJSONArray("methods")
            val lines = (0 until (methods?.length() ?: 0)).joinToString("\n") {
                val m = methods!!.getJSONObject(it); "${if (m.optBoolean("ok")) "✓" else "✗"} ${m.optString("name")}  ${m.optString("note")}"
            }
            test.addView(muted(getString(R.string.selftest_result, st.optString("chosen", "–")) + "\n" + lines).apply {
                typeface = Typeface.MONOSPACE; textDirection = View.TEXT_DIRECTION_LTR; setPadding(0, dp(4), 0, dp(4))
            })
        } ?: test.addView(muted(getString(R.string.ui_selftest_none)).apply { setPadding(0, dp(4), 0, dp(4)) })
        test.addView(chip(getString(R.string.ui_run_selftest), R.drawable.ic_ui_graphic_eq) { Thread { app.hub.selftest() }.start() },
            LinearLayout.LayoutParams(-2, -2).apply { topMargin = dp(8); bottomMargin = dp(4) })

        val tools = card()
        row(tools, R.drawable.ic_ui_list_alt, Tone.NEUTRAL, getString(R.string.link_log), getString(R.string.ui_link_log_sub), end = chevron()) { showLinkLog() }
        row(tools, R.drawable.ic_ui_chat, Tone.NEUTRAL, getString(R.string.tickets_title), getString(R.string.tickets_sub), end = withDot(Tickets.anyUnread(this))) { ReportUi.track(this) }
        updateRow(tools)
        // Part of the page, not of the floating bottom: that stays one button tall, and text floating there would
        // be drawn over whatever scrolls beneath it.
        content.addView(muted(getString(R.string.ui_report_sub)).apply { textAlignment = View.TEXT_ALIGNMENT_CENTER; setPadding(0, dp(8), 0, 0) })
        content.addView(muted(getString(R.string.rights_notice)).apply { textAlignment = View.TEXT_ALIGNMENT_CENTER; setPadding(0, dp(8), 0, 0) })


        // The report is what an issue needs most: the screen's one filled button.
        primary(getString(R.string.report_title)) { ReportUi.send(this) { PhoneReport.build(app) } }
    }

    private fun updateRow(card: LinearLayout) {
        val available = AppUpdate.available(this)
        val sub = if (available) getString(R.string.update_new_version, AppUpdate.latest(this)) else AppUpdate.installed(this)
        row(card, R.drawable.ic_ui_list_alt, Tone.NEUTRAL, getString(R.string.update_check), sub, end = withDot(available)) {
            if (available) startActivity(AppUpdate.downloadIntent()) else checkForUpdate()
        }
    }

    private fun checkForUpdate() {
        val context = applicationContext
        Thread({
            val reached = AppUpdate.refresh(context)
            runOnUiThread {
                if (isFinishing) return@runOnUiThread
                render()
                val message = when {
                    !reached -> getString(R.string.update_failed)
                    AppUpdate.available(this) -> getString(R.string.update_new_version, AppUpdate.latest(this))
                    else -> getString(R.string.update_latest, AppUpdate.installed(this))
                }
                Toast.makeText(this, message, Toast.LENGTH_LONG).show()
            }
        }, "update").start()
    }

    private fun icon(res: Int) = chevron().apply { setImageResource(res) }
}
