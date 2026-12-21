#if canImport(CoreBluetooth)
import CryptoKit
import Foundation
import Network

/// One TCP connection to the Android phone with its own handshake and keys. Never pairs: only a phone paired over
/// Bluetooth is accepted. All work happens on the queue given to `start`.
final class LanSession {
    enum Event {
        /// The TCP connection is open; the handshake waits for `beginHandshake`.
        case reachable
        case established
        case record(channel: UInt8, payload: Data)
        case closed(String)
    }

    /// Bytes not yet taken by the network stack above which audio is dropped instead of sent late.
    private static let audioBacklogLimit = 4096

    let endpoint: NWEndpoint
    private(set) var isEstablished = false
    private(set) var lastReceivedAt = Date()
    var onEvent: (Event) -> Void = { _ in }

    private let connection: NWConnection
    private let handshake: CentralHandshake
    private var session: SecureSession?
    private var reader = RecordReader()
    private var bytesInFlight = 0
    private var closed = false

    init(endpoint: NWEndpoint, staticKey: YMPrivateKey, peerKey: Data) {
        self.endpoint = endpoint
        handshake = CentralHandshake(staticKey: staticKey, peerStatic: peerKey, token: nil)
        connection = NWConnection(to: endpoint, using: Self.parameters())
    }

    /// Local network only: never mobile data, a VPN tunnel or a proxy. On iOS Wi-Fi is asked for by name: with a VPN on,
    /// prohibiting the tunnel leaves no usable path at all, although the Wi-Fi is there.
    private static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let p = NWParameters(tls: nil, tcp: tcp)
        #if os(iOS)
        p.requiredInterfaceType = .wifi
        #else
        p.prohibitedInterfaceTypes = [.cellular, .other]
        #endif
        p.preferNoProxies = true
        p.serviceClass = .interactiveVoice
        return p
    }

    /// The address that answered, to dial it first next time.
    var remoteHost: String? {
        guard case .hostPort(let host, _)? = connection.currentPath?.remoteEndpoint else { return nil }
        return host.plainAddress
    }

    func start(on queue: DispatchQueue) {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready: self.onEvent(.reachable)
            case .failed(let error), .waiting(let error): self.finish("\(error)")
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func beginHandshake() {
        write(handshake.hello())
        receive()
    }

    func sendControl(_ data: Data) { send(channel: Proto.channelControl, data) }

    func sendAudio(_ data: Data) {
        guard bytesInFlight <= Self.audioBacklogLimit else { return }
        send(channel: Proto.channelAudio, data)
    }

    /// Closes without an event: the owner decided it.
    func close() {
        closed = true
        isEstablished = false
        connection.cancel()
    }

    private func finish(_ reason: String) {
        guard !closed else { return }
        close()
        onEvent(.closed(reason))
    }

    private func send(channel: UInt8, _ data: Data) {
        guard isEstablished, let record = try? session?.seal(channel: channel, data) else { return }
        write(record)
    }

    private func write(_ record: Record) {
        let bytes = record.encoded()
        bytesInFlight += bytes.count
        connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.bytesInFlight -= bytes.count
            if let error { self.finish("send: \(error)") }
        })
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let data { self.take(data) }
            if let error { self.finish("receive: \(error)"); return }
            if isComplete { self.finish("closed by the Android phone"); return }
            if !self.closed { self.receive() }
        }
    }

    private func take(_ data: Data) {
        lastReceivedAt = Date()
        reader.append(data)
        do {
            while !closed, let record = try reader.next() { try handle(record) }
        } catch {
            finish("protocol error: \(error)")
        }
    }

    private func handle(_ record: Record) throws {
        guard let session else {
            let (opened, fin) = try handshake.receive(record)
            self.session = opened
            write(fin)
            return
        }
        guard isEstablished else {
            guard let keys = handshake.keys else { throw HandshakeError.unexpectedRecord }
            try CentralHandshake.verifyFinish(session, keys: keys, record: record)
            isEstablished = true
            onEvent(.established)
            return
        }
        let (channel, payload) = try session.open(record)
        onEvent(.record(channel: channel, payload: payload))
    }
}

extension NWEndpoint.Host {
    /// The IPv4 address without an interface suffix ("%en0"); nil for names and IPv6.
    var plainAddress: String? {
        guard case .ipv4(let address) = self else { return nil }
        return address.rawValue.map(String.init).joined(separator: ".")
    }
}
#endif
