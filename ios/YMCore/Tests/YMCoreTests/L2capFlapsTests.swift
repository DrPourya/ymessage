import Foundation
import Testing
@testable import YMCore

@Test func l2capIsAvoidedOnlyAfterThreeShortSessions() {
    var flaps = L2capFlaps()
    let now = Date()
    flaps.ended(after: 0, now: now); flaps.ended(after: 1, now: now)
    #expect(!flaps.avoid(now: now))
    flaps.ended(after: 0, now: now)
    #expect(flaps.avoid(now: now))
    #expect(!flaps.avoid(now: now.addingTimeInterval(301)))
    flaps.ended(after: 60, now: now)
    #expect(!flaps.avoid(now: now))
}
