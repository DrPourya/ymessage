import AVFoundation
import UserNotifications

/// Where a sound is used: texts, missed calls (notifications) and the incoming-call ring (CallKit).
enum SoundSlot: String, CaseIterable {
    case sms, missed, ring

    var title: String {
        switch self {
        case .sms: String(localized: "Text message sound")
        case .missed: String(localized: "Missed call sound")
        case .ring: String(localized: "Incoming call ringtone")
        }
    }

    var icon: String {
        switch self {
        case .sms: "message.fill"
        case .missed: "phone.arrow.down.left"
        case .ring: "phone.fill"
        }
    }

    /// The tones a slot may use. CallKit plays only files inside the app, so the ring has no "Note".
    var choices: [SoundTone] { self == .ring ? SoundTone.allCases.filter { $0 != .note } : SoundTone.allCases }

    var tone: SoundTone {
        get { SoundTone(rawValue: UserDefaults.standard.string(forKey: "sound.\(rawValue)") ?? "") ?? .automatic }
        nonmutating set { UserDefaults.standard.set(newValue.rawValue, forKey: "sound.\(rawValue)") }
    }

    var notificationSound: UNNotificationSound? {
        switch tone {
        case .automatic, .note: MessageSound.current
        case .silent: nil
        default: tone.file.map { UNNotificationSound(named: UNNotificationSoundName($0)) } ?? .default
        }
    }

    /// Name for `CXProviderConfiguration.ringtoneSound`; nil keeps iOS's own ringtone.
    var ringtoneFile: String? { tone.file }
}

enum SoundTone: String, CaseIterable, Identifiable {
    case automatic, note, chime, bell, pulse, drop, silent
    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .note: String(localized: "Note")
        case .chime: String(localized: "Chime")
        case .bell: String(localized: "Bell")
        case .pulse: String(localized: "Pulse")
        case .drop: String(localized: "Drop")
        case .silent: String(localized: "Silent")
        }
    }

    /// The bundled file (with extension) of a tone this app ships.
    var file: String? {
        switch self {
        // The ring needs a real file for silence: without one CallKit plays iOS's own ringtone.
        case .chime, .bell, .pulse, .drop, .silent: "tone_\(rawValue).wav"
        default: nil
        }
    }

    private var previewURL: URL? {
        switch self {
        case .note: MessageSound.installedURL
        default: file.flatMap { Bundle.main.url(forResource: ($0 as NSString).deletingPathExtension, withExtension: "wav") }
        }
    }

    @MainActor private static var player: AVAudioPlayer?

    @MainActor func preview() {
        Self.player?.stop()
        guard let url = previewURL, let player = try? AVAudioPlayer(contentsOf: url) else { return }
        Self.player = player
        player.play()
    }
}
