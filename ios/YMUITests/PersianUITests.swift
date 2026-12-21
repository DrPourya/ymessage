import XCTest

/// Persian (right to left): every screen opens, a conversation opens, the call screen shows, nothing crashes. Elements
/// are found by identifier, tab-bar buttons by position, since the labels are Persian here.
final class PersianUITests: YMUITestCase {

    /// What each tab shows first (the tab bar's order may be mirrored, so any button may open any of these).
    private let tabScreens = ["recents.list", "contacts.list", "key.1", "search.list"]

    func testEveryTabOpens() {
        launch(persian: true)
        openSection("section.phone", showing: "recents.edit")
        let tabs = app.tabBars.firstMatch.buttons
        wait(tabs.element(boundBy: 3))
        XCTAssertEqual(tabs.count, 4)
        var opened = Set<String>()
        for i in 0..<4 {
            tap(tabs.element(boundBy: i))
            let shown = tabScreens.first { element($0).waitForExistence(timeout: 3) && element($0).isHittable }
            XCTAssertNotNil(shown, "tab \(i) shows none of the tab screens")
            if let shown { opened.insert(shown) }
        }
        XCTAssertEqual(opened, Set(tabScreens), "not every tab opened its screen")
        XCTAssertFalse(app.tabBars.buttons["Keypad"].exists, "the tab bar is not translated")
        openTab("Messages")
        wait(element("messages.list"))
        openTab("Link")
        wait(element("link.peer"))
    }

    func testConversationOpensRightToLeft() {
        launch(["-YMDemoMessages"], persian: true)
        wait(conversation(1))
        // Right to left: the toolbar's leading Edit button sits on the right.
        let edit = wait(element("messages.edit"))
        XCTAssertGreaterThan(edit.frame.midX, app.windows.firstMatch.frame.midX, "Edit is not on the right: not right to left")
        tap(conversation(1))
        wait(bubble(1), "a conversation did not open in Persian")
        // An incoming bubble starts on the right in right to left, an outgoing one on the left.
        let incoming = bubble(1).frame, outgoing = bubble(2).frame
        XCTAssertGreaterThan(incoming.midX, outgoing.midX, "bubbles are not mirrored")
        goBack()
        wait(conversation(2))
    }

    func testRichTextThreadOpens() {
        launch(["-YMDemoRich"], persian: true)
        wait(bubble(16), "the Persian rich-text conversation did not open")
    }

    func testCallScreenAndLinkTab() {
        launch(["-YMDemoCall"], persian: true)
        wait(element("incall.end"))
        tap(element("incall.end"))
        waitGone(element("incall.end"))
        launch(["-YMDemoReport"], persian: true)
        wait(element("report.text"), "the problem report did not build in Persian")
    }
}
