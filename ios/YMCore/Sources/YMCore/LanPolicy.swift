import Foundation

/// Where the Android phone listens on the local network (`status.lan`).
public struct LanInfo: Codable, Equatable, Sendable {
    public var port: UInt16
    public var ips: [String]
    public init(port: UInt16, ips: [String]) { self.port = port; self.ips = ips }
}

/// Timing and choices of the Wi-Fi link (pure, for tests).
enum LanPolicy {
    static let serviceType = "_ymsg._tcp"
    static let downMessage = "lan.down"
    /// Leaving the foreground for less than this (Control Center, a banner) keeps the link.
    static let backgroundGrace: TimeInterval = 3

    static func pingEvery(callsUp: Bool, alwaysOn: Bool) -> TimeInterval {
        if callsUp { return 1 }
        return alwaysOn ? 20 : 5
    }

    /// During a call silence is noticed within 3 s; otherwise as late as the phone itself gives up.
    static func dead(silentFor: TimeInterval, every: TimeInterval, callsUp: Bool) -> Bool {
        silentFor > (callsUp ? 3 : 3 * every + 1)
    }

    static func retryDelay(afterFailures n: Int) -> TimeInterval {
        switch n {
        case ...1: return 5
        case 2: return 10
        default: return 30
        }
    }

    /// Hosts to dial, most likely first, without repeats. On the Android phone's hotspot the gateway is the phone.
    static func hosts(lastGood: String?, advertised: [String], gateways: [String]) -> [String] {
        var seen = Set<String>()
        return ([lastGood].compactMap { $0 } + advertised + gateways).filter { seen.insert($0).inserted }
    }
}
