package online.ymessage.ui

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.util.Base64
import android.view.View
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import online.ymessage.R
import online.ymessage.core.Contact
import online.ymessage.core.numberKey

/** The phone's contacts as the dialer pages need them: by number, the starred ones, and their photos decoded once. */
internal class DialerBook(val contacts: List<Contact>) {
    private val byNumber = HashMap<String, Contact>().apply {
        for (c in contacts) for (p in c.phones) numberKey(p.n).takeIf { it.isNotEmpty() }?.let { putIfAbsent(it, c) }
    }
    private val photos = HashMap<Long, Bitmap?>()
    val favourites = contacts.filter { it.starred }
    val entries = contacts.flatMap { c -> c.phones.map { DialMatch.Entry(c.name, it.n) } }

    fun forNumber(n: String): Contact? = numberKey(n).takeIf { it.isNotEmpty() }?.let(byNumber::get)

    fun photo(c: Contact): Bitmap? = photos.getOrPut(c.id) {
        c.photo?.let { runCatching { Base64.decode(it, Base64.DEFAULT).let { b -> BitmapFactory.decodeByteArray(b, 0, b.size) } }.getOrNull() }
    }
}

/** A contact's photo, or their initials on iOS's grey, in a circle or (for favourite cards) a rounded card. */
internal class AvatarView(context: Context, private val cornerDp: Float = ROUND, private val aspect: Float = 0f) : View(context) {
    private var photo: Bitmap? = null
    private var initials = ""
    private val clip = Path()
    private val box = RectF()
    private val target = RectF()
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val letters = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE; textAlign = Paint.Align.CENTER; typeface = Fonts.bold(context) }
    private val image = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    fun show(name: String, bitmap: Bitmap?) {
        photo = bitmap
        initials = name.split(' ').filter { it.isNotBlank() }.take(2).mapNotNull { w -> w.firstOrNull { it.isLetter() } }.joinToString("").uppercase()
        contentDescription = name
        invalidate()
    }

    /** With an aspect (width over height), the height follows the width the grid gives it, as iOS's favourite cards. */
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        if (aspect <= 0f) return super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        val w = MeasureSpec.getSize(widthMeasureSpec)
        setMeasuredDimension(w, (w / aspect).toInt())
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        box.set(0f, 0f, w.toFloat(), h.toFloat())
        val r = if (cornerDp == ROUND) minOf(w, h) / 2f else cornerDp * resources.displayMetrics.density
        clip.reset(); clip.addRoundRect(box, r, r, Path.Direction.CW)
        fill.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), TOP, BOTTOM, Shader.TileMode.CLAMP)
        letters.textSize = minOf(w, h) * if (cornerDp == ROUND) .4f else .3f
    }

    override fun onDraw(canvas: Canvas) {
        canvas.save(); canvas.clipPath(clip)
        val p = photo
        if (p != null) {
            val scale = maxOf(width / p.width.toFloat(), height / p.height.toFloat())
            val w = p.width * scale; val h = p.height * scale
            target.set((width - w) / 2, (height - h) / 2, (width + w) / 2, (height + h) / 2)
            canvas.drawBitmap(p, null, target, image)
        } else {
            canvas.drawRect(box, fill)
            if (initials.isNotEmpty()) canvas.drawText(initials, width / 2f, height / 2f - (letters.descent() + letters.ascent()) / 2, letters)
        }
        canvas.restore()
    }

    companion object {
        const val ROUND = -1f
        private const val TOP = 0xFFA5ABB6.toInt()
        private const val BOTTOM = 0xFF858A95.toInt()
    }
}

internal fun Context.dp(v: Int) = (v * resources.displayMetrics.density).toInt()

internal fun Context.label(t: CharSequence, size: Float, colorId: Int = R.color.text, bold: Boolean = false) = TextView(this).apply {
    text = t; textSize = size; setTextColor(getColor(colorId)); typeface = if (bold) Fonts.bold(context) else Fonts.regular(context)
    textAlignment = View.TEXT_ALIGNMENT_VIEW_START; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END
}

/** iOS's large title at the top of each page. */
internal fun Context.largeTitle(t: String) = label(t, 32f, bold = true).apply { setPadding(dp(4), dp(8), dp(4), dp(8)) }

/** The phone's own "new contact" form, the number filled in; the pages read the book again on return. */
internal fun Context.addContact(number: String) {
    val form = android.content.Intent(android.content.Intent.ACTION_INSERT, android.provider.ContactsContract.Contacts.CONTENT_URI)
    if (number.isNotEmpty()) form.putExtra(android.provider.ContactsContract.Intents.Insert.PHONE, number)
    runCatching { startActivity(form) }
        .onFailure { android.widget.Toast.makeText(this, getString(R.string.dial_failed, it.javaClass.simpleName), android.widget.Toast.LENGTH_LONG).show() }
}

internal fun Context.sectionTitle(t: String) = label(t, 21f, bold = true).apply { setPadding(dp(4), dp(18), dp(4), dp(6)) }

internal fun Context.icon(res: Int, colorId: Int, sizeDp: Int = 24) = ImageView(this).apply {
    setImageResource(res); imageTintList = ColorStateList.valueOf(getColor(colorId)); scaleType = ImageView.ScaleType.FIT_CENTER
    layoutParams = LinearLayout.LayoutParams(dp(sizeDp), dp(sizeDp))
}

/** The hairline between rows, starting where the row's text starts. */
internal fun Context.separator(startDp: Int) = View(this).apply {
    setBackgroundColor(getColor(R.color.line))
    layoutParams = LinearLayout.LayoutParams(-1, maxOf(1, dp(1) / 2)).apply { marginStart = dp(startDp) }
}

internal fun centered(v: TextView) = v.apply { gravity = android.view.Gravity.CENTER; textAlignment = View.TEXT_ALIGNMENT_CENTER }
