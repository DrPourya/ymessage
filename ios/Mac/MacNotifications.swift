import AppKit
import AVFoundation
import YMCore
import UserNotifications

@MainActor
final class MacNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MacNotifications()
    private var center: UNUserNotificationCenter { .current() }
    private lazy var messageSound = MessageSound.install()

    func setUp() {
        center.delegate = self
        let reply = UNTextInputNotificationAction(identifier: "reply", title: String(localized: "پاسخ"), textInputButtonTitle: String(localized: "ارسال"), textInputPlaceholder: String(localized: "پیامک"))
        let read = UNNotificationAction(identifier: "read", title: String(localized: "خوانده شد"))
        let copy = UNNotificationAction(identifier: "copy", title: String(localized: "کپی کد"))
        let call = UNNotificationAction(identifier: "call", title: String(localized: "تماس"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "sms", actions: [reply, read], intentIdentifiers: []),
            UNNotificationCategory(identifier: "code", actions: [copy, reply, read], intentIdentifiers: []),
            UNNotificationCategory(identifier: "missed", actions: [call], intentIdentifiers: [])
        ])
    }

    func requestPermission() { center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }

    func show(_ sms: Sms, from sender: String, code: String?) {
        let content = UNMutableNotificationContent()
        content.title = sender
        content.body = MessageText.plain(sms.body)
        content.threadIdentifier = "\(sms.thread)"
        content.categoryIdentifier = code == nil ? "sms" : "code"
        content.sound = messageSound
        var info: [String: Any] = ["thread": sms.thread, "number": sms.addr]
        info["sub"] = sms.sub
        info["code"] = code
        content.userInfo = info
        center.add(UNNotificationRequest(identifier: "sms-\(sms.id)", content: content, trigger: nil))
    }

    func showMissed(_ call: CallEntry, from name: String) {
        let content = UNMutableNotificationContent()
        content.title = name
        content.body = String(localized: "تماس بی‌پاسخ")
        content.categoryIdentifier = "missed"
        content.userInfo = ["number": call.num]
        center.add(UNNotificationRequest(identifier: "call-\(call.id)", content: content, trigger: nil))
    }

    private static let updateID = "app-update"

    /// Once per new version, when the automatic check finds one.
    func announceUpdate() async {
        guard let version = await AppUpdate.newlyAvailable(.mac) else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "به‌روزرسانی برنامه")
        content.body = String(localized: "نسخهٔ \(version) آماده است. برای دانلود بزنید.")
        try? await center.add(UNNotificationRequest(identifier: Self.updateID, content: content, trigger: nil))
    }

    func clear(thread: Int64) {
        center.getDeliveredNotifications { delivered in
            let ids = delivered.filter { $0.request.content.threadIdentifier == "\(thread)" }.map(\.request.identifier)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let thread = info["thread"] as? Int64, number = info["number"] as? String ?? "", sub = info["sub"] as? Int, code = info["code"] as? String
        let action = response.actionIdentifier, text = (response as? UNTextInputNotificationResponse)?.userText
        await MainActor.run {
            let model = MacModel.shared
            switch action {
            case "reply":
                if let text { model.sendSms(to: number, body: text, sub: sub) }
                if let thread { model.markRead(thread: thread) }
            case "read": if let thread { model.markRead(thread: thread) }
            case "copy": if let code { CodePanel.putOnPasteboard(code) }
            case "call": model.dial(number)
            case UNNotificationDefaultActionIdentifier:
                if response.notification.request.identifier == Self.updateID { NSWorkspace.shared.open(AppUpdate.Platform.mac.download) }
                if let thread { model.openThread = thread }
                AppDelegate.showMainWindow()
            default: break
            }
        }
    }
}

/// Notification sounds must be PCM files in a Sounds folder: macOS's own Note tone is converted there on this Mac.
private enum MessageSound {
    private static let tone = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/AlertTones/Modern/Note.m4r")
    private static let fileName = "ymessage-note.caf"

    static func install() -> UNNotificationSound {
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Sounds")
        let target = folder.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: target.path) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try convert(to: target)
            } catch {
                try? FileManager.default.removeItem(at: target)
                return .default
            }
        }
        return UNNotificationSound(named: UNNotificationSoundName(fileName))
    }

    private static func convert(to target: URL) throws {
        let source = try AVAudioFile(forReading: tone)
        let format = source.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(source.length)) else { throw CocoaError(.fileReadUnknown) }
        try source.read(into: buffer)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                                       AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16]
        try AVAudioFile(forWriting: target, settings: settings).write(from: buffer)
    }
}
