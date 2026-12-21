#if canImport(CoreBluetooth)
import Foundation
import Network

protocol LanLinkDelegate: AnyObject {
    /// `up` false: `reason` says why; the Bluetooth link takes over.
    func lanLink(_ lan: LanLink, changed up: Bool, reason: String)
    func lanLink(_ lan: LanLink, received channel: UInt8, payload: Data)
}

/// Keeps one Wi-Fi (or hotspot) session with the paired Android phone up whenever it is wanted and reachable: on a Mac
/// always, on an iPhone in the foreground and during calls. Everything runs on `queue`.
final class LanLink {
    weak var delegate: LanLinkDelegate?
    var log: (String) -> Void = { _ in }
    var isUp: Bool { current?.isEstablished == true }

    #if os(iOS)
    private let alwaysOn = false
    #else
    private let alwaysOn = true
    #endif

    private static let dialTimeout: TimeInterval = 4
    private static let infoKey = "lan.info", lastGoodKey = "lan.lastGood"

    private let queue: DispatchQueue
    private let store: IdentityStore
    private let defaults: UserDefaults
    private var monitor: NWPathMonitor?
    private var path: NWPath?
    private var browser: NWBrowser?
    private var discovered: [NWEndpoint] = []
    private var info: LanInfo?
    private var active = false
    private var callsUp = false
    private var dialing: [LanSession] = []
    private var current: LanSession?
    /// Endpoints that answered but failed the handshake or stayed silent: left out for a while. Not for good: the
    /// phone itself looks like that while its app restarts or it sleeps, and Wi-Fi must come back by itself.
    private var strangers: [NWEndpoint: Date] = [:]
    private static let strangerTimeout: TimeInterval = 60
    private var failures = 0
    private var retry: DispatchWorkItem?
    private var dialDeadline: DispatchWorkItem?
    private var leaving: DispatchWorkItem?
    private var pingTimer: DispatchSourceTimer?
    private var pingsAtThisRate = 0
    /// Why each address of the current dialling round failed, written once when the round ends (nothing else says why Wi-Fi is not up).
    private var roundFailures: [String] = []

    init(store: IdentityStore, queue: DispatchQueue, defaults: UserDefaults = .standard) {
        self.store = store
        self.queue = queue
        self.defaults = defaults
        info = defaults.data(forKey: Self.infoKey).flatMap { try? JSONDecoder().decode(LanInfo.self, from: $0) }
    }

    private var pingEvery: TimeInterval { LanPolicy.pingEvery(callsUp: callsUp, alwaysOn: alwaysOn) }
    /// Nothing is dialled before the phone has said it listens, so the Local Network question comes after pairing.
    private var wanted: Bool { info != nil && store.peerKey != nil && (alwaysOn || active || callsUp) }

    // MARK: what the link is told

    func learned(_ new: LanInfo) {
        guard new != info else { return }
        info = new
        defaults.set(try? JSONEncoder().encode(new), forKey: Self.infoKey)
        dialAtOnce()
    }

    func setActive(_ now: Bool) {
        leaving?.cancel(); leaving = nil
        if now {
            active = true
            if isUp { ping() } else { dialAtOnce() }
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.active = false
            self?.update()
        }
        leaving = item
        queue.asyncAfter(deadline: .now() + LanPolicy.backgroundGrace, execute: item)
    }

    func setCallsUp(_ up: Bool) {
        guard up != callsUp else { return }
        callsUp = up
        if isUp { startPinging() }
        if up, !isUp { dialAtOnce() } else { update() }
    }

    func start() { update() }

    /// Unpaired or pairing with another phone: forget where the old one was.
    func forget() {
        info = nil
        defaults.removeObject(forKey: Self.infoKey)
        defaults.removeObject(forKey: Self.lastGoodKey)
        update()
    }

    func sendControl(_ data: Data) { current?.sendControl(data) }
    func sendAudio(_ data: Data) { current?.sendAudio(data) }

    func ping() {
        let body = PingBody(ts: Int64(Date().timeIntervalSince1970 * 1000), every: Int(pingEvery * 1000))
        if let data = try? Control.encode(MsgType.ping, body) { sendControl(data) }
    }

    // MARK: dialling

    private func dialAtOnce() {
        failures = 0
        strangers.removeAll()
        retry?.cancel(); retry = nil
        update()
    }

    private func update() {
        guard wanted else { stop(); return }
        watchNetwork()
        if current == nil, dialing.isEmpty, retry == nil { dial() }
    }

    private func stop() {
        retry?.cancel(); retry = nil
        monitor?.cancel(); monitor = nil; path = nil
        stopBrowsing()
        stopDialing()
        drop("not needed")
    }

    private func watchNetwork() {
        guard monitor == nil else { return }
        // As in LanSession: with a VPN on, a path that only prohibits the tunnel is never satisfied on iOS.
        #if os(iOS)
        let m = NWPathMonitor(requiredInterfaceType: .wifi)
        #else
        let m = NWPathMonitor(prohibitedInterfaceTypes: [.cellular, .other])
        #endif
        m.pathUpdateHandler = { [weak self, weak m] new in
            guard let self, self.monitor === m else { return }
            self.path = new
            if self.isUp { self.ping() } else { self.stopDialing(); self.dialAtOnce() }
        }
        monitor = m
        m.start(queue: queue)
    }

    private func candidates() -> [NWEndpoint] {
        guard let info, let port = NWEndpoint.Port(rawValue: info.port) else { return [] }
        let gateways = (path?.gateways ?? []).compactMap { gateway -> String? in
            guard case .hostPort(let host, _) = gateway else { return nil }
            return host.plainAddress
        }
        let hosts = LanPolicy.hosts(lastGood: defaults.string(forKey: Self.lastGoodKey), advertised: info.ips, gateways: gateways)
        return (hosts.map { .hostPort(host: NWEndpoint.Host($0), port: port) } + discovered).filter { !isStranger($0) }
    }

    private func isStranger(_ endpoint: NWEndpoint) -> Bool {
        strangers[endpoint].map { Date().timeIntervalSince($0) < Self.strangerTimeout } ?? false
    }

    /// Dials every candidate at once; the first that answers gets the handshake.
    private func dial() {
        guard let peerKey = store.peerKey else { return }
        guard path?.status == .satisfied else {
            log("Wi-Fi not tried: no usable local network (\(path.map { "\($0.status), \($0.unsatisfiedReason)" } ?? "path unknown"))")
            return
        }
        browse()
        let endpoints = candidates()
        guard !endpoints.isEmpty else { log("Wi-Fi not tried: no address known"); scheduleRetry(); return }
        roundFailures = []
        log("Wi-Fi: dialling \(endpoints.count) address(es), phone says \(info?.ips.joined(separator: ",") ?? "-"), network gateways \((path?.gateways.count).map(String.init) ?? "-")")
        let key = store.staticKey()
        dialing = endpoints.map { LanSession(endpoint: $0, staticKey: key, peerKey: peerKey) }
        for s in dialing {
            s.onEvent = { [weak self, weak s] event in
                guard let self, let s else { return }
                self.handle(event, from: s)
            }
            s.start(on: queue)
        }
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, !self.isUp else { return }
            self.log("Wi-Fi: no session after \(Int(Self.dialTimeout)) s (\(self.roundFailures.joined(separator: "; ")))")
            if let silent = self.current { self.strangers[silent.endpoint] = Date() }
            self.stopDialing()
            self.scheduleRetry()
        }
        dialDeadline = deadline
        queue.asyncAfter(deadline: .now() + Self.dialTimeout, execute: deadline)
    }

    private func stopDialing() {
        dialDeadline?.cancel(); dialDeadline = nil
        dialing.forEach { $0.close() }
        dialing = []
        if !isUp { current?.close(); current = nil }
    }

    private func scheduleRetry() {
        guard retry == nil else { return }
        failures += 1
        let item = DispatchWorkItem { [weak self] in self?.retry = nil; self?.update() }
        retry = item
        queue.asyncAfter(deadline: .now() + LanPolicy.retryDelay(afterFailures: failures), execute: item)
    }

    private func handle(_ event: LanSession.Event, from s: LanSession) {
        switch event {
        case .reachable:
            guard current == nil else { return }
            current = s
            dialing.removeAll { $0 === s }
            dialing.forEach { $0.close() }
            dialing = []
            s.beginHandshake()
        case .established:
            established(s)
        case .record(let channel, let payload):
            delegate?.lanLink(self, received: channel, payload: payload)
        case .closed(let reason):
            closed(s, reason)
        }
    }

    private func established(_ s: LanSession) {
        dialDeadline?.cancel(); dialDeadline = nil
        stopBrowsing()
        failures = 0
        if let host = s.remoteHost { defaults.set(host, forKey: Self.lastGoodKey) }
        startPinging()
        delegate?.lanLink(self, changed: true, reason: "")
    }

    private func closed(_ s: LanSession, _ reason: String) {
        if !s.isEstablished && s !== current { roundFailures.append("\(s.endpoint): \(reason)") }
        dialing.removeAll { $0 === s }
        if s === current {
            let wasUp = pingTimer != nil
            current = nil
            if wasUp {
                ended(reason)
            } else {
                log("Wi-Fi handshake with \(s.endpoint) failed: \(reason)")
                strangers[s.endpoint] = Date()
            }
        }
        guard current == nil, dialing.isEmpty else { return }
        dialDeadline?.cancel(); dialDeadline = nil
        if wanted { scheduleRetry() }
    }

    private func drop(_ reason: String) {
        guard let s = current else { return }
        let wasUp = s.isEstablished
        s.close()
        current = nil
        if wasUp { ended(reason) }
    }

    private func ended(_ reason: String) {
        pingTimer?.cancel(); pingTimer = nil
        delegate?.lanLink(self, changed: false, reason: reason)
    }

    // MARK: keep-alive

    private func startPinging() {
        pingTimer?.cancel()
        pingsAtThisRate = 0
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: pingEvery)
        t.setEventHandler { [weak self] in self?.checkAndPing() }
        pingTimer = t
        t.resume()
    }

    private func checkAndPing() {
        guard let s = current else { return }
        let silent = Date().timeIntervalSince(s.lastReceivedAt)
        // A rhythm that just got faster is judged only after the phone had a chance to answer it.
        if pingsAtThisRate >= 3 || !callsUp, LanPolicy.dead(silentFor: silent, every: pingEvery, callsUp: callsUp) {
            drop("silent for \(Int(silent)) s")
            dialAtOnce()
            return
        }
        pingsAtThisRate += 1
        ping()
    }

    // MARK: Bonjour

    private func browse() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: LanPolicy.serviceType, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self, weak b] results, _ in
            guard let self, self.browser === b else { return }
            self.discovered = results.map(\.endpoint)
        }
        browser = b
        b.start(queue: queue)
    }

    private func stopBrowsing() {
        browser?.cancel(); browser = nil
        discovered = []
    }
}
#endif
