import XCTest
import YMCore
@testable import ymessage

final class CallGroupTests: XCTestCase {
    private let day: Int64 = 86_400_000
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    private func call(_ id: Int64, _ num: String, day d: Int64 = 10, type: Int = 1) -> CallEntry {
        CallEntry(id: id, num: num, date: d * day + id, dur: 0, type: type)
    }

    private func groupedIds(_ calls: [CallEntry]) -> [[Int64]] {
        CallGroup.grouped(calls, calendar: utc).map { $0.calls.map(\.id) }
    }

    func testOnlyNeighboursWithTheSameNumberJoin() {
        XCTAssertEqual(groupedIds([call(4, "1"), call(3, "1"), call(2, "2"), call(1, "1")]), [[4, 3], [2], [1]])
    }

    func testMissedAndAnsweredStayApart() {
        XCTAssertEqual(groupedIds([call(2, "1", type: 3), call(1, "1")]), [[2], [1]])
    }

    func testAnotherDayStartsANewGroup() {
        XCTAssertEqual(groupedIds([call(2, "1", day: 11), call(1, "1")]), [[2], [1]])
    }
}
