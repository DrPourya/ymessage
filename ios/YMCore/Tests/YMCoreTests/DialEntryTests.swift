import XCTest
@testable import YMCore

final class DialEntryTests: XCTestCase {
    func testEditsAtTheCaret() {
        var e = DialEntry("0912 345")
        e.moveCursor(to: 4)
        e.insert("9")
        XCTAssertEqual(e.text, "09129345")
        e.deleteBackward()
        e.deleteBackward()
        XCTAssertEqual(e.text, "091345")
        XCTAssertEqual(e.cursor, 3)
    }

    func testKeepsOnlyDialableCharacters() {
        XCTAssertEqual(DialEntry("+۹۸ (912) *1#").text, "+98912*1#")
    }
}
