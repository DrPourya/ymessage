package online.ymessage.ui

import online.ymessage.core.digitsOf
import online.ymessage.core.numberKey

/** The contacts whose number holds the digits typed on the dial pad, as a phone's own dialer shows them. */
internal object DialMatch {
    data class Entry(val name: String, val number: String)

    /** Best first: numbers that start with the digits, then numbers that hold them, each by name; one row per number. */
    fun find(typed: String, book: List<Entry>): List<Entry> {
        val q = digitsOf(typed)
        if (q.length < MIN_DIGITS) return emptyList()
        return book.mapNotNull { e -> variants(e.number).map { it.indexOf(q) }.filter { it >= 0 }.minOrNull()?.let { e to it } }
            .sortedWith(compareBy({ it.second != 0 }, { it.first.name }))
            .map { it.first }
            .distinctBy { it.name to numberKey(it.number) }
    }

    /** "+98 912…" is also tried as "0912…", so a number saved in international form matches what is typed at home. */
    private fun variants(number: String): List<String> {
        val d = digitsOf(number)
        val international = number.trimStart().startsWith("+") || d.startsWith("00")
        return if (international && d.length > NATIONAL) listOf(d, "0" + d.takeLast(NATIONAL)) else listOf(d)
    }

    private const val MIN_DIGITS = 2
    private const val NATIONAL = 10
}
