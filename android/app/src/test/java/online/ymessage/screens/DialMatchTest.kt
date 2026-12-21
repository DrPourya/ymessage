package online.ymessage.screens

import online.ymessage.ui.DialMatch
import online.ymessage.ui.DialMatch.Entry
import org.junit.Assert.assertEquals
import org.junit.Test

class DialMatchTest {
    private val book = listOf(
        Entry("Sara", "+98 912 345 6789"),
        Entry("Ali", "0935 111 2233"),
        Entry("Bob", "021-8834-5000"),
    )

    private fun names(typed: String, list: List<Entry> = book) = DialMatch.find(typed, list).map { it.name }

    @Test fun anInternationalNumberMatchesWhatIsTypedAtHome() = assertEquals(listOf("Sara"), names("09123"))

    @Test fun numbersThatStartWithTheDigitsComeFirst() = assertEquals(listOf("Dan", "Bob"), names("88", book + Entry("Dan", "8899")))

    @Test fun startsAreSortedByName() = assertEquals(listOf("Ali", "Sara"), names("09"))

    @Test fun digitsInTheMiddleOfANumberMatch() = assertEquals(listOf("Bob"), names("8834"))

    @Test fun persianDigitsMatch() = assertEquals(listOf("Ali"), names("۰۹۳۵"))

    @Test fun oneDigitShowsNothing() = assertEquals(emptyList<String>(), names("0"))

    @Test fun theSameNumberTwiceIsOneRow() = assertEquals(1, DialMatch.find("0935", book + Entry("Ali", "+98 935 111 2233")).size)
}
