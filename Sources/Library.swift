// Where MotionWall keeps its video and settings.

import Foundation
import UniformTypeIdentifiers

enum Library {
    /// ~/Library/Application Support/MotionWall
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MotionWall")
    static let videos = folder.appendingPathComponent("Videos")

    private static let defaults = UserDefaults.standard

    /// The wallpaper, a video or a picture: MotionWall's own copy inside `videos`, so moving or
    /// deleting the original file doesn't break it.
    static var currentWallpaper: URL? {
        guard let path = defaults.string(forKey: "videoPath"),
              FileManager.default.isReadableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Whether a wallpaper file is a picture (PNG, JPEG, HEIC…) rather than a video.
    static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
    }

    static var pauseBehindFullScreen: Bool {
        get { defaults.object(forKey: "pauseBehindFullScreen") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "pauseBehindFullScreen") }
    }
    /// Pause only the display with the full-screen app, rather than every display.
    static var pauseOnlyThatDisplay: Bool {
        get { defaults.object(forKey: "pauseOnlyThatDisplay") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "pauseOnlyThatDisplay") }
    }
    static var smoothLoop: Bool {
        get { defaults.object(forKey: "smoothLoop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "smoothLoop") }
    }
    static var hasShownWelcome: Bool {
        get { defaults.bool(forKey: "hasShownWelcome") }
        set { defaults.set(newValue, forKey: "hasShownWelcome") }
    }

    /// Copies `source` into MotionWall's folder, makes it the current video, and removes the
    /// previous copy. Runs off the main thread; large videos take a few seconds.
    static func adopt(_ source: URL) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: videos, withIntermediateDirectories: true)
        let dest = videos.appendingPathComponent(source.lastPathComponent)
        if source.standardizedFileURL != dest.standardizedFileURL {
            let staged = videos.appendingPathComponent(".incoming-\(UUID().uuidString)-\(source.lastPathComponent)")
            try await Task.detached { try fm.copyItem(at: source, to: staged) }.value
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: staged, to: dest)
        }
        defaults.set(dest.path, forKey: "videoPath")
        SmoothLoop.removeAll()          // made from the previous video
        for old in (try? fm.contentsOfDirectory(at: videos, includingPropertiesForKeys: nil)) ?? []
        where old.standardizedFileURL != dest.standardizedFileURL && !old.lastPathComponent.hasPrefix(".incoming-") {
            try? fm.removeItem(at: old)
        }
        return dest
    }
}
