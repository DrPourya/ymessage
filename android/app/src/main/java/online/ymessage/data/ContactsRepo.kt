package online.ymessage.data

import android.os.Looper
import android.os.Handler
import android.database.ContentObserver
import online.ymessage.core.numberKey

import android.content.ContentProviderOperation
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Email
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.ContactsContract.CommonDataKinds.StructuredName
import android.provider.ContactsContract.Data
import android.provider.ContactsContract.RawContacts
import android.util.Base64
import android.util.Log
import online.ymessage.core.Contact
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import online.ymessage.core.Phone as PhoneEntry

class ContactsRepo(private val ctx: Context) {
    private val cr get() = ctx.contentResolver

    fun observe(onChange: () -> Unit) {
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) = onChange()
        }
        try { cr.registerContentObserver(ContactsContract.AUTHORITY_URI, true, observer) } catch (_: SecurityException) {}
    }

    /** Hash of every raw contact's (id, version), or null if the provider could not be read. */
    fun version(): String? {
        val md = MessageDigest.getInstance("SHA-1")
        // The pictures' size is part of what clients hold: a new size must re-send contacts that did not change.
        md.update("photos:$FAVOURITE_PX/$THUMB_PX;".toByteArray())
        try {
            cr.query(RawContacts.CONTENT_URI, arrayOf(RawContacts._ID, RawContacts.VERSION),
                "${RawContacts.DELETED} = 0", null, RawContacts._ID)?.use { c ->
                while (c.moveToNext()) md.update("${c.getLong(0)}:${c.getLong(1)};".toByteArray())
            } ?: return null
        } catch (e: RuntimeException) {
            return null
        }
        return md.digest().joinToString("") { "%02x".format(it) }.take(16)
    }

    fun all(withPhotos: Boolean = true): List<Contact> = readAll(withPhotos).orEmpty()

    /** A complete contacts snapshot, or null if the provider could not be read. */
    fun readAll(withPhotos: Boolean = true): List<Contact>? {
        val byId = LinkedHashMap<Long, Builder>()
        try {
            cr.query(Data.CONTENT_URI,
                arrayOf(Data.CONTACT_ID, Data.MIMETYPE, Data.DISPLAY_NAME_PRIMARY, Data.DATA1, Data.DATA2, Data.DATA3,
                    Data.STARRED, Data.PHOTO_THUMBNAIL_URI, Data.PHOTO_URI),
                "${Data.MIMETYPE} IN (?, ?)", arrayOf(Phone.CONTENT_ITEM_TYPE, Email.CONTENT_ITEM_TYPE),
                "${Data.DISPLAY_NAME_PRIMARY} COLLATE LOCALIZED ASC")?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getLong(0)
                    val b = byId.getOrPut(id) {
                        Builder(id, c.getString(2) ?: "", c.getInt(6) != 0, c.getString(7), c.getString(8))
                    }
                    when (c.getString(1)) {
                        Phone.CONTENT_ITEM_TYPE -> c.getString(3)?.let { n ->
                            // One entry per number however it is written (update() matches numbers the same way).
                            if (b.phones.none { it.n == n || numberKey(it.n).let { k -> k.isNotEmpty() && k == numberKey(n) } }) b.phones.add(PhoneEntry(n, phoneType(c.getInt(4)), c.getString(5)))
                        }
                        Email.CONTENT_ITEM_TYPE -> c.getString(3)?.let { if (it !in b.emails) b.emails.add(it) }
                    }
                }
            } ?: return null
        } catch (e: RuntimeException) {
            return null
        }
        return byId.values.map { b ->
            Contact(b.id, b.name, b.phones, b.emails, if (withPhotos) photoOf(b) else null, b.starred)
        }
    }

    private class Builder(val id: Long, val name: String, val starred: Boolean, val photo: String?, val fullPhoto: String?) {
        val phones = ArrayList<PhoneEntry>()
        val emails = ArrayList<String>()
    }

    private fun phoneType(t: Int) = PhoneLabels.typeName(t)

    /**
     * Favourites fill large cards on the clients, so they get the full picture at [FAVOURITE_PX]; everyone else the
     * small thumbnail, which keeps the contacts sync light.
     */
    private fun photoOf(b: Builder): String? =
        if (b.starred) (b.fullPhoto ?: b.photo)?.let { thumbnail(it, FAVOURITE_PX, 85) } else b.photo?.let { thumbnail(it, THUMB_PX, 70) }

    /** Down-scaled JPEG (≤ [px]), base64. */
    private fun thumbnail(uri: String, px: Int, quality: Int): String? = try {
        cr.openInputStream(Uri.parse(uri))?.use { s ->
            val bmp = BitmapFactory.decodeStream(s) ?: return null
            val scale = px.toFloat() / maxOf(bmp.width, bmp.height)
            val small = if (scale < 1f) Bitmap.createScaledBitmap(bmp, (bmp.width * scale).toInt(), (bmp.height * scale).toInt(), true) else bmp
            val out = ByteArrayOutputStream()
            small.compress(Bitmap.CompressFormat.JPEG, quality, out)
            Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
        }
    } catch (t: Throwable) {
        null
    }

    /** Star / unstar a contact (Favourites, as in the Phone app). Returns rows changed or -1. */
    fun setStarred(contactId: Long, on: Boolean, dryRun: Boolean = false): Int = try {
        if (dryRun) 0 else cr.update(ContactsContract.Contacts.CONTENT_URI, android.content.ContentValues().apply { put(ContactsContract.Contacts.STARRED, if (on) 1 else 0) },
            "${ContactsContract.Contacts._ID} = ?", arrayOf(contactId.toString()))
    } catch (t: Throwable) {
        android.util.Log.w("ymessage", "star refused: ${t.message}"); -1
    }

    /** Removes the contact from the phone; its account (Google…) deletes it too. Null on success, otherwise the reason. */
    fun delete(contactId: Long, dryRun: Boolean = false): String? = try {
        val uri = ContactsContract.Contacts.CONTENT_URI.buildUpon().appendPath(contactId.toString()).build()
        if (contactId < 0) "missing contact" else if (dryRun || cr.delete(uri, null, null) > 0) null else "contact not found"
    } catch (t: Throwable) {
        android.util.Log.w("ymessage", "delete refused: ${t.message}"); "Android refused the change"
    }

    fun isStarred(contactId: Long): Boolean? = try {
        cr.query(ContactsContract.Contacts.CONTENT_URI, arrayOf(ContactsContract.Contacts.STARRED), "${ContactsContract.Contacts._ID} = ?",
            arrayOf(contactId.toString()), null)?.use { if (it.moveToFirst()) it.getInt(0) == 1 else null }
    } catch (t: Throwable) { null }

    /** Debug (adb) clean-up of a throw-away test contact: deletes it only if every number on it is a test number. */
    fun deleteTestContact(contactId: Long): String {
        val c = all(withPhotos = false).firstOrNull { it.id == contactId } ?: return "not found"
        if (c.phones.isEmpty() || c.phones.any { !Regex("""\+?1000000000\d""").matches(it.n.filter { ch -> !ch.isWhitespace() }) }) return "refused: not a test contact"
        val n = cr.delete(ContactsContract.Contacts.CONTENT_URI.buildUpon().appendPath(contactId.toString())
            .appendQueryParameter(ContactsContract.CALLER_IS_SYNCADAPTER, "true").build(), null, null)
        return "deleted $n"
    }

    /**
     * Where a new contact goes: the account picked for new contacts in Android's Contacts settings.
     * From Android 16 the provider refuses device-only contacts while that account is a cloud one (Google…).
     */
    private fun accountForNewContacts(): android.accounts.Account? {
        if (Build.VERSION.SDK_INT < 36) return null
        return try {
            val d = RawContacts.DefaultAccount.getDefaultAccountForNewContacts(cr)
            if (d.state == RawContacts.DefaultAccount.DefaultAccountAndState.DEFAULT_ACCOUNT_STATE_CLOUD ||
                d.state == RawContacts.DefaultAccount.DefaultAccountAndState.DEFAULT_ACCOUNT_STATE_SIM) d.account else null
        } catch (t: Throwable) {
            Log.w("ymessage", "default contacts account unknown: ${t.message}"); null
        }
    }

    /** Inserts a contact into the account for new contacts. Never modifies existing ones. */
    fun add(name: String, phones: List<PhoneEntry>, emails: List<String>, dryRun: Boolean = false): Long {
        // Two clients can send the same new contact (a Mac and an iPhone sharing one address book): keep one.
        if (!dryRun) sameContact(name, phones)?.let { return it }
        val ops = ArrayList<ContentProviderOperation>()
        val account = accountForNewContacts()
        ops.add(ContentProviderOperation.newInsert(RawContacts.CONTENT_URI)
            .withValue(RawContacts.ACCOUNT_TYPE, account?.type).withValue(RawContacts.ACCOUNT_NAME, account?.name).build())
        ops.add(ContentProviderOperation.newInsert(Data.CONTENT_URI).withValueBackReference(Data.RAW_CONTACT_ID, 0)
            .withValue(Data.MIMETYPE, StructuredName.CONTENT_ITEM_TYPE).withValue(StructuredName.DISPLAY_NAME, name).build())
        for (p in phones) { val k = PhoneLabels.forNew(p.type, p.label)
            ops.add(ContentProviderOperation.newInsert(Data.CONTENT_URI).withValueBackReference(Data.RAW_CONTACT_ID, 0)
                .withValue(Data.MIMETYPE, Phone.CONTENT_ITEM_TYPE).withValue(Phone.NUMBER, p.n).withValue(Phone.TYPE, k.type)
                .withValue(Phone.LABEL, k.label).build()) }
        for (e in emails) ops.add(ContentProviderOperation.newInsert(Data.CONTENT_URI).withValueBackReference(Data.RAW_CONTACT_ID, 0)
            .withValue(Data.MIMETYPE, Email.CONTENT_ITEM_TYPE).withValue(Email.ADDRESS, e).withValue(Email.TYPE, Email.TYPE_HOME).build())
        if (dryRun) return -ops.size.toLong()
        val res = cr.applyBatch(ContactsContract.AUTHORITY, ops)
        val rawId = res[0].uri?.lastPathSegment?.toLongOrNull() ?: return -1
        cr.query(RawContacts.CONTENT_URI, arrayOf(RawContacts.CONTACT_ID), "${RawContacts._ID} = ?", arrayOf(rawId.toString()), null)?.use {
            if (it.moveToFirst()) return it.getLong(0)
        }
        return -1
    }

    private fun sameContact(name: String, phones: List<PhoneEntry>): Long? = phones.firstNotNullOfOrNull { p ->
        val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(p.n))
        cr.query(uri, arrayOf(ContactsContract.PhoneLookup._ID, ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use { c ->
            var id: Long? = null
            while (id == null && c.moveToNext()) if (c.getString(1) == name) id = c.getLong(0)
            id
        }
    }

    /**
     * Edits an existing contact: sets its name and replaces its phone numbers and e-mail addresses.
     * A contact can be made of several raw contacts (phone, Google, WhatsApp…). Only the writable ones are
     * touched; the new numbers go into the first of them. Returns null on success, otherwise the reason.
     */
    fun update(contactId: Long, name: String, phones: List<PhoneEntry>, emails: List<String>, dryRun: Boolean = false): String? {
        if (contactId < 0 || name.isBlank()) return "missing contact or name"
        val raws = ArrayList<Long>()
        cr.query(RawContacts.CONTENT_URI, arrayOf(RawContacts._ID),
            "${RawContacts.CONTACT_ID} = ? AND ${RawContacts.DELETED} = 0 AND ${RawContacts.RAW_CONTACT_IS_READ_ONLY} = 0",
            arrayOf(contactId.toString()), RawContacts._ID)?.use { c -> while (c.moveToNext()) raws.add(c.getLong(0)) }
        if (raws.isEmpty()) return "this contact cannot be edited (read-only account)"
        val primary = raws.first()
        val inRaws = "${Data.RAW_CONTACT_ID} IN (${raws.joinToString(",")})"
        val ops = ArrayList<ContentProviderOperation>()
        // Name: replace the structured name of the primary raw contact (the provider re-splits DISPLAY_NAME).
        ops.add(ContentProviderOperation.newDelete(Data.CONTENT_URI)
            .withSelection("${Data.RAW_CONTACT_ID} = ? AND ${Data.MIMETYPE} = ?", arrayOf(primary.toString(), StructuredName.CONTENT_ITEM_TYPE)).build())
        ops.add(ContentProviderOperation.newInsert(Data.CONTENT_URI).withValue(Data.RAW_CONTACT_ID, primary)
            .withValue(Data.MIMETYPE, StructuredName.CONTENT_ITEM_TYPE).withValue(StructuredName.DISPLAY_NAME, name).build())
        // Phones and e-mails: touch only what changed. A row that stays keeps its raw contact (Google, phone…), its
        // type and its custom label; a removed one is deleted where it lives; a new one goes into the primary.
        data class Row(val id: Long, val mime: String, val value: String, val type: Int, val label: String?)
        val existing = ArrayList<Row>()
        cr.query(Data.CONTENT_URI, arrayOf(Data._ID, Data.MIMETYPE, Data.DATA1, Data.DATA2, Data.DATA3), "$inRaws AND ${Data.MIMETYPE} IN (?, ?)",
            arrayOf(Phone.CONTENT_ITEM_TYPE, Email.CONTENT_ITEM_TYPE), null)?.use { c ->
            while (c.moveToNext()) existing.add(Row(c.getLong(0), c.getString(1) ?: "", c.getString(2) ?: "", c.getInt(3), c.getString(4)))
        }
        val keep = HashSet<Long>()
        for (p in phones) {
            val match = existing.firstOrNull { it.mime == Phone.CONTENT_ITEM_TYPE && it.id !in keep && numberKey(it.value) == numberKey(p.n) && numberKey(p.n).isNotEmpty() }
            if (match != null) {
                keep.add(match.id)
                // Same number: update the text if it was retyped, and the kind only when the user changed it
                // (a custom label stays unless one is sent: PhoneLabels).
                val v = android.content.ContentValues()
                if (match.value != p.n) v.put(Phone.NUMBER, p.n)
                PhoneLabels.forExisting(match.type, match.label, p.type, p.label)?.let { k ->
                    v.put(Phone.TYPE, k.type); if (k.label != null) v.put(Phone.LABEL, k.label) else v.putNull(Phone.LABEL)
                }
                if (v.size() > 0) ops.add(ContentProviderOperation.newUpdate(Data.CONTENT_URI)
                    .withSelection("${Data._ID} = ?", arrayOf(match.id.toString())).withValues(v).build())
            } else {
                val k = PhoneLabels.forNew(p.type, p.label)
                ops.add(ContentProviderOperation.newInsert(Data.CONTENT_URI).withValue(Data.RAW_CONTACT_ID, primary)
                    .withValue(Data.MIMETYPE, Phone.CONTENT_ITEM_TYPE).withValue(Phone.NUMBER, p.n).withValue(Phone.TYPE, k.type)
                    .withValue(Phone.LABEL, k.label).build())
            }
        }
        for (e in emails) {
            val match = existing.firstOrNull { it.mime == Email.CONTENT_ITEM_TYPE && it.id !in keep && it.value.equals(e, ignoreCase = true) }
            if (match != null) keep.add(match.id)
            else ops.add(ContentProviderOperation.newInsert(Data.CONTENT_URI).withValue(Data.RAW_CONTACT_ID, primary)
                .withValue(Data.MIMETYPE, Email.CONTENT_ITEM_TYPE).withValue(Email.ADDRESS, e).withValue(Email.TYPE, Email.TYPE_HOME).build())
        }
        // The same number or address kept in two accounts shows once on the iPhone: a copy whose value is still
        // wanted stays where it is (only values the user removed are deleted).
        val wantedPhones = phones.map { numberKey(it.n) }.filter { it.isNotEmpty() }.toSet()
        val wantedEmails = emails.map { it.lowercase() }.toSet()
        fun wanted(r: Row) = if (r.mime == Phone.CONTENT_ITEM_TYPE) numberKey(r.value) in wantedPhones else r.value.lowercase() in wantedEmails
        for (r in existing) if (r.id !in keep && !wanted(r)) ops.add(ContentProviderOperation.newDelete(Data.CONTENT_URI)
            .withSelection("${Data._ID} = ?", arrayOf(r.id.toString())).build())
        if (dryRun) return null
        cr.applyBatch(ContactsContract.AUTHORITY, ops)
        return null
    }

    /** Name lookup for a number (used for call.state). */
    fun nameFor(number: String): String? = try {
        val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(number))
        cr.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    } catch (t: Throwable) {
        null
    }

    companion object {
        const val TAG = "ymessage"
        private const val THUMB_PX = 96
        private const val FAVOURITE_PX = 480
    }
}
