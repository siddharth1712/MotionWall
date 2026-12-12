// Lock Screen: adds the video to macOS's own aerial wallpapers and selects it, so macOS plays it
// on the Lock Screen and screen saver. These are files Apple doesn't document (see
// docs/how-it-works.md): the originals are backed up first and can be restored from the menu.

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

    // MARK: install

    func install(video source: URL, progress: @escaping (String) -> Void = { _ in }) async throws {
        let log = { (s: String) in progress(s); NSLog("MotionWall: %@", s) }
        for url in [entriesURL, indexURL] where !fm.fileExists(atPath: url.path) {
            throw LockScreenError.badFile("missing \(url.path). Pick an aerial in System Settings › Wallpaper once, then retry.")
        }
        try backUpOriginals()

        let work = Self.appSupport.appendingPathComponent("work")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let clip = work.appendingPathComponent("clip.mov")
        try? fm.removeItem(at: clip)

        log("converting the video…")
        try await convertToHEVC(source, to: clip)

        log("making the loop…")
        let staged = work.appendingPathComponent("\(Self.assetID).mov")
        try? fm.removeItem(at: staged)
        try await extendLoop(clip, to: staged)

        log("making a thumbnail…")
        let stagedThumb = work.appendingPathComponent("\(Self.assetID).png")
        try await writeThumbnail(from: staged, to: stagedThumb)

        let title = source.deletingPathExtension().lastPathComponent
        log("selecting it…")
        let newEntries = try updatedEntries(title: title)
        let newIndex = try updatedIndex()

        // Everything is prepared; now replace files. Video and thumbnail first so the catalog never
        // points at a missing file.
        try replace(videoURL, with: staged)
        try replace(thumbURL, with: stagedThumb)
        try newEntries.write(to: entriesURL, options: .atomic)
        try newIndex.write(to: indexURL, options: .atomic)
        try? fm.removeItem(at: clip)

        restartWallpaperService()
        log("done")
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

    /// HEVC 4K, video only, first 60 seconds: the format of Apple's own aerials.
    private func convertToHEVC(_ source: URL, to dest: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw LockScreenError.noVideoTrack }
        let comp = AVMutableComposition()
        let duration = try await asset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: min(duration, CMTime(seconds: 60, preferredTimescale: 600)))
        let out = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try out.insertTimeRange(range, of: track, at: .zero)
        out.preferredTransform = try await track.load(.preferredTransform)

        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHEVC3840x2160) else {
            throw LockScreenError.exportFailed("HEVC 4K export is not available on this Mac")
        }
        export.shouldOptimizeForNetworkUse = false
        try await export.export(to: dest, as: .mov)
    }

    /// Repeats the clip to an hour without re-encoding: one copy of the samples, many
    /// edit-list segments pointing back at them.
    private func extendLoop(_ clip: URL, to dest: URL) async throws {
        let src = AVMovie(url: clip)
        guard let srcTrack = try await src.loadTracks(withMediaType: .video).first else { throw LockScreenError.noVideoTrack }
        let clipRange = try await srcTrack.load(.timeRange)
        let seconds = clipRange.duration.seconds
        guard seconds > 0 else { throw LockScreenError.exportFailed("clip has no duration") }

        let movie = AVMutableMovie()
        movie.timescale = 600
        movie.defaultMediaDataStorage = AVMediaDataStorage(url: dest)
        guard let track = movie.addMutableTrack(withMediaType: .video, copySettingsFrom: srcTrack) else {
            throw LockScreenError.exportFailed("could not create the movie track")
        }
        // First copy writes the sample data into dest...
        try track.insertTimeRange(clipRange, of: srcTrack, at: .zero, copySampleData: true)
        // ...every later segment only points back at those same samples.
        let copied = CMTimeRange(start: .zero, duration: clipRange.duration)
        let repeats = max(1, Int((Self.loopTarget / seconds).rounded(.up)))
        for i in 1..<repeats {
            try track.insertTimeRange(copied, of: track,
                                      at: CMTimeMultiply(clipRange.duration, multiplier: Int32(i)),
                                      copySampleData: false)
        }
        try movie.writeHeader(to: dest, fileType: .mov, options: .addMovieHeaderToDestination)
    }

    private func writeThumbnail(from video: URL, to dest: URL) async throws {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 900, height: 506)
        let (image, _) = try await gen.image(at: CMTime(seconds: 1, preferredTimescale: 600))
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw LockScreenError.exportFailed("could not encode the thumbnail")
        }
        try png.write(to: dest, options: .atomic)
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

    private func updatedEntries(title: String) throws -> Data {
        var json = try loadEntries()
        stripOurs(&json)                    // re-running replaces, never duplicates
        let thumb = thumbURL.absoluteString, video = videoURL.absoluteString
        let sub: [String: Any] = [
            "id": Self.subcategoryID, "localizedNameKey": Self.name, "localizedDescriptionKey": Self.name,
            "preferredOrder": 0, "previewImage": thumb, "representativeAssetID": Self.assetID,
        ]
        var category = sub
        category["id"] = Self.categoryID
        category["subcategories"] = [sub]
        let asset: [String: Any] = [
            "id": Self.assetID, "accessibilityLabel": title, "localizedNameKey": title,
            "categories": [Self.categoryID], "subcategories": [Self.subcategoryID],
            "includeInShuffle": false, "showInTopLevel": true, "preferredOrder": 0,
            "shotID": "MOTIONWALL_000010", "pointsOfInterest": ["0": "MOTIONWALL_000010_0"],
            "previewImage": thumb, "url-4K-SDR-240FPS": video,
        ]
        json["assets"] = (json["assets"] as! [[String: Any]]) + [asset]
        json["categories"] = (json["categories"] as! [[String: Any]]) + [category]
        return try encode(json)
    }

    // MARK: Index.plist

    private func updatedIndex() throws -> Data {
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard var root = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: indexURL), options: .mutableContainersAndLeaves, format: &format) as? [String: Any] else {
            throw LockScreenError.badFile("Index.plist is not a dictionary")
        }
        let config = try PropertyListSerialization.data(
            fromPropertyList: ["assetID": Self.assetID], format: .binary, options: 0)
        let choice: [String: Any] = [
            "Provider": "com.apple.wallpaper.choice.aerials", "Configuration": config, "Files": [Any](),
        ]
        // Only the Idle slots (Lock Screen / screen saver), wherever macOS keeps one: the all-displays
        // and default sections, and any display's or Space's own, which win over those. The Desktop
        // slots are the home screen, which MotionWall's windows and desktop pictures own.
        func setIdle(in node: Any) -> Any {
            guard var dict = node as? [String: Any] else { return node }
            for (key, value) in dict {
                if key == "Idle", var slot = value as? [String: Any] {
                    var content = slot["Content"] as? [String: Any] ?? ["EncodedOptionValues": "$null", "Shuffle": "$null"]
                    content["Choices"] = [choice]
                    slot["Content"] = content
                    slot["LastSet"] = Date()
                    dict[key] = slot
                } else {
                    dict[key] = setIdle(in: value)
                }
            }
            return dict
        }
        root = setIdle(in: root) as? [String: Any] ?? root
        for section in ["AllSpacesAndDisplays", "SystemDefault"] where (root[section] as? [String: Any])?["Idle"] == nil {
            var sec = root[section] as? [String: Any] ?? ["Type": "individual"]
            sec["Idle"] = ["Content": ["Choices": [choice], "EncodedOptionValues": "$null", "Shuffle": "$null"], "LastSet": Date()] as [String: Any]
            root[section] = sec
        }
        return try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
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
