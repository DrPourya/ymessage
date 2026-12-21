package online.ymessage.ui

import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.ScrollView
import android.widget.TextView
import online.ymessage.R
import online.ymessage.core.Contact
import online.ymessage.core.digitsOf
import java.text.Collator

/** iOS's Contacts page: the large title, a rounded search field, and everyone under their first letter. */
internal class DialerContacts(private val host: DialerActivity) : LinearLayout(host) {
    private sealed class Item {
        class Letter(val letter: String) : Item()
        class Person(val contact: Contact, val last: Boolean) : Item()
    }

    private var items: List<Item> = emptyList()
    private val adapter = Rows()
    private val search = EditText(host)
    private val empty = centered(host.label(host.getString(R.string.contacts_empty), 17f, R.color.muted))
    private val listView = ListView(host)

    init {
        orientation = VERTICAL
        val top = LinearLayout(host).apply { orientation = VERTICAL; setPadding(host.dp(16), 0, host.dp(16), host.dp(8)) }
        top.addView(LinearLayout(host).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(host.largeTitle(host.getString(R.string.tab_contacts)), LayoutParams(0, -2, 1f))
            addView(host.icon(R.drawable.ic_ui_plus, R.color.ios_blue, 28).apply {
                contentDescription = host.getString(R.string.dialer_add_contact); pressable()
                setOnClickListener { host.addContact("") }
            })
        })
        top.addView(searchField())
        addView(top)
        addView(empty, LayoutParams(-1, -2).apply { topMargin = host.dp(48) })
        addView(listView.apply {
            adapter = this@DialerContacts.adapter; divider = null; selector = android.graphics.drawable.ColorDrawable(0)
            isVerticalScrollBarEnabled = false; clipToPadding = false
            setOnItemClickListener { _, _, pos, _ -> (items[pos] as? Item.Person)?.let { host.openContact(it.contact) } }
        }, LayoutParams(-1, 0, 1f))
    }

    fun inset(top: Int, bottom: Int) {
        setPadding(0, top, 0, 0)
        listView.setPadding(0, 0, 0, bottom)
    }

    fun bookChanged() = filter(search.text.toString())

    private fun searchField() = LinearLayout(host).apply {
        orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(host.dp(10), 0, host.dp(10), 0)
        background = GradientDrawable().apply { cornerRadius = host.dp(12).toFloat(); setColor(host.getColor(R.color.ios_fill)) }
        addView(host.icon(R.drawable.ic_ui_search, R.color.muted, 18).apply { (layoutParams as LayoutParams).marginEnd = host.dp(6) })
        addView(search.apply {
            hint = host.getString(R.string.contacts_search); textSize = 17f; typeface = Fonts.regular(host); background = null; maxLines = 1
            setTextColor(host.getColor(R.color.text)); setHintTextColor(host.getColor(R.color.muted)); setPadding(0, 0, 0, 0)
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            imeOptions = android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
                override fun afterTextChanged(s: Editable) = filter(s.toString())
            })
        }, LayoutParams(0, host.dp(40), 1f))
    }

    /** By name, or by digits anywhere in one of the numbers; sorted the way the phone's language sorts names. */
    private fun filter(query: String) {
        val q = query.trim().lowercase()
        val digits = digitsOf(q)
        val collator = Collator.getInstance()
        val shown = host.book.contacts
            .filter { c -> q.isEmpty() || c.name.lowercase().contains(q) || (digits.length >= 2 && c.phones.any { digitsOf(it.n).contains(digits) }) }
            .sortedWith { a, b -> collator.compare(a.name, b.name) }
        val out = ArrayList<Item>()
        for ((letter, group) in shown.groupBy { letterOf(it.name) }) {
            out += Item.Letter(letter)
            group.forEachIndexed { i, c -> out += Item.Person(c, i == group.lastIndex) }
        }
        items = out
        empty.visibility = if (out.isEmpty()) View.VISIBLE else View.GONE
        adapter.notifyDataSetChanged()
    }

    private fun letterOf(name: String) = name.firstOrNull()?.takeIf { it.isLetter() }?.uppercase() ?: "#"

    private inner class Rows : BaseAdapter() {
        override fun getCount() = items.size
        override fun getItem(position: Int) = items[position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getViewTypeCount() = 2
        override fun getItemViewType(position: Int) = if (items[position] is Item.Letter) 0 else 1
        override fun isEnabled(position: Int) = items[position] is Item.Person

        override fun getView(position: Int, convertView: View?, parent: ViewGroup): View = when (val item = items[position]) {
            is Item.Letter -> ((convertView as? TextView) ?: host.label("", 13f, R.color.muted, bold = true).apply {
                setPadding(host.dp(20), host.dp(14), host.dp(20), host.dp(4))
            }).apply { text = item.letter }
            is Item.Person -> ((convertView as? LinearLayout) ?: personRow()).apply {
                (getChildAt(0) as TextView).text = item.contact.name
                getChildAt(1).visibility = if (item.last) View.INVISIBLE else View.VISIBLE
            }
        }

        private fun personRow() = LinearLayout(host).apply {
            orientation = VERTICAL; setPadding(host.dp(20), 0, 0, 0)
            addView(host.label("", 17f).apply { gravity = Gravity.CENTER_VERTICAL or Gravity.START; minHeight = host.dp(44) }, LayoutParams(-1, -2))
            addView(host.separator(0))
        }
    }
}

/** One contact, as iOS opens it: the photo and name, a Call button, the numbers to call, and the favourite switch. */
internal class ContactCard(private val host: DialerActivity, private val c: Contact) : ScrollView(host) {
    init {
        setBackgroundColor(host.getColor(R.color.background)); isFillViewport = true; isVerticalScrollBarEnabled = false; clipToPadding = false
        isClickable = true
        val body = LinearLayout(host).apply { orientation = LinearLayout.VERTICAL; setPadding(host.dp(16), 0, host.dp(16), 0) }
        body.addView(back(), LinearLayout.LayoutParams(host.dp(44), host.dp(44)).apply { topMargin = host.dp(4) })
        body.addView(AvatarView(host).apply { show(c.name, host.book.photo(c)) },
            LinearLayout.LayoutParams(host.dp(108), host.dp(108)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = host.dp(4) })
        body.addView(centered(host.label(c.name, 28f).apply { maxLines = 2 }), LinearLayout.LayoutParams(-1, -2).apply { topMargin = host.dp(10) })
        c.phones.firstOrNull()?.let { first -> body.addView(callButton { host.place(first.n, null) },
            LinearLayout.LayoutParams(host.dp(112), host.dp(64)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = host.dp(16) }) }
        if (c.phones.isNotEmpty()) body.addView(group().apply {
            c.phones.forEachIndexed { i, p ->
                if (i > 0) addView(host.separator(16))
                addView(LinearLayout(host).apply {
                    orientation = LinearLayout.VERTICAL; setPadding(host.dp(16), host.dp(10), host.dp(16), host.dp(10)); pressable(Press.ROW)
                    addView(host.label(p.label ?: p.type, 14f))
                    addView(host.label("⁦${p.n}⁩", 17f, R.color.ios_blue))
                    setOnClickListener { host.place(p.n, null) }
                })
            }
        }, groupParams())
        if (c.id < 0) body.addView(group().apply {
            addView(host.label(host.getString(R.string.dialer_add_contact), 17f, R.color.ios_blue).apply {
                setPadding(host.dp(16), 0, host.dp(16), 0); gravity = Gravity.CENTER_VERTICAL or Gravity.START; minHeight = host.dp(48); pressable(Press.ROW)
                setOnClickListener { host.addContact(c.name); host.closeContact() }
            })
        }, groupParams())
        if (c.id >= 0) body.addView(group().apply {
            addView(host.label(host.getString(if (c.starred) R.string.fav_remove else R.string.fav_add), 17f, R.color.ios_blue).apply {
                setPadding(host.dp(16), 0, host.dp(16), 0); gravity = Gravity.CENTER_VERTICAL or Gravity.START; minHeight = host.dp(48); pressable(Press.ROW)
                setOnClickListener { host.setFavourite(c, !c.starred); host.closeContact() }
            })
        }, groupParams())
        if (c.id >= 0) body.addView(group().apply {
            addView(host.label(host.getString(R.string.contact_delete), 17f, R.color.ios_red).apply {
                setPadding(host.dp(16), 0, host.dp(16), 0); gravity = Gravity.CENTER_VERTICAL or Gravity.START; minHeight = host.dp(48); pressable(Press.ROW)
                setOnClickListener { host.confirmDelete(c) }
            })
        }, groupParams())
        addView(body)
    }

    fun inset(top: Int, bottom: Int) = setPadding(0, top, 0, bottom)

    /** iOS 26's back button: an arrow in a round glass button. */
    private fun back() = Glass.pane(host, this, 22f, press = true).apply {
        Glass.lift(this, 22f)
        addView(host.icon(R.drawable.ic_ui_arrow_back, R.color.text, 22),
            FrameLayout.LayoutParams(host.dp(22), host.dp(22), Gravity.CENTER))
        contentDescription = host.getString(R.string.ui_back)
        setOnClickListener { host.closeContact() }
    }

    /** The icon over its word, both centred: a full-width label keeps an RTL word from being measured short and cut. */
    private fun callButton(onClick: () -> Unit) = Glass.pane(host, this, 18f, tint = host.getColor(R.color.ios_card), press = true).apply {
        addView(LinearLayout(host).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER
            addView(host.icon(R.drawable.ic_ui_call, R.color.ios_blue, 22))
            addView(centered(host.label(host.getString(R.string.dial), 12f, R.color.ios_blue)), LinearLayout.LayoutParams(-1, -2).apply { topMargin = host.dp(2) })
        }, FrameLayout.LayoutParams(-1, -1))
        contentDescription = host.getString(R.string.dial)
        setOnClickListener { onClick() }
    }

    private fun group() = LinearLayout(host).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadius = host.dp(12).toFloat(); setColor(host.getColor(R.color.ios_card)) }
        clipToOutline = true
    }

    private fun groupParams() = LinearLayout.LayoutParams(-1, -2).apply { topMargin = host.dp(20) }
}
