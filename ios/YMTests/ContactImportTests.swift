import Contacts
import XCTest
import YMCore
@testable import ymessage

/// iPhone contacts: which the Android phone lacks, and how the two lists are merged.
@MainActor
final class ContactImportTests: XCTestCase {
    var m: AppModel { AppModel.shared }

    override func setUp() async throws {
        await MainActor.run { AppModel.shared.resetForTests() }
    }

    private func contact(_ id: String, _ numbers: [String] = [], _ emails: [String] = []) -> ImportContact {
        ImportContact(id: id, name: id, phones: numbers.map { Phone(n: $0) }, emails: emails)
    }

    /// A number the Android phone already has, written another way, is a duplicate; so is a second copy in the import.
    func testDuplicatesAreSkipped() {
        let existing = [Contact(id: 1, name: "A", phones: [Phone(n: "+1 (000) 000-0001")], emails: ["a@example.com"])]
        let new = ContactImport.new([
            contact("known number", ["10000000001"]),
            contact("known e-mail, no number", [], ["A@example.com"]),
            contact("fresh", ["+10000000002"]),
            contact("same number again", ["+10000000002"]),
            contact("nothing to reach"),
            contact("new e-mail only", [], ["b@example.com"]),
        ], existing: existing)
        XCTAssertEqual(new.map(\.id), ["fresh", "new e-mail only"])
    }

    func testLabelsBecomeAndroidKinds() {
        XCTAssertEqual(ContactImport.phone(" +10000000001 ", label: CNLabelPhoneNumberiPhone), Phone(n: "+10000000001", type: "mobile"))
        XCTAssertEqual(ContactImport.phone("+10000000001", label: CNLabelWork).type, "work")
        XCTAssertEqual(ContactImport.phone("+10000000001", label: CNLabelPhoneNumberHomeFax), Phone(n: "+10000000001", type: "other"))
        XCTAssertEqual(ContactImport.phone("+10000000001", label: "Satellite"), Phone(n: "+10000000001", type: "other", label: "Satellite"))
        XCTAssertEqual(ContactImport.phone("+10000000001", label: nil).type, "other")
    }

    func testNameFallsBackToCompanyThenNumber() {
        let company = CNMutableContact()
        company.organizationName = "Test Co"
        XCTAssertEqual(ContactImport.contact(company).name, "Test Co")
        let unnamed = CNMutableContact()
        unnamed.phoneNumbers = [CNLabeledValue(label: CNLabelHome, value: CNPhoneNumber(stringValue: "+10000000003"))]
        XCTAssertEqual(ContactImport.contact(unnamed).name, "+10000000003")
    }

    /// On the Mac its own name and picture win; a nameless card and a contact only the phone has change nothing.
    func testMacNameAndPhotoWin() {
        let android = [Contact(id: 1, name: "Old", phones: [Phone(n: "09120000001")], photo: "phone"),
                       Contact(id: 2, name: "Kept", phones: [Phone(n: "09120000002")], photo: "phone"),
                       Contact(id: 3, name: "Alone", phones: [Phone(n: "09120000003")], photo: "phone")]
        let mac = [ImportContact(id: "a", name: "New", phones: [Phone(n: "+989120000001"), Phone(n: "+982100000009")], emails: ["n@example.com"], photo: "mac"),
                   ImportContact(id: "b", name: "+989120000002", phones: [Phone(n: "+989120000002")], emails: []),
                   ImportContact(id: "c", name: "Mac only", phones: [Phone(n: "+989120000004")], emails: [])]
        let book = ContactBook.mergedPreferringMac(android: android, mac: mac)
        XCTAssertEqual(book.map(\.name), ["Alone", "Kept", "Mac only", "New"])
        XCTAssertEqual(book.map(\.photo), ["phone", "phone", nil, "mac"])
        XCTAssertEqual(book.last?.phones.map(\.n), ["09120000001", "+982100000009"])
        XCTAssertEqual(book.last?.emails, ["n@example.com"])
    }

    /// Cards with a number in common are one entry, whatever their names.
    func testCardsSharingANumberMerge() {
        let android = [Contact(id: 1, name: "Ali", phones: [Phone(n: "09120000001")]),
                       Contact(id: 2, name: "Ali", phones: [Phone(n: "+989120000001"), Phone(n: "02100000009")], photo: "p", starred: true),
                       Contact(id: 3, name: "Sara", phones: [Phone(n: "02100000009")])]
        let book = ContactBook.mergedPreferringMac(android: android, mac: [])
        XCTAssertEqual(book.map(\.name), ["Ali"])
        XCTAssertEqual(book[0].phones.map(\.n), ["09120000001", "02100000009"])
        XCTAssertEqual(book[0].photo, "p")
        XCTAssertTrue(book[0].starred)
    }

    /// Several cards of one number: the sharpest picture is shown.
    func testSharpestPictureWins() {
        let android = [Contact(id: 1, name: "Younes", phones: [Phone(n: "09120000001")], photo: "phone")]
        let cards = [ImportContact(id: "a", name: "Younes", phones: [Phone(n: "+989120000001")], emails: [], photo: "small", photoPixels: 96),
                     ImportContact(id: "b", name: "Younes J", phones: [Phone(n: "+989120000001")], emails: [], photo: "large", photoPixels: 1000),
                     ImportContact(id: "c", name: "Younes K", phones: [Phone(n: "+989120000001")], emails: [])]
        XCTAssertEqual(ContactBook.merged(android: android, iPhone: cards).map(\.photo), ["large"])
    }
}
