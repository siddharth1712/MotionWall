// Where MotionWall keeps its video and settings.

import AppKit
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

    /// Markers for the interactive wallpapers you've chosen; see Live.swift.
    static let live = folder.appendingPathComponent("Live")

    private static let defaults = UserDefaults.standard

    /// The wallpaper, a video or a picture: MotionWall's own copy inside `videos`, so moving or
    /// deleting the original file doesn't break it.
    static var currentWallpaper: URL? {
        guard let path = defaults.string(forKey: "videoPath"),
              FileManager.default.isReadableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Whether a wallpaper file is an interactive wallpaper, drawn live rather than played.
    static func isLive(_ url: URL) -> Bool { url.pathExtension == "mwlive" }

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
    static var pauseOnBattery: Bool {
        get { defaults.object(forKey: "pauseOnBattery") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "pauseOnBattery") }
    }
    /// Apps that pause the wallpaper while they're the app in front (a game, a video editor).
    static var pauseApps: [PausingApp] {
        get { defaults.data(forKey: "pauseApps").flatMap { try? JSONDecoder().decode([PausingApp].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "pauseApps") }
    }
    /// How much interactive wallpapers move and react: 0 very calm ... 1 lively.
    static var liveMotion: Double {
        get { defaults.object(forKey: "liveMotion") as? Double ?? 0.3 }
        set { defaults.set(newValue, forKey: "liveMotion") }
    }
    static var pauseInLowPowerMode: Bool {
        get { defaults.object(forKey: "pauseInLowPowerMode") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "pauseInLowPowerMode") }
    }

    /// The loop style of a video with no settings of its own. Before 1.6 this was one Smooth Loop
    /// switch for every video; its setting is the default.
    static var defaultLoopStyle: LoopStyle {
        defaults.object(forKey: "smoothLoop") as? Bool ?? true ? .blend : .plain
    }

    // MARK: settings for each wallpaper

    /// A file's lasting name: its place in MotionWall's folder ("Videos/Rain.mp4"), so your own
    /// file and a sample with the same name each have their own. Settings and the Automatic
    /// rules refer to files by it.
    static func key(for file: URL) -> String {
        let path = file.standardizedFileURL.path, root = folder.standardizedFileURL.path + "/"
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }

    /// The file a key names, if it's still there.
    /// The video MotionWall last put on the Lock Screen (a library key), if it's still there.
    static var lockScreenKey: String? {
        get { UserDefaults.standard.string(forKey: "lockScreenVideo") }
        set { UserDefaults.standard.set(newValue, forKey: "lockScreenVideo") }
    }

    static func file(forKey key: String?) -> URL? {
        guard let key, !key.isEmpty else { return nil }
        let url = key.hasPrefix("/") ? URL(fileURLWithPath: key) : folder.appendingPathComponent(key)
        return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
    }
    private static var allSettings: [String: Data] {
        get { defaults.dictionary(forKey: "wallpaperSettings") as? [String: Data] ?? [:] }
        set { defaults.set(newValue, forKey: "wallpaperSettings") }
    }

    static func settings(for file: URL) -> WallpaperSettings {
        guard let data = allSettings[key(for: file)],
              let saved = try? JSONDecoder().decode(WallpaperSettings.self, from: data)
        else { return WallpaperSettings(loop: defaultLoopStyle) }
        return saved.clamped
    }

    static func setSettings(_ settings: WallpaperSettings, for file: URL) {
        allSettings[key(for: file)] = try? JSONEncoder().encode(settings.clamped)
    }

    // MARK: displays

    /// A display's lasting name for settings: its UUID, which stays the same across restarts and
    /// reconnecting, unlike its display ID.
    static func displayKey(_ screen: NSScreen) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(screen.displayID)?.takeRetainedValue(),
              let text = CFUUIDCreateString(nil, uuid) else { return "id-\(screen.displayID)" }
        return text as String
    }

    /// Displays with a wallpaper of their own, by display key. Displays not listed show
    /// `currentWallpaper`. Kept while a display is disconnected, so it comes back as it was.
    private static var displayWallpapers: [String: String] {
        get { defaults.dictionary(forKey: "displayWallpapers") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "displayWallpapers") }
    }

    private static func readable(_ path: String?) -> URL? {
        guard let path, FileManager.default.isReadableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// Shown on every display while it rains or snows, over the wallpapers you chose, which
    /// come back afterwards. Set by `Automatic`; not kept between launches.
    static var weatherWallpaper: URL?

    /// The wallpaper a display shows: the weather's, its own, or the one for all displays.
    static func wallpaper(forDisplay key: String?) -> URL? {
        weatherWallpaper ?? key.flatMap { readable(displayWallpapers[$0]) } ?? currentWallpaper
    }
    static func wallpaper(for screen: NSScreen) -> URL? { wallpaper(forDisplay: displayKey(screen)) }

    /// Displays (by key) showing their own wallpaper, rather than the one for all displays.
    static var ownWallpapers: [String: URL] { displayWallpapers.compactMapValues(readable) }

    /// Every wallpaper set anywhere, including on displays that aren't connected now.
    static var setWallpapers: [URL] {
        [currentWallpaper, weatherWallpaper].compactMap { $0 } + Array(ownWallpapers.values)
    }

    /// Makes `file` the wallpaper of one display, or of every display (`display` nil), which
    /// also drops the displays' own wallpapers.
    static func use(_ file: URL, display: String?) {
        if let display {
            displayWallpapers[display] = file.path
        } else {
            defaults.set(file.path, forKey: "videoPath")
            displayWallpapers = [:]
        }
        pruneRendered()
    }

    private static func files(in folder: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.addedToDirectoryDateKey], options: .skipsHiddenFiles)) ?? []
        func added(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate) ?? .distantPast }
        return all.sorted { added($0) > added($1) }
    }

    /// Your own videos and pictures, newest first. Each stays until you remove it.
    static var yours: [URL] { files(in: videos) }

    /// The interactive wallpapers you've chosen at least once.
    static var liveFiles: [URL] { files(in: live).filter(isLive) }

    /// Everything you can switch to: your own files, the downloaded samples, then the interactive wallpapers.
    static var collection: [URL] { yours + files(in: samples) + liveFiles }

    /// Everything MotionWall keeps: your library, the downloaded samples, and every wallpaper in
    /// use. Their loop files and stills are kept too; those of anything else are removed.
    static var keptVideos: [URL] { collection + setWallpapers }

    static func pruneRendered() {
        let kept = keptVideos
        SmoothLoop.prune(keeping: kept)
        DesktopStill.prune(keeping: kept)
    }

    /// Whether `file` is the wallpaper anywhere, so it can't be removed.
    static func isInUse(_ file: URL) -> Bool {
        setWallpapers.contains { $0.standardizedFileURL == file.standardizedFileURL }
    }

    /// The wallpaper with this name (without its extension, any capitals), for links.
    static func named(_ name: String) -> URL? {
        collection.first { $0.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The wallpaper after `file` for Next Wallpaper: among your favourites if you have two or
    /// more, otherwise among everything in `collection`.
    static func next(after file: URL?) -> URL? {
        let all = collection
        let favourites = all.filter { settings(for: $0).favourite }
        let list = favourites.count >= 2 ? favourites : all
        guard !list.isEmpty else { return nil }
        let i = file.flatMap { f in list.firstIndex { $0.standardizedFileURL == f.standardizedFileURL } }
        return list[((i ?? -1) + 1) % list.count]
    }

    /// Removes one of your own files and its settings. Not a wallpaper in use.
    static func remove(_ file: URL) {
        guard file.deletingLastPathComponent().standardizedFileURL == videos.standardizedFileURL,
              !isInUse(file) else { return }
        try? FileManager.default.removeItem(at: file)
        allSettings[key(for: file)] = nil
        pruneRendered()
    }

    /// Forgets the settings of a file that's gone (a deleted sample download).
    static func forgetSettings(of file: URL) { allSettings[key(for: file)] = nil }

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

    /// The library file for `source`: a file already in your library or a downloaded sample is
    /// used where it is; one from elsewhere is copied into your library (`videos`), unless the
    /// library already has it (same name and size). Large videos take a few seconds.
    static func add(_ source: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: videos, withIntermediateDirectories: true)
        let folder = source.deletingLastPathComponent().standardizedFileURL
        if folder == samples.standardizedFileURL || folder == videos.standardizedFileURL { return source }
        return try await copyIn(source)
    }

    /// The library's copy of `source`: an existing one with the same name and size, or a new
    /// copy, named "<name> 2", "<name> 3"… if a different file already has its name.
    private static func copyIn(_ source: URL) async throws -> URL {
        let fm = FileManager.default
        func size(_ u: URL) -> Int? { try? fm.attributesOfItem(atPath: u.path)[.size] as? Int }
        let base = source.deletingPathExtension().lastPathComponent, ext = source.pathExtension
        var dest = videos.appendingPathComponent(source.lastPathComponent)
        var n = 1
        while fm.fileExists(atPath: dest.path) {
            if size(dest) == size(source) { return dest }
            n += 1
            dest = videos.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
        }
        let staged = videos.appendingPathComponent(".incoming-\(UUID().uuidString)-\(source.lastPathComponent)")
        defer { try? fm.removeItem(at: staged) }
        try await Task.detached { try fm.copyItem(at: source, to: staged) }.value
        try fm.moveItem(at: staged, to: dest)
        return dest
    }
}
