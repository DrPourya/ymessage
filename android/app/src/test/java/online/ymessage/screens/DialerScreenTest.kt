package online.ymessage.screens

import android.content.Intent
import android.net.Uri
import android.provider.CallLog
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import android.widget.PopupMenu
import android.widget.TextView
import online.ymessage.R
import online.ymessage.screens.PhoneFixture.ADA
import online.ymessage.screens.PhoneFixture.BOB
import online.ymessage.screens.PhoneFixture.LogRow
import online.ymessage.screens.PhoneFixture.app
import online.ymessage.screens.Screens.has
import online.ymessage.screens.Screens.tap
import online.ymessage.screens.Screens.texts
import online.ymessage.ui.DialerActivity
import online.ymessage.ui.DialerKeypad
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowPopupMenu

/** The phone's own dialer, laid out as iOS Phone: Calls, Contacts and Keypad tabs; one Call key with a SIM picker, carrier and secret codes. */
@RunWith(ScreenRunner::class)
class DialerScreenTest {
    private fun s(id: Int, vararg args: Any) = app.getString(id, *args)
    private val telecom get() = shadowOf(app.getSystemService(TelecomManager::class.java))

    @Before fun setUp() {
        Screens.fresh()
    }

    private fun open(intent: Intent.() -> Unit = {}): DialerActivity {
        val a = PhoneFixture.open(DialerActivity::class.java, intent).get()
        Screens.settle { has(a, s(R.string.tab_keypad)) }
        return a
    }

    private fun number(a: DialerActivity) = Screens.root(a).findViewWithTag<TextView>(DialerKeypad.NUMBER_TAG).text.toString()

    private fun showCalls(a: DialerActivity) = tap(a, s(R.string.tab_calls))

    /** Types [digits] on the keys ("+" is a long press on 0, as on the pad). */
    private fun type(a: DialerActivity, digits: String) {
        for (d in digits) if (d == '+') Screens.longTap(Screens.require(a, "0")) else tap(a, d.toString())
    }

    @Test fun keysTypeDeleteAndClear() {
        val a = open()
        type(a, "123")
        assertEquals("123", number(a))
        tap(Screens.byDesc(a, s(R.string.dial_delete)))
        assertEquals("12", number(a))
        Screens.longTap(Screens.byDesc(a, s(R.string.dial_delete)))
        assertEquals("", number(a))
        Screens.longTap(Screens.require(a, "0"))
        assertEquals("a long press on 0 types +", "+", number(a))
    }

    @Test fun aTelLinkFillsTheNumber() {
        val a = open { data = Uri.parse("tel:$ADA") }
        assertEquals(ADA, number(a))
    }

    @Test fun oneSimHasOneCallButtonThatPlacesTheCall() {
        PhoneFixture.oneSim()
        val a = open()
        assertTrue(texts(a).toString(), Screens.byDesc(Screens.root(a), s(R.string.dial)) != null)
        type(a, "+10000000002")
        tap(Screens.byDesc(a, s(R.string.dial)))
        val out = telecom.lastOutgoingCall
        assertEquals(Uri.fromParts("tel", BOB, null), out.address)
        assertEquals("the field empties after dialing", "", number(a))
    }

    @Test fun twoSimsShareOneCallKeyAndThePillPicksTheSim() {
        PhoneFixture.twoSims()
        val a = open()
        tap(a, "SIM 1 · Line A")
        val menu = ShadowPopupMenu.getLatestPopupMenu()!!
        val lineB = menu.menu.getItem(1)
        assertEquals("SIM 2 · Line B", lineB.title.toString())
        shadowOf(menu).onMenuItemClickListener.onMenuItemClick(lineB)
        assertTrue(texts(a).toString(), has(a, "SIM 2 · Line B"))
        type(a, "+10000000002")
        tap(Screens.byDesc(a, s(R.string.dial)))
        @Suppress("DEPRECATION")
        assertEquals("placed on Line B's calling account", PhoneFixture.handle(3),
            telecom.lastOutgoingCall.extras.getParcelable<android.telecom.PhoneAccountHandle>(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE))
    }

    @Test fun aCarrierCodeGoesToUssdNotToACall() {
        PhoneFixture.oneSim()
        val a = open()
        type(a, "*100#")
        tap(Screens.byDesc(a, s(R.string.dial)))
        assertTrue("no call placed", telecom.allOutgoingCalls.isEmpty())
        val d = Screens.alert()!!
        assertTrue(Screens.dialogTexts(d).toString(), Screens.dialogTexts(d).contains("*100#"))
    }

    @Test fun aSecretCodeGoesToTheAppThatRegisteredIt() {
        PhoneFixture.oneSim()
        val a = open()
        type(a, "*#*#4636#*#*")
        tap(Screens.byDesc(a, s(R.string.dial)))
        assertTrue(telecom.allOutgoingCalls.isEmpty())
        assertEquals(listOf("4636"), shadowOf(app.getSystemService(TelephonyManager::class.java)).sentDialerSpecialCodes)
        assertEquals("", number(a))
    }

    @Test fun aLongPressOnOneCallsVoicemail() {
        PhoneFixture.oneSim()
        val a = open()
        Screens.longTap(Screens.require(a, "1"))
        assertEquals("voicemail", telecom.lastOutgoingCall.address.scheme)
    }

    /** Names come from the whole address book (ContactsRepo.all), which the fake provider does not serve: rows show numbers here. */
    @Test fun recentsListCallsAndATapCalls() {
        PhoneFixture.oneSim()
        PhoneFixture.providers(listOf(LogRow(1, ADA, CallLog.Calls.MISSED_TYPE, 60_000), LogRow(2, BOB, CallLog.Calls.OUTGOING_TYPE, 120_000)))
        val a = open()
        showCalls(a)
        Screens.settle { has(a, ADA) }
        assertTrue(texts(a).toString(), has(a, ADA) && has(a, BOB))
        assertTrue(texts(a).toString(), texts(a).any { it.contains(s(R.string.call_type_missed)) })
        assertTrue(texts(a).toString(), texts(a).any { it.contains(s(R.string.call_type_out)) })
        tap(a, ADA)
        assertEquals(Uri.fromParts("tel", ADA, null), telecom.lastOutgoingCall.address)
    }

    @Test fun noRecentCallsSaysSo() {
        PhoneFixture.providers()
        val a = open()
        showCalls(a)
        Screens.settle { has(a, s(R.string.dialer_recents_empty)) }
        assertTrue(texts(a).toString(), has(a, s(R.string.dialer_recents_empty)))
    }
}
