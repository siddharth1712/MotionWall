// Where MotionWall keeps its video and settings.

import Foundation
import UniformTypeIdentifiers

/// MotionWall's home page, for Help and the source code.
let projectURL = URL(string: "https://github.com/siddharth1712/MotionWall")!

enum Library {
    /// ~/Library/Application Support/MotionWall
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MotionWall")
    static let videos = folder.appendingPathComponent("Videos")
    /// Downloaded sample videos, kept so choosing one again is instant.
    static let samples = folder.appendingPathComponent("Samples")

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

    /// Videos MotionWall keeps: the current wallpaper and the downloaded samples. Their Smooth
    /// Loop files and stills are kept too; those of anything else are removed.
    static var keptVideos: [URL] {
        let downloaded = (try? FileManager.default.contentsOfDirectory(at: samples, includingPropertiesForKeys: nil)) ?? []
        return downloaded.filter { !$0.lastPathComponent.hasPrefix(".") } + [currentWallpaper].compactMap { $0 }
    }

    /// Versions before 1.5 copied a sample into `videos` like any other file and deleted it on
    /// the next change. Moves such a copy into `samples`, so it counts as downloaded.
    static func keepSampleCopies(of list: [SampleVideo]) {
        let fm = FileManager.default
        for sample in list {
            let old = videos.appendingPathComponent(sample.fileName)
            let size = (try? fm.attributesOfItem(atPath: old.path)[.size] as? Int) ?? -1
            guard size == sample.bytes else { continue }
            let new = samples.appendingPathComponent(sample.fileName)
            try? fm.createDirectory(at: samples, withIntermediateDirectories: true)
            guard !fm.fileExists(atPath: new.path), (try? fm.moveItem(at: old, to: new)) != nil else { continue }
            if defaults.string(forKey: "videoPath") == old.path { defaults.set(new.path, forKey: "videoPath") }
        }
    }

    /// Makes `source` the current wallpaper and removes the previous one. A file of your own is
    /// copied into MotionWall's folder first; a downloaded sample is used where it is. Runs off
    /// the main thread; large videos take a few seconds.
    static func adopt(_ source: URL) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: videos, withIntermediateDirectories: true)
        let isSample = source.deletingLastPathComponent().standardizedFileURL == samples.standardizedFileURL
        let dest = isSample ? source : videos.appendingPathComponent(source.lastPathComponent)
        if source.standardizedFileURL != dest.standardizedFileURL {
            let staged = videos.appendingPathComponent(".incoming-\(UUID().uuidString)-\(source.lastPathComponent)")
            try await Task.detached { try fm.copyItem(at: source, to: staged) }.value
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.moveItem(at: staged, to: dest)
        }
        defaults.set(dest.path, forKey: "videoPath")
        for old in (try? fm.contentsOfDirectory(at: videos, includingPropertiesForKeys: nil)) ?? []
        where old.standardizedFileURL != dest.standardizedFileURL && !old.lastPathComponent.hasPrefix(".incoming-") {
            try? fm.removeItem(at: old)
        }
        SmoothLoop.prune(keeping: keptVideos)
        DesktopStill.prune(keeping: keptVideos)
        return dest
    }
}
