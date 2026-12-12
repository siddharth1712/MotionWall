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
        // Put back only the screen saver (Idle) choices that point at MotionWall's video, each from
        // the saved settings. Everything else in the wallpaper settings stays as you have it now.
        try Self.revertIdle(index: indexURL, saved: savedIndex, assetID: Self.assetID)
        // Remove only our own catalog entries, so Apple's later catalog updates are kept.
        if fm.fileExists(atPath: entriesURL.path) {
            var json = try loadEntries()
            stripOurs(&json)
            try encode(json).write(to: entriesURL, options: .atomic)
        }
        try? fm.removeItem(at: videoURL)
        try? fm.removeItem(at: thumbURL)
        try? fm.removeItem(at: originalBackup)         // done: nothing left to undo
        restartWallpaperService()
    }

    private static func assetID(of choice: Any?) -> String? {
        guard let data = (choice as? [String: Any])?["Configuration"] as? Data,
              let config = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return config["assetID"] as? String
    }

    /// Replaces each Idle slot that selects `assetID` with the saved settings' Idle slot at the same place
    /// (or the saved all-displays one), leaving every other slot and setting alone.
    static func revertIdle(index: URL, saved: URL, assetID: String) throws {
        func load(_ url: URL) throws -> ([String: Any], PropertyListSerialization.PropertyListFormat) {
            var format = PropertyListSerialization.PropertyListFormat.binary
            guard let root = try PropertyListSerialization.propertyList(
                from: Data(contentsOf: url), options: .mutableContainersAndLeaves, format: &format) as? [String: Any]
            else { throw LockScreenError.badFile("\(url.lastPathComponent) is not a dictionary") }
            return (root, format)
        }
        let (current, format) = try load(index)
        let (original, _) = try load(saved)
        let fallback = (original["AllSpacesAndDisplays"] as? [String: Any])?["Idle"]
            ?? (original["SystemDefault"] as? [String: Any])?["Idle"]
        func walk(_ node: Any, _ saved: Any?) -> Any {
            guard var dict = node as? [String: Any] else { return node }
            for (key, value) in dict {
                if key == "Idle", let slot = value as? [String: Any],
                   Self.assetID(of: (slot["Content"] as? [String: Any]).flatMap { ($0["Choices"] as? [Any])?.first }) == assetID {
                    dict[key] = (saved as? [String: Any])?[key] ?? fallback ?? value
                } else {
                    dict[key] = walk(value, (saved as? [String: Any])?[key])
                }
            }
            return dict
        }
        let reverted = walk(current, original)
        try PropertyListSerialization.data(fromPropertyList: reverted, format: format, options: 0).write(to: index, options: .atomic)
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
