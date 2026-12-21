import XCTest
@testable import YMCore

final class LanPolicyTests: XCTestCase {
    func testPingRhythm() {
        XCTAssertEqual(LanPolicy.pingEvery(callsUp: true, alwaysOn: true), 1)
        XCTAssertEqual(LanPolicy.pingEvery(callsUp: false, alwaysOn: false), 5)
        XCTAssertEqual(LanPolicy.pingEvery(callsUp: false, alwaysOn: true), 20)
    }

    func testSilenceEndsACallLinkSoonerThanAnIdleOne() {
        XCTAssertTrue(LanPolicy.dead(silentFor: 3.5, every: 1, callsUp: true))
        XCTAssertFalse(LanPolicy.dead(silentFor: 15, every: 5, callsUp: false))
        XCTAssertTrue(LanPolicy.dead(silentFor: 17, every: 5, callsUp: false))
    }

    func testRetriesBackOff() {
        XCTAssertEqual([1, 2, 3, 9].map(LanPolicy.retryDelay(afterFailures:)), [5, 10, 30, 30])
    }

    func testHostsStartWithTheLastGoodOneAndDoNotRepeat() {
        XCTAssertEqual(LanPolicy.hosts(lastGood: "10.0.0.2", advertised: ["10.0.0.3", "10.0.0.2"], gateways: ["10.0.0.1", "10.0.0.3"]),
                       ["10.0.0.2", "10.0.0.3", "10.0.0.1"])
    }

    func testPingWithoutARhythmLeavesTheFieldOut() throws {
        XCTAssertEqual(String(data: try JSONEncoder().encode(PingBody(ts: 1)), encoding: .utf8), #"{"ts":1}"#)
    }
}
