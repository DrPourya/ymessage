import XCTest

/// Contacts: the list, Favourites, a contact's page and its actions, the + menu, New contact, Edit contact.
/// Demo contacts: 0 Sara Ahmadi and 1 Daniel Brooks (favourites), 2 Nima, 3 Bank (blocked number), 50 Bank Mellat.
final class ContactsUITests: YMUITestCase {

    func testListAndFavourites() {
        launch()
        openTab("Calls")
        wait(element("favourite.0"), "no favourite cards above the calls")
        XCTAssertTrue(element("favourite.1").exists)
        XCTAssertFalse(element("favourite.2").exists, "a contact that is not starred is a favourite")
        openTab("Contacts")
        wait(element("contacts.list"))
        for id in [0, 1, 2, 3, 50] { wait(element("contact.\(id)"), "contact \(id) missing") }
    }

    func testOpenAContact() {
        launch()
        openTab("Contacts")
        tap(element("contact.2"))
        wait(element("contact.detail"), "a contact's page did not open")
        wait(text("Nima"))
        XCTAssertTrue(button("Message").exists)
        XCTAssertTrue(button("Call").exists)
        XCTAssertTrue(waitHittable(element("contact.star")).isEnabled)
        XCTAssertTrue(element("contact.edit").isEnabled)
        XCTAssertEqual(element("contact.star").label, "Add to Favourites")
        goBack()
        wait(element("contacts.list"))
    }

    /// Link › SIM for calls › Ask every time (#81): a contact's Call asks which SIM, by name, before the call starts;
    /// Cancel calls nobody.
    func testAskEveryTimeAsksForTheSimFirst() {
        launch(["-callSim", "ask"])
        openTab("Contacts")
        tap(element("contact.0"))
        wait(element("contact.detail"))
        tap(button("Call"))
        wait(text("Choose the SIM for this call."), "Ask every time did not ask")
        XCTAssertFalse(element("incall.end").exists, "the call started before a SIM was chosen")
        dismissDialog(button("SIM 2 · Work"))
        XCTAssertFalse(element("incall.end").waitForExistence(timeout: 1.5), "Cancel started the call")
        tap(button("Call"))
        tap(wait(button("SIM 2 · Work")))
        wait(element("incall.end"), "choosing a SIM did not start the call")
    }

    func testFavouriteInfoOpensTheContact() {
        launch()
        openTab("Calls")
        wait(element("favourite.0")).press(forDuration: 1)
        tap(button("Contact info"))
        wait(element("contact.detail"))
        wait(text("Sara Ahmadi"))
        XCTAssertEqual(element("contact.star").label, "Remove from Favourites")
    }

    func testMessageFromAContactOpensItsConversation() {
        launch()
        openTab("Contacts")
        tap(element("contact.0"))
        tap(button("Message"))
        wait(bubble(1), "Message on a contact did not open the conversation")
    }

    func testMessageFromAContactPrefillsTheRecipient() {
        launch()
        openTab("Contacts")
        tap(element("contact.60"))
        tap(button("Message"))
        wait(element("compose.recipient"), "Recipient was not prefilled")
        XCTAssertEqual(element("compose.recipient").label, "Zoe Quiet")
    }

    func testBlockOnAContactAsksFirst() {
        launch()
        openTab("Contacts")
        tap(element("contact.60"))
        tap(element("contact.block"))
        dismissDialog(button("Block Contact"))
        // The blocked demo number (Bank, 7000) offers Unblock instead.
        goBack()
        tap(element("contact.3"))
        wait(button("Unblock this Caller"))
    }

    func testSearchContacts() {
        launch()
        openTab("Contacts")
        wait(element("contacts.list")).swipeDown()   // the field is above the list until it is pulled down
        let field = wait(app.searchFields.firstMatch)
        tap(field)
        field.typeText("Dan")
        wait(element("contact.1"))
        XCTAssertFalse(element("contact.2").exists, "search shows a contact that does not match")
    }

    func testKeypadDeleteTapAndHold() {
        launch()
        openTab("Keypad")
        for key in ["1", "2", "3"] { tap(element("key.\(key)")) }
        let number = element("keypad.number")
        tap(element("keypad.delete"))
        XCTAssertTrue(number.label.contains("12") && !number.label.contains("123"), "one tap deletes one digit: \(number.label)")
        for key in ["3", "4", "5", "6", "7", "8"] { tap(element("key.\(key)")) }
        wait(element("keypad.addContact"), "no Add to Contacts for an unknown number")
        element("keypad.delete").press(forDuration: 3.5)
        XCTAssertFalse(element("keypad.delete").exists && element("keypad.delete").isHittable, "holding did not clear: \(number.label)")
    }

    func testDeleteAContact() {
        launch()
        openTab("Contacts")
        tap(element("contact.2"))
        wait(element("contact.detail"))
        for _ in 0..<4 where !element("contact.delete").isHittable { app.swipeUp() }
        tap(element("contact.delete"))
        tap(button("Delete Contact"))
        wait(element("contacts.list"), "the page stayed open after deleting")
        XCTAssertFalse(element("contact.2").exists, "the contact is still listed")
    }

    func testPlusMenuOffersNewContact() {
        launch()
        openTab("Contacts")
        tap(element("contacts.add"))
        XCTAssertFalse(button("Import from iPhone").exists, "Import from iPhone is back")
        tap(button("New contact"))
        wait(app.navigationBars["New contact"], "New contact did not open")
        let save = app.navigationBars["New contact"].buttons["Save"]
        XCTAssertFalse(save.isEnabled, "Save is on for an empty contact")
        let name = app.textFields["Name"]
        tap(name)
        name.typeText("Test Person")
        let phone = app.textFields["Phone"]
        tap(phone)
        phone.typeText("+10000000001")
        XCTAssertTrue(save.isEnabled, "Save is off with a name and a number")
        tap(app.navigationBars["New contact"].buttons["Cancel"])
        waitGone(app.navigationBars["New contact"])
    }

    func testEditContactSheet() {
        launch()
        openTab("Contacts")
        tap(element("contact.2"))
        tap(element("contact.edit"))
        wait(app.navigationBars["Edit contact"], "Edit did not open")
        XCTAssertEqual(app.textFields["Name"].value as? String, "Nima")
        tap(button("Add phone"))
        tap(button("Add email"))
        tap(app.navigationBars["Edit contact"].buttons["Cancel"])
        waitGone(app.navigationBars["Edit contact"])
    }

    func testAddIsOffWhenNotLinked() {
        launch(linked: false)
        openTab("Contacts")
        wait(element("contacts.list"))
        tap(element("contacts.add"))
        XCTAssertTrue(button("New contact").waitForExistence(timeout: 3), "New contact needs no Android phone: it is saved on the iPhone")
        XCTAssertFalse(button("Import from iPhone").isEnabled, "Import is on without the Android phone")
    }
}
