import Foundation

/// Is a newer release on ymessage.online? Only a version number is read from the server: where to download it is
/// fixed in the app, so the server cannot send anyone elsewhere. Views watch `latestKey` in UserDefaults.
public enum AppUpdate {
    public enum Platform: String {
        case ios, mac
        public var download: URL {
            URL(string: self == .ios ? "https://ymessage.online/guide/" : "https://ymessage.online/dl/ymessage-mac.dmg")!
        }
    }

    public static let latestKey = "update.latest"
    private static let checkedKey = "update.checkedAt"
    private static let announcedKey = "update.announced"
    private static let manifest = URL(string: "https://ymessage.online/dl/version.json")!
    private static let interval: TimeInterval = 6 * 3600

    public static var installed: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    public static func isNewer(_ latest: String, than current: String) -> Bool {
        let numeric = latest.allSatisfy { $0 == "." || ($0.isASCII && $0.isNumber) }
        return numeric && !latest.isEmpty && !current.isEmpty && latest.compare(current, options: .numeric) == .orderedDescending
    }

    public static func version(in data: Data, for platform: Platform) -> String? {
        (try? JSONDecoder().decode([String: String].self, from: data))?[platform.rawValue]
    }

    /// Asks the server now; false when it could not be reached or understood.
    @discardableResult
    public static func refresh(_ platform: Platform) async -> Bool {
        var request = URLRequest(url: manifest)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let latest = version(in: data, for: platform) else { return false }
        UserDefaults.standard.set(latest, forKey: latestKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: checkedKey)
        return true
    }

    /// The automatic check: at most every few hours. Returns a newer version only the first time it is seen.
    public static func newlyAvailable(_ platform: Platform) async -> String? {
        let defaults = UserDefaults.standard
        if Date().timeIntervalSince1970 - defaults.double(forKey: checkedKey) >= interval { await refresh(platform) }
        guard let latest = defaults.string(forKey: latestKey), isNewer(latest, than: installed),
              defaults.string(forKey: announcedKey) != latest else { return nil }
        defaults.set(latest, forKey: announcedKey)
        return latest
    }
}
