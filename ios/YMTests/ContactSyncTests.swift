import YMCore
import XCTest
@testable import ymessage

final class ContactSyncTests: XCTestCase {
    private func own(_ number: String) -> ImportContact { ImportContact(id: number, name: number, phones: [Phone(n: number)], emails: []) }
    private func android(_ id: Int64, _ number: String) -> Contact { Contact(id: id, name: number, phones: [Phone(n: number)], emails: []) }

    func testFirstRunOnlyRecords() {
        let plan = ContactSync.plan(android: [android(1, "+10000000001")], local: [own("+10000000002")], known: nil)
        XCTAssertTrue(plan.toAndroid.isEmpty && plan.toLocal.isEmpty)
        XCTAssertEqual(plan.known.count, 2)
    }

    func testNewContactsCrossOnce() {
        let androidList = [android(1, "+10000000001")], iPhoneList = [own("+10000000002")]
        let plan = ContactSync.plan(android: androidList, local: iPhoneList, known: [])
        XCTAssertEqual(plan.toAndroid.map(\.id), ["+10000000002"])
        XCTAssertEqual(plan.toLocal.map(\.id), [1])
        let again = ContactSync.plan(android: androidList, local: iPhoneList, known: plan.known)
        XCTAssertTrue(again.toAndroid.isEmpty && again.toLocal.isEmpty)
    }
}
