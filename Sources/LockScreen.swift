// Puts back the screen saver settings that MotionWall 1.7.1 to 1.9.2 changed in macOS's own wallpaper
// files (undocumented ones; the originals were backed up first). The Lock Screen no longer uses them.

import AppKit
import AVFoundation

enum LockScreenError: Error, CustomStringConvertible {
    case noVideoTrack, exportFailed(String), badFile(String)
    var description: String {
        switch self {
        case .noVideoTrack: return "The video has no video track."
        case .exportFailed(let why): return "Converting the video failed: \(why)"
        case .badFile(let why): return "Unexpected wallpaper file: \(why)"
        }
    }
}

struct LockScreenInstaller {
    // MotionWall's own IDs, so other apps' custom aerials are never overwritten.
    static let assetID = "4D07104C-0000-4000-8000-000000000010"
    static let categoryID = "4D07104C-0000-4000-8000-000000000001"
    static let subcategoryID = "4D07104C-0000-4000-8000-000000000002"
    static let name = "MotionWall"
    static let loopTarget = 3600.0   // the aerial player expects long videos, so loop to an hour

    let fm = FileManager.default
    /// Where real system files live. A dry run points this at a scratch copy.
    let wallpaperRoot: URL
    let dryRun: Bool

    var aerials: URL { wallpaperRoot.appendingPathComponent("aerials") }
    var entriesURL: URL { aerials.appendingPathComponent("manifest/entries.json") }
    var indexURL: URL { wallpaperRoot.appendingPathComponent("Store/Index.plist") }
    var videoURL: URL { aerials.appendingPathComponent("videos/\(Self.assetID).mov") }
    var thumbURL: URL { aerials.appendingPathComponent("thumbnails/\(Self.assetID).png") }

    static var appSupport: URL { Library.folder.appendingPathComponent("LockScreen") }
    var originalBackup: URL { Self.appSupport.appendingPathComponent(dryRun ? "dry-run-backup" : "original-backup") }
    var hasBackup: Bool { fm.fileExists(atPath: originalBackup.appendingPathComponent("Index.plist").path) }

    static func real() -> LockScreenInstaller {
        LockScreenInstaller(wallpaperRoot: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper"), dryRun: false)
    }

    // MARK: restore

    func restore() throws {
        let savedIndex = originalBackup.appendingPathComponent("Index.plist")
        guard fm.fileExists(atPath: savedIndex.path) else {
            throw LockScreenError.badFile("MotionWall has no saved Lock Screen settings to restore.")
        }
        // Put the original wallpaper selection back.
        _ = try fm.replaceItemAt(indexURL, withItemAt: copyToTemp(savedIndex))
        // Remove only our own catalog entries, so Apple's later catalog updates are kept.
        if fm.fileExists(atPath: entriesURL.path) {
            var json = try loadEntries()
            stripOurs(&json)
            try encode(json).write(to: entriesURL, options: .atomic)
        }
        try? fm.removeItem(at: videoURL)
        try? fm.removeItem(at: thumbURL)
        restartWallpaperService()
    }

    // MARK: steps

    private func backUpOriginals() throws {
        // Keep the very first state, from before MotionWall ever changed anything.
        guard !fm.fileExists(atPath: originalBackup.path) else { return }
        try fm.createDirectory(at: originalBackup, withIntermediateDirectories: true)
        try fm.copyItem(at: indexURL, to: originalBackup.appendingPathComponent("Index.plist"))
        try fm.copyItem(at: entriesURL, to: originalBackup.appendingPathComponent("entries.json"))
    }

    // MARK: entries.json

    private func loadEntries() throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: Data(contentsOf: entriesURL)) as? [String: Any],
              json["assets"] is [[String: Any]], json["categories"] is [[String: Any]] else {
            throw LockScreenError.badFile("entries.json has no assets/categories")
        }
        return json
    }

    private func stripOurs(_ json: inout [String: Any]) {
        json["assets"] = (json["assets"] as? [[String: Any]] ?? []).filter { ($0["id"] as? String) != Self.assetID }
        json["categories"] = (json["categories"] as? [[String: Any]] ?? []).filter { ($0["id"] as? String) != Self.categoryID }
    }

    private func encode(_ json: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    // MARK: helpers

    private func replace(_ dest: URL, with staged: URL) throws {
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) { _ = try fm.replaceItemAt(dest, withItemAt: staged) }
        else { try fm.moveItem(at: staged, to: dest) }
    }

    private func copyToTemp(_ url: URL) throws -> URL {
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        try fm.copyItem(at: url, to: tmp)
        return tmp
    }

    /// Restarting these makes macOS pick up the new catalog and selection.
    private func restartWallpaperService() {
        if dryRun { return }
        for name in ["WallpaperAerialsExtension", "WallpaperAgent"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = [name]
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
    }
}
