import Foundation
import YMCore

/// Contacts made after the first run go to the other side: this device's (iPhone or Mac) to the Android phone, the
/// Android phone's into this device's Contacts. A number seen once (`known`) is never copied again, so nothing loops or comes back.
enum ContactSync {
    struct Plan: Equatable {
        var toAndroid: [ImportContact] = []
        var toLocal: [Contact] = []
        var known: [String] = []
    }

    static func keys(_ phones: [Phone]) -> [String] { phones.map { PhoneNumber.matchKey($0.n) }.filter { !$0.isEmpty } }

    /// With no `known` yet (the first run) nothing is copied: what both already have is only recorded.
    static func plan(android: [Contact], local: [ImportContact], known: [String]?) -> Plan {
        var plan = Plan()
        let androidKeys = Set(android.flatMap { keys($0.phones) })
        let localKeys = Set(local.flatMap { keys($0.phones) })
        if var seen = known.map(Set.init) {
            func isNew(_ numbers: [String], missingFrom other: Set<String>) -> Bool {
                !numbers.isEmpty && numbers.allSatisfy { !seen.contains($0) && !other.contains($0) }
            }
            for c in local where isNew(keys(c.phones), missingFrom: androidKeys) {
                plan.toAndroid.append(c)
                seen.formUnion(keys(c.phones))
            }
            for c in android where isNew(keys(c.phones), missingFrom: localKeys) {
                plan.toLocal.append(c)
                seen.formUnion(keys(c.phones))
            }
        }
        plan.known = Set(known ?? []).union(androidKeys).union(localKeys).sorted()
        return plan
    }
}
