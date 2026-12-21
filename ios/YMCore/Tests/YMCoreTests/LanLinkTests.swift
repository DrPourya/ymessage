#if canImport(CoreBluetooth) && os(macOS)
import CryptoKit
import Network
import XCTest
@testable import YMCore

/// The Wi-Fi link against a phone made of a TCP listener on this machine.
final class LanLinkTests: XCTestCase {
    private final class Store: IdentityStore {
        let key = P256.KeyAgreement.PrivateKey()
        var peerKey: Data?
        var peerName: String?
        var peripheralID: UUID?
        func staticKey() -> P256.KeyAgreement.PrivateKey { key }
    }

    private final class Phone {
        let key = P256.KeyAgreement.PrivateKey()
        let listener: NWListener
        let queue: DispatchQueue
        let pairedKey: Data
        var onControl: (MessageHeader) -> Void = { _ in }
        private var connection: NWConnection?
        private var reader = RecordReader()
        private var handshake: PeripheralHandshake?
        private var session: SecureSession?

        init(queue: DispatchQueue, pairedKey: Data) throws {
            self.pairedKey = pairedKey
            self.queue = queue
            listener = try NWListener(using: .tcp)
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        }

        func hangUp() { connection?.cancel() }

        private func accept(_ c: NWConnection) {
            connection = c
            reader = RecordReader()
            session = nil
            handshake = PeripheralHandshake(staticKey: key)
            c.start(queue: queue)
            receive(c)
        }

        private func receive(_ c: NWConnection) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
                guard let self, let data, self.connection === c else { return }
                self.reader.append(data)
                while let r = try? self.reader.next() { try? self.handle(r, c) }
                if !done, error == nil { self.receive(c) }
            }
        }

        private func handle(_ r: Record, _ c: NWConnection) throws {
            guard let session else {
                guard let handshake else { return }
                if handshake.hello == nil {
                    c.send(content: try handshake.receiveHello(r, paired: pairedKey, token: nil).encoded(), completion: .idempotent)
                } else {
                    let (opened, fin) = try handshake.receiveFinish(r)
                    self.session = opened
                    c.send(content: fin.encoded(), completion: .idempotent)
                }
                return
            }
            onControl(try Control.header(try session.open(r).1))
        }
    }

    private final class Recorder: LanLinkDelegate {
        var onChange: (Bool) -> Void = { _ in }
        func lanLink(_ lan: LanLink, changed up: Bool, reason: String) { onChange(up) }
        func lanLink(_ lan: LanLink, received channel: UInt8, payload: Data) {}
    }

    private let queue = DispatchQueue(label: "lan.test")
    private let suite = "LanLinkTests"
    override func tearDown() { UserDefaults().removePersistentDomain(forName: suite) }

    func testConnectsPingsAndComesBackAfterTheConnectionDrops() throws {
        let store = Store()
        let phone = try Phone(queue: queue, pairedKey: store.key.publicKey.x963Representation)
        store.peerKey = phone.key.publicKey.x963Representation
        let listening = expectation(description: "listening")
        phone.listener.stateUpdateHandler = { if case .ready = $0 { listening.fulfill() } }
        phone.listener.start(queue: queue)
        wait(for: [listening], timeout: 5)

        let lan = LanLink(store: store, queue: queue, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let recorder = Recorder()
        lan.delegate = recorder
        let up = expectation(description: "up"), down = expectation(description: "down"), upAgain = expectation(description: "up again")
        let pinged = expectation(description: "ping")
        pinged.assertForOverFulfill = false
        var changes: [Bool] = []
        recorder.onChange = { isUp in
            changes.append(isUp)
            switch changes.count {
            case 1: up.fulfill()
            case 2: down.fulfill()
            case 3: upAgain.fulfill()
            default: break
            }
        }
        phone.onControl = { if $0.t == MsgType.ping { pinged.fulfill() } }
        let port = try XCTUnwrap(phone.listener.port).rawValue
        queue.async { lan.learned(LanInfo(port: port, ips: ["127.0.0.1"])) }
        wait(for: [up, pinged], timeout: 10)
        queue.async { phone.hangUp() }
        wait(for: [down, upAgain], timeout: 15)
        queue.sync {
            XCTAssertEqual(changes, [true, false, true])
            lan.forget()
            XCTAssertFalse(lan.isUp)
        }
        phone.listener.cancel()
    }
}
#endif
