// Telling you when a newer MotionWall is out. It asks GitHub for the latest release (the same
// place the app and its samples come from), at most once a day. It only tells you and links to
// the download page: it never downloads or installs anything itself.

import Foundation

struct AvailableUpdate: Equatable {
    let version: String
    let page: URL
}

enum UpdateCheck {
    static let latest = URL(string: "https://api.github.com/repos/siddharth1712/MotionWall/releases/latest")!

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "checkForUpdates") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "checkForUpdates") }
    }
    static var lastCheck: Date? {
        get { UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "lastUpdateCheck") }
    }
    static var due: Bool { lastCheck.map { Date().timeIntervalSince($0) >= 24 * 3600 } ?? true }

    /// The version running now.
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Whether `version` is newer than `other`, comparing numbers part by part ("1.10" > "1.9").
    static func isNewer(_ version: String, than other: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(version), b = parts(other)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Asks GitHub for the latest release. Returns the update if it's newer than this version.
    static func fetch() async throws -> AvailableUpdate? {
        var request = URLRequest(url: latest, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MotionWall/\(current)", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw NSError(domain: "MotionWall", code: 40, userInfo: [NSLocalizedDescriptionKey: "GitHub didn't answer."])
        }
        struct Release: Decodable { let tag_name: String; let html_url: URL; let draft: Bool?; let prerelease: Bool? }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard release.draft != true, release.prerelease != true, isNewer(release.tag_name, than: current),
              release.html_url.host == "github.com" else { return nil }
        return AvailableUpdate(version: release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV")), page: release.html_url)
    }
}
