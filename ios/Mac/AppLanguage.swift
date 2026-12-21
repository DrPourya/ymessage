import AppKit

/// The app's own language: the Mac's, or the one picked in Settings (the same per-app setting as System Settings › Language).
enum AppLanguage: String, CaseIterable {
    case persian = "fa", english = "en"

    var title: String { self == .persian ? "فارسی" : "English" }

    static let current = AppLanguage(rawValue: Bundle.main.preferredLocalizations.first ?? "") ?? .persian

    /// The texts are loaded at launch, so the app starts again in the new language.
    @MainActor static func use(_ language: AppLanguage) {
        guard language != current else { return }
        UserDefaults.standard.set([language.rawValue], forKey: "AppleLanguages")
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; open \"$1\"", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        do { try relaunch.run() } catch { return }
        NSApp.terminate(nil)
    }
}
