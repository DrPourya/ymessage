import AVFoundation
import UserNotifications

/// The notification sound: the iPhone's own Messages tone ("Note"). It is Apple's file, so it does not ship with the
/// app: it is converted from the copy in iOS when that can be read. Otherwise the iPhone's default alert plays.
enum MessageSound {
    private static let fileName = "MessageNote.caf"
    private static let systemTones = [
        "/System/Library/Audio/UISounds/Modern/sms_alert_note.caf",
        "/System/Library/PrivateFrameworks/ToneLibrary.framework/AlertTones/Modern/sms_alert_note.caf",
        "/System/Library/PrivateFrameworks/ToneLibrary.framework/AlertTones/Modern/Note.m4r",
    ]

    static var installedURL: URL? { isAvailable ? installed : nil }

    private static var installed: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Sounds/\(fileName)")
    }

    static var isAvailable: Bool { FileManager.default.fileExists(atPath: installed.path) }

    static var current: UNNotificationSound {
        isAvailable ? UNNotificationSound(named: UNNotificationSoundName(fileName)) : .default
    }

    static func prepare() {
        guard !isAvailable else { return }
        for path in systemTones where FileManager.default.isReadableFile(atPath: path) {
            if (try? convert(URL(fileURLWithPath: path), to: installed)) != nil { return }
        }
    }

    /// Notification sounds must be PCM. Written aside first: a half-written file must never count as installed.
    static func convert(_ source: URL, to target: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = files.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        defer { try? files.removeItem(at: partial) }
        try writePCM(from: source, to: partial)
        try files.moveItem(at: partial, to: target)
    }

    private static func writePCM(from source: URL, to target: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try input.read(into: buffer)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
        let output = try AVAudioFile(forWriting: target, settings: settings, commonFormat: format.commonFormat,
                                     interleaved: format.isInterleaved)
        try output.write(from: buffer)
    }
}
