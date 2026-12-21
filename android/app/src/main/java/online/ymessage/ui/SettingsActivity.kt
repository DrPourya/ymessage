package online.ymessage.ui

import android.os.Build
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.RadioButton
import online.ymessage.R
import online.ymessage.audio.CallForwardMemory
import online.ymessage.audio.UplinkPreference.Method
import online.ymessage.data.SmsRepo
import online.ymessage.helper.CallAudio
import online.ymessage.helper.LocalMutes
import online.ymessage.helper.MicPath
import online.ymessage.link.Hub
import online.ymessage.telecom.CallRegistry

/** Settings: bridged calls, the phone's call screen, updates and language. */
class SettingsActivity : Screen() {

    override fun build() {
        topBar(getString(R.string.ui_settings), true)
        microphone()
        uplinkMethod()
        callAudioFix()

        val calls = card()
        row(calls, R.drawable.ic_ui_call, Tone.NEUTRAL, getString(R.string.ui_call_screen), getString(R.string.ui_call_screen_sub),
            end = toggle(app.prefs.getBoolean(Hub.PREF_CALL_SCREEN, true), getString(R.string.ui_call_screen)) { on ->
                app.prefs.edit().putBoolean(Hub.PREF_CALL_SCREEN, on).apply()
            })
        row(calls, R.drawable.ic_ui_chat, Tone.NEUTRAL, getString(R.string.ui_sms_relay), getString(R.string.ui_sms_relay_sub),
            end = toggle(app.sms.enabled, getString(R.string.ui_sms_relay)) { on ->
                if (on && !app.sms.granted()) requestPermissions(SmsRepo.PERMS, REQ_SMS) else app.hub.setSmsWanted(on)
            })

        callDance()

        val lang = card()
        header(lang, getString(R.string.ui_language))
        val current = Language.get(this)
        for (tag in listOf("") + Language.TAGS) {
            val r = row(lang, null, Tone.NEUTRAL, if (tag.isEmpty()) getString(R.string.ui_same_as_phone) else Language.nativeName(tag)) {
                Language.set(this, tag)
                if (Build.VERSION.SDK_INT < 33) recreate()
            }
            r.addView(radio(tag == current), LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(8); gravity = Gravity.CENTER_VERTICAL })
        }

    }

    /** How Willy moves on the call screen: a random one each call, or always the one picked here. */
    private fun callDance() {
        val c = card()
        header(c, getString(R.string.ui_dance_title))
        val current = CallDance.chosen(app.prefs)
        for ((key, title) in listOf(CallDance.RANDOM to R.string.ui_dance_random) + CallDance.entries.map { it.name to it.title }) {
            val r = row(c, null, Tone.NEUTRAL, getString(title)) {
                app.prefs.edit().putString(CallDance.PREF, key).apply()
                render()
            }
            r.addView(radio(key == current), LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(8); gravity = Gravity.CENTER_VERTICAL })
        }
    }

    private fun uplinkMethod() {
        if (app.hub.helper.audioLevel() == "unavailable") return
        val preference = app.hub.uplinkPreference
        val selection = preference.selection
        val preferred = preference.preferred
        val c = card()
        header(c, getString(R.string.ui_uplink_method))
        for (method in Method.entries) {
            val label = when {
                method != Method.AUTO -> method.wire
                selection == Method.AUTO && preferred != Method.AUTO -> getString(R.string.ui_uplink_auto_preferred, preferred.wire)
                else -> getString(R.string.ui_uplink_auto)
            }
            val r = row(c, null, Tone.NEUTRAL, label) {
                preference.select(method)
                render()
            }
            r.addView(radio(method == selection), LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(8); gravity = Gravity.CENTER_VERTICAL })
        }
        c.addView(muted(getString(R.string.ui_uplink_method_help)).apply { setPadding(0, dp(4), 0, dp(4)) })
    }

    /**
     * The phone's own microphone during bridged calls (issue #2): by default a redirect audio mode takes it out of the
     * call where the phone allows it (MicPath); muting it is opt-in, since on some phones that also mutes the iPhone.
     * Under the choices: what it does on this phone, what it did in the last call, and whether your voice got through.
     */
    private fun microphone() {
        if (app.hub.helper.audioLevel() == "unavailable") return
        val mic = app.hub.audio.mic
        val c = card()
        header(c, getString(R.string.ui_mic_title))
        for ((choice, title, sub) in listOf(
            Triple(MicPath.Setting.AUTO, R.string.ui_mic_out_choice, R.string.ui_mic_out_sub),
            Triple(MicPath.Setting.MUTE, R.string.ui_mic_muted, R.string.ui_mic_muted_sub),
            Triple(MicPath.Setting.OPEN, R.string.ui_mic_open, R.string.ui_mic_open_sub))) {
            val r = row(c, null, Tone.NEUTRAL, getString(title), getString(sub)) {
                // A tap sets it; on the one already chosen it also forgets what the redirect modes did here, so they are tried anew.
                Thread { app.hub.audio.setMic(choice); app.hub.pushStatus() }.start()
            }
            r.addView(radio(choice == mic), LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(8); gravity = Gravity.CENTER_VERTICAL })
        }

        val h = app.hub.audio.helperStatus()
        val autoFailed = mic == MicPath.Setting.AUTO && (Build.VERSION.SDK_INT < 33 ||
            app.hub.audio.redirectMemory().let { m -> m[MicPath.Redirect.CALL_REDIRECT]?.usable == false &&
                (m[MicPath.Redirect.CALL_SCREENING]?.usable ?: false) == false })
        val blocked = mic == MicPath.Setting.MUTE && app.hub.audio.memory() == LocalMutes.Memory.BREAKS_UPLINK
        // No mic mute on this phone keeps the iPhone's voice in the call (Qualcomm: Android's mute is the whole Tx path).
        val unsupported = mic == MicPath.Setting.MUTE && !LocalMutes.canMute(CallAudio.silence, codecMic = app.hub.helper.codecMic)
        // Qualcomm: Android's mute keeps the iPhone's voice with the in-call music injection only (LocalMutes).
        val inCallMusic = unsupported && LocalMutes.canMute(CallAudio.silence, "telephony_tx")
        // Without a redirect mode the default setting's next step: the maker's own mic switch, where this phone has one that holds.
        val vendor = autoFailed && LocalMutes.autoPlan(CallAudio.silence, app.hub.audio.memory(), codecMic = app.hub.helper.codecMic).vendorMic
        // Samsung with a Qualcomm chip: no redirect mode and no maker's switch, Android's own mute with in-call music (checked).
        val autoAndroid = mic == MicPath.Setting.AUTO && LocalMutes.autoTelecom(CallAudio.silence, "telephony_tx") &&
            app.hub.audio.memory().let { it != LocalMutes.Memory.BREAKS_UPLINK && it != LocalMutes.Memory.UNVERIFIED }
        // Samsung's call-forwarding mode takes the mic out of every bridged call, whatever the setting.
        val callFwd = app.hub.audio.callFwdAllowed && app.hub.audio.callFwdMemory() == CallForwardMemory.Value.OK
        val note = getString(when {
            callFwd -> R.string.mic_callfwd_note
            vendor && !CallAudio.silence.vendorMicKeys -> R.string.mic_auto_codec
            vendor -> R.string.mic_auto_vendor
            autoAndroid -> R.string.mic_auto_android
            autoFailed -> R.string.mic_auto_unavailable
            mic == MicPath.Setting.AUTO -> R.string.mic_auto_note
            inCallMusic -> R.string.mic_mute_incall_music
            unsupported -> R.string.mic_mute_unsupported
            blocked -> R.string.mic_mute_blocked
            mic == MicPath.Setting.MUTE -> R.string.mic_mute_on
            else -> R.string.mic_open_note
        })
        val warn = blocked || (unsupported && !inCallMusic) || (autoFailed && !vendor)
        c.addView(text(note, 12f, if (warn) R.color.warn else R.color.muted).apply { setPadding(0, dp(8), 0, dp(4)) })
        h.optString("micPath").takeIf { it.isNotEmpty() }?.let { p ->
            c.addView(muted(when (p) {
                "off" -> getString(R.string.mic_now_off, app.hub.helper.lastMic?.optString("mode") ?: "")
                "muted" -> getString(R.string.mic_now_muted)
                else -> getString(R.string.mic_now_open)
            }).apply { setPadding(0, dp(4), 0, dp(4)) })
        }
        h.optString("uplink").takeIf { it.isNotEmpty() }?.let { u ->
            c.addView(text(getString(R.string.uplink_title) + ": " + getString(when (u) {
                "ok" -> R.string.uplink_ok
                "checking" -> R.string.uplink_checking
                "muted-locally-fixed" -> if (mic == MicPath.Setting.MUTE) R.string.uplink_fixed else R.string.uplink_fixed_redirect
                "off" -> R.string.uplink_off
                else -> R.string.uplink_unverified
            }), 12f, if (u == "muted-locally-fixed") R.color.warn else R.color.muted).apply { setPadding(0, dp(4), 0, dp(4)) })
        }
        callForwarding(c)
    }

    /**
     * Samsung's call-forwarding mode (issue #34), on Samsung phones only and off by default: a last resort for phones
     * where no Android way into the call opens. It writes Samsung audio keys that other phones never need, so it is the
     * owner's choice, never automatic.
     */
    private fun callForwarding(c: LinearLayout) {
        if (!Build.MANUFACTURER.equals("samsung", ignoreCase = true)) return
        row(c, null, Tone.NEUTRAL, getString(R.string.ui_callfwd_switch), getString(R.string.ui_callfwd_switch_sub),
            end = toggle(app.hub.audio.callFwdAllowed, getString(R.string.ui_callfwd_switch)) { on -> app.hub.audio.setCallFwdAllowed(on) })
    }

    @Volatile private var moduleAsked = false
    @Volatile private var moduleBusy = false

    /**
     * The call-audio Magisk module (helper MagiskModule) on a phone whose audio configuration wires no route for the
     * client's voice into calls: install it (then restart), or remove it. Shown only where the helper reports it needed
     * or installed; its state is asked once per visit.
     */
    private fun callAudioFix() {
        val h = app.hub.helper
        if (!moduleAsked && h.connected) { moduleAsked = true; Thread { h.module("state"); main.post { if (!isFinishing) render() } }.start() }
        val m = h.module ?: return
        val state = m.optString("state")
        if (state !in FIX_SHOWN) return
        val c = card()
        header(c, getString(R.string.fix_title))
        val why = m.optString("why")
        val (note, warn) = when (state) {
            "available" -> getString(R.string.fix_available) to true
            "pending" -> getString(R.string.fix_pending) to false
            "active" -> getString(R.string.fix_active) to false
            "inactive" -> getString(R.string.fix_inactive, why) to true
            "removing" -> getString(R.string.fix_removing) to false
            "not-for" -> getString(R.string.fix_not_for, why) to true
            "no-magisk" -> getString(R.string.fix_no_magisk) to true
            else -> getString(R.string.fix_no_root) to true
        }
        c.addView(text(if (moduleBusy) getString(R.string.fix_installing) else note, 12f, if (warn && !moduleBusy) R.color.warn else R.color.muted)
            .apply { setPadding(0, dp(4), 0, dp(4)) })
        m.optString("error").takeIf { it.isNotEmpty() }?.let {
            c.addView(text(getString(R.string.fix_failed, it), 12f, R.color.bad).apply { setPadding(0, dp(4), 0, dp(4)) })
        }
        if (moduleBusy) return
        val actions = ArrayList<android.view.View>()
        when (state) {
            "available" -> actions += chip(getString(R.string.fix_install)) { ask(R.string.fix_confirm, R.string.fix_install) { act("install") } }
            "pending", "removing" -> actions += chip(getString(R.string.fix_reboot)) { ask(R.string.fix_reboot_confirm, R.string.fix_reboot) { act("reboot") } }
        }
        if (state == "pending" || state == "active" || state == "inactive")
            actions += chip(getString(R.string.fix_remove)) { ask(R.string.fix_remove_confirm, R.string.fix_remove) { act("remove") } }
        if (actions.isNotEmpty()) chips(c, *actions.toTypedArray())
    }

    private fun ask(message: Int, ok: Int, then: () -> Unit) {
        android.app.AlertDialog.Builder(this).setMessage(message).setPositiveButton(ok) { _, _ -> then() }
            .setNegativeButton(android.R.string.cancel, null).show()
    }

    private fun act(action: String) {
        moduleBusy = true; render()
        Thread { app.hub.helper.module(action); moduleBusy = false; main.post { if (!isFinishing) render() } }.start()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode == REQ_SMS) app.hub.setSmsWanted(true)
        render()
    }

    private companion object {
        const val REQ_SMS = 1
        /** The module states with something to say or do (the others: not needed on this phone). */
        val FIX_SHOWN = setOf("available", "pending", "active", "inactive", "removing", "not-for", "no-root", "no-magisk")
    }

    /** iOS's choice mark: a blue tick on the chosen row, an empty space of the same size on the others; the row takes the tap. */
    private fun radio(on: Boolean) = RadioButton(this).apply {
        isChecked = on; isClickable = false; isFocusable = false
        val tick = getDrawable(R.drawable.ic_ui_check)!!.mutate().apply { setTint(col(R.color.accent)) }
        buttonDrawable = android.graphics.drawable.StateListDrawable().apply {
            addState(intArrayOf(android.R.attr.state_checked), tick)
            addState(intArrayOf(), getDrawable(R.drawable.ic_ui_check)!!.mutate().apply { alpha = 0 })
        }
    }
}
