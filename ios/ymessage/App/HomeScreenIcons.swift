import Foundation
import Network
import UIKit

/// The two extra Home Screen icons. iOS lets no app add icons by itself, so they come as a configuration profile with
/// two web clips (`ymessage://open/phone`, `ymessage://open/messages`), which Safari fetches from this iPhone itself.
enum HomeScreenIcon: String, CaseIterable {
    case phone, messages

    var title: String {
        switch self {
        case .phone: String(localized: "Phone calls")
        case .messages: String(localized: "Messages")
        }
    }

    var tab: Router.Tab {
        switch self {
        case .phone: .recents
        case .messages: .messages
        }
    }

    private var link: String { "ymessage://open/\(rawValue)" }

    /// The icon a `ymessage://open/…` link belongs to.
    static func from(_ url: URL) -> HomeScreenIcon? {
        guard url.scheme?.lowercased() == "ymessage", url.host == "open" else { return nil }
        return HomeScreenIcon(rawValue: url.lastPathComponent)
    }

    /// The profile's identifiers are fixed: installing it again replaces the icons instead of adding more.
    @MainActor static func profile() throws -> Data {
        let base = (Bundle.main.bundleIdentifier ?? "online.ymessage") + ".icons"
        let clips: [[String: Any]] = allCases.map { icon in
            [
                "PayloadType": "com.apple.webClip.managed",
                "PayloadVersion": 1,
                "PayloadIdentifier": "\(base).\(icon.rawValue)",
                "PayloadUUID": icon.payloadUUID,
                "PayloadDisplayName": icon.title,
                "Label": icon.title,
                "URL": icon.link,
                "Icon": icon.artwork(),
                "IsRemovable": true,
                "FullScreen": true,
                "Precomposed": true,
            ]
        }
        let root: [String: Any] = [
            "PayloadType": "Configuration",
            "PayloadVersion": 1,
            "PayloadIdentifier": base,
            "PayloadUUID": "6E1B7A52-0D0C-4C55-9B0E-3B1C5A7F1001",
            "PayloadDisplayName": String(localized: "Phone and Messages icons"),
            "PayloadDescription": String(localized: "Adds two icons to the Home Screen that open the calls and the messages of this app. It changes no setting."),
            "PayloadContent": clips,
        ]
        return try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
    }

    private var payloadUUID: String {
        switch self {
        case .phone: "6E1B7A52-0D0C-4C55-9B0E-3B1C5A7F1002"
        case .messages: "6E1B7A52-0D0C-4C55-9B0E-3B1C5A7F1003"
        }
    }

    @MainActor private func artwork() -> Data {
        let side: CGFloat = 180
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            UIColor.systemGreen.setFill()
            context.fill(bounds)
            UIColor.white.set()
            switch self {
            case .phone: Self.drawHandset(side: side)
            case .messages: Self.drawBubble(side: side)
            }
        }
    }

    private static func drawBubble(side: CGFloat) {
        UIBezierPath(ovalIn: CGRect(x: side * 0.17, y: side * 0.2, width: side * 0.66, height: side * 0.54)).fill()
        let tail = UIBezierPath()
        tail.move(to: CGPoint(x: side * 0.3, y: side * 0.62))
        tail.addLine(to: CGPoint(x: side * 0.24, y: side * 0.83))
        tail.addLine(to: CGPoint(x: side * 0.5, y: side * 0.72))
        tail.close()
        tail.fill()
    }

    /// Apple's own handset, the glyph of the Phone app's icon, centred and filling about half of it.
    private static func drawHandset(side: CGFloat) {
        let config = UIImage.SymbolConfiguration(pointSize: side * 0.58, weight: .regular)
        guard let handset = UIImage(systemName: "phone.fill", withConfiguration: config)?
            .withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
        let size = handset.size
        handset.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
    }
}

/// Hands the profile to Safari over the loopback address, for as long as iOS lets the app run behind it.
@MainActor
final class HomeScreenIconInstaller {
    static let shared = HomeScreenIconInstaller()
    /// UserDefaults: the icons were handed to Safari, or the app was opened from one of them. iOS does not tell.
    static let addedKey = "homeScreenIconsAdded"
    private static let servingSeconds = 25.0
    private var listener: NWListener?
    private var background = UIBackgroundTaskIdentifier.invalid

    func install() {
        stop()
        do {
            let response = Self.response(with: try HomeScreenIcon.profile())
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { Self.serve(response, on: $0) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                let port = listener?.port?.rawValue
                Task { @MainActor in self?.listenerChanged(state, port: port) }
            }
            self.listener = listener
            background = UIApplication.shared.beginBackgroundTask { [weak self] in
                MainActor.assumeIsolated { self?.stop() }
            }
            listener.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.servingSeconds) { [weak self, weak listener] in
                guard let self, let listener, self.listener === listener else { return }
                self.stop()
            }
        } catch {
            fail()
        }
    }

    private func listenerChanged(_ state: NWListener.State, port: UInt16?) {
        switch state {
        case .ready:
            if let port { openSafari(port: port) } else { fail() }
        case .failed:
            fail()
        default:
            break
        }
    }

    /// Only Safari installs profiles; its own scheme (iOS 17+) reaches it even when another browser is the default.
    private func openSafari(port: UInt16) {
        let address = "http://127.0.0.1:\(port)/icons.mobileconfig"
        guard let safari = URL(string: "x-safari-\(address)"), let plain = URL(string: address) else { return fail() }
        UserDefaults.standard.set(true, forKey: Self.addedKey)
        UIApplication.shared.open(safari) { opened in
            if !opened { UIApplication.shared.open(plain) }
        }
    }

    private func fail() {
        stop()
        AppModel.shared.lastError = String(localized: "The icons could not be prepared. Try again.")
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    nonisolated private static func response(with profile: Data) -> Data {
        let head = [
            "HTTP/1.1 200 OK",
            "Content-Type: application/x-apple-aspen-config",
            "Content-Disposition: attachment; filename=\"icons.mobileconfig\"",
            "Content-Length: \(profile.count)",
            "Connection: close",
        ]
        return Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + profile
    }

    nonisolated private static func serve(_ response: Data, on connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { request, _, _, _ in
            guard request != nil else { return connection.cancel() }
            connection.send(content: response, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
