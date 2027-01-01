// The MotionWall window: Wallpaper, Widgets and Settings in one place, so the menu bar menu can
// stay short.

import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum AppSection: String, CaseIterable, Identifiable {
    case wallpaper, automatic, widgets, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wallpaper: return "Wallpaper"
        case .automatic: return "Automatic"
        case .widgets: return "Widgets"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .wallpaper: return "photo.on.rectangle"
        case .automatic: return "clock.arrow.2.circlepath"
        case .widgets: return "rectangle.3.group"
        case .settings: return "gearshape"
        }
    }
}

/// What the window shows, and the app's actions it can call. The app delegate owns playback and
/// keeps this up to date; the window never changes playback itself.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    struct Actions {
        /// Each `String?` is a display key; nil means every display.
        var chooseFiles: (String?) -> Void = { _ in }
        var addFiles: ([URL], String?) -> Void = { _, _ in }
        var use: (URL, String?) -> Void = { _, _ in }
        var playSample: (SampleVideo, String?) -> Void = { _, _ in }
        var deleteDownload: (SampleVideo) -> Void = { _ in }
        var removeYours: (URL) -> Void = { _ in }
        var saveSettings: (URL, WallpaperSettings) -> Void = { _, _ in }
        var saveAutomatic: (AutomaticSettings) -> Void = { _ in }
        var togglePause: () -> Void = {}
        var next: () -> Void = {}
        var shuffle: () -> Void = {}
        var playbackSettingsChanged: () -> Void = {}
        var checkForUpdate: () -> Void = {}
        var openUpdate: () -> Void = {}
        /// Saves and registers the shortcuts; returns a reason for each one that can't be used.
        var setShortcuts: ([ShortcutAction: KeyCombo]) -> [ShortcutAction: String] = { _ in [:] }
        /// nil means the wallpaper of the display with the menu bar.
        var useOnLockScreen: (URL?) -> Void = { _ in }
        var restoreLockScreen: () -> Void = {}
        var setOpenAtLogin: (Bool) -> Void = { _ in }
    }
    var actions = Actions()

    struct Display: Identifiable, Equatable {
        let key: String
        let name: String
        var id: String { key }
    }

    /// A file whose editor is open.
    struct Editing: Identifiable {
        let file: URL
        var id: URL { file }
    }

    @Published var section = AppSection.wallpaper
    /// The wallpaper of every display without one of its own.
    @Published var mainWallpaper: URL?
    /// Shown on every display while it rains or snows, over the others.
    @Published var weatherWallpaper: URL?
    /// The video MotionWall put on the Lock Screen, if any.
    @Published var lockScreen: URL?
    @Published var hasLockScreenBackup = false
    @Published var automatic = AutomaticSettings()
    /// The weather last checked, if weather is on.
    @Published var sky: Sky?
    @Published var weatherProblem: String?
    /// Connected displays, the one with the menu bar first.
    @Published var displays: [Display] = []
    /// Displays (by key) with a wallpaper of their own.
    @Published var ownWallpapers: [String: URL] = [:]
    /// The display the Wallpaper section is choosing for; nil means every display.
    @Published var target: String?
    @Published var paused = false
    /// What slow thing is running (copying, downloading, the Lock Screen), if anything.
    @Published var busy: String?
    @Published var preparingLoop = false
    @Published var samples = Samples.list
    /// File names of the samples already downloaded.
    @Published var downloaded: Set<String> = []
    /// Your own videos and pictures, newest first.
    @Published var yours: [URL] = []
    /// The interactive wallpapers you've chosen at least once.
    @Published var live: [URL] = []
    /// The settings of every file you can choose, by standardized file URL.
    @Published var settings: [URL: WallpaperSettings] = [:]
    /// Paused by the battery settings, not by you.
    @Published var savingBattery = false
    @Published var editing: Editing?

    @Published var pauseBehindFullScreen = Library.pauseBehindFullScreen {
        didSet { Library.pauseBehindFullScreen = pauseBehindFullScreen; actions.playbackSettingsChanged() }
    }
    @Published var pauseOnlyThatDisplay = Library.pauseOnlyThatDisplay {
        didSet { Library.pauseOnlyThatDisplay = pauseOnlyThatDisplay; actions.playbackSettingsChanged() }
    }
    @Published var pauseOnBattery = Library.pauseOnBattery {
        didSet { Library.pauseOnBattery = pauseOnBattery; actions.playbackSettingsChanged() }
    }
    @Published var update: AvailableUpdate?
    @Published var updateStatus: String?
    @Published var checkingForUpdate = false
    @Published var checkForUpdates = UpdateCheck.enabled {
        didSet {
            UpdateCheck.enabled = checkForUpdates
            if checkForUpdates { actions.checkForUpdate() }
        }
    }
    @Published var shortcuts = HotKeys.saved
    @Published var shortcutProblems: [ShortcutAction: String] = [:]
    @Published var pauseApps = Library.pauseApps {
        didSet { Library.pauseApps = pauseApps; actions.playbackSettingsChanged() }
    }
    /// The app in the pause list that's pausing the wallpaper now, if any.
    @Published var pausedByApp: String?

    func setShortcut(_ action: ShortcutAction, _ combo: KeyCombo?) {
        var all = shortcuts
        all[action] = combo
        shortcutProblems = actions.setShortcuts(all)
        shortcuts = HotKeys.saved
        // Keep what you typed visible next to its problem, so it's clear what was refused.
        for (a, _) in shortcutProblems { shortcuts[a] = all[a] }
    }

    @Published var liveMotion = Library.liveMotion {
        didSet { Library.liveMotion = liveMotion; LiveWallpaper.motion = liveMotion }
    }
    @Published var pauseInLowPowerMode = Library.pauseInLowPowerMode {
        didSet { Library.pauseInLowPowerMode = pauseInLowPowerMode; actions.playbackSettingsChanged() }
    }

    /// The wallpaper of the display being chosen for (or of every display).
    var wallpaper: URL? { weatherWallpaper ?? target.flatMap { ownWallpapers[$0] } ?? mainWallpaper }
    var isVideo: Bool { wallpaper.map { !Library.isPicture($0) } ?? false }
    var wallpaperName: String? { wallpaper?.deletingPathExtension().lastPathComponent }
    /// Whether connected displays show different wallpapers.
    var displaysDiffer: Bool { displays.contains { ownWallpapers[$0.key] != nil } }

    func settings(of file: URL) -> WallpaperSettings {
        settings[file.standardizedFileURL] ?? WallpaperSettings(loop: Library.defaultLoopStyle)
    }
    func update(_ file: URL, _ change: (inout WallpaperSettings) -> Void) {
        var s = settings(of: file)
        change(&s)
        actions.saveSettings(file, s)
    }
    /// Whether `file` is the wallpaper of any display, connected or not.
    func inUse(_ file: URL) -> Bool {
        let f = file.standardizedFileURL
        return [mainWallpaper, weatherWallpaper].contains { $0?.standardizedFileURL == f }
            || ownWallpapers.values.contains { $0.standardizedFileURL == f }
    }
    func isShownHere(_ file: URL) -> Bool { wallpaper?.standardizedFileURL == file.standardizedFileURL }
    var canGoNext: Bool { yours.count + downloaded.count + live.count >= 2 }
    /// Everything you can choose: your own files, then the downloaded samples.
    var collection: [URL] {
        yours + samples.compactMap { downloaded.contains($0.fileName) ? Library.samples.appendingPathComponent($0.fileName) : nil } + live
    }
    func update(automatic change: (inout AutomaticSettings) -> Void) {
        var a = automatic
        change(&a)
        actions.saveAutomatic(a)
    }
}

/// One window for the whole app. MotionWall is a menu bar app, and macOS lets a menu bar app's
/// windows open on top of another app's full-screen Space. While this window is open MotionWall
/// becomes an ordinary app with a Dock icon, so macOS shows the window on a desktop Space and
/// switches there, and you can get back to it from the Dock or Cmd-Tab.
@MainActor
final class AppWindowController: NSObject, NSWindowDelegate {
    static let shared = AppWindowController()
    private var window: NSWindow?

    func show(_ section: AppSection) {
        AppModel.shared.section = section
        let wasMenuBarOnly = NSApp.activationPolicy() != .regular
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "MotionWall"
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 760, height: 500)
            w.contentViewController = NSHostingController(rootView: AppWindowView(model: .shared, widgets: .shared))
            w.setContentSize(NSSize(width: 860, height: 600))
            w.center()
            w.delegate = self
            window = w
        }
        // macOS applies the change to an ordinary app a moment later; a window shown before then
        // still opens over the full-screen app. Once shown, activating MotionWall makes macOS
        // switch to the desktop Space holding the window. A plain activate() can be refused
        // while another app is full screen, so this asks firmly (measured: only this switches).
        DispatchQueue.main.asyncAfter(deadline: .now() + (wasMenuBarOnly ? 0.3 : 0)) { [weak self] in
            self?.window?.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.activate(ignoringOtherApps: true) }
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)      // back to living only in the menu bar
    }
}

struct AppWindowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var widgets: WidgetStore

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) { s in
                Label(s.title, systemImage: s.symbol).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 220)
        } detail: {
            switch model.section {
            case .wallpaper: WallpaperPane(model: model)
            case .automatic: AutomaticPane(model: model)
            case .widgets: WidgetsView(store: widgets)
            case .settings: SettingsPane(model: model)
            }
        }
    }
}

// MARK: Wallpaper

struct WallpaperPane: View {
    @ObservedObject var model: AppModel
    @State private var dropping = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                current
                lockScreenRow
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Your wallpapers").font(.title3.weight(.semibold))
                        Spacer()
                        Button("Add…") { model.actions.chooseFiles(model.target) }
                            .disabled(model.busy != nil)
                    }
                    Text(model.yours.isEmpty
                         ? "Videos and pictures you add stay here, so you can switch back to them. Drag files into this window to add them."
                         : "Click one to switch to it. Right-click one to edit it, make it a favourite or remove it. Drag files here to add more.")
                        .foregroundStyle(.secondary)
                    if !model.yours.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                            ForEach(model.yours, id: \.self) { YourCard(file: $0, model: model) }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Interactive wallpapers").font(.title3.weight(.semibold))
                    Text("These are drawn live and react to your pointer and clicks. Click one to make it your wallpaper.")
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                        ForEach(LiveWallpaper.allCases) { LiveCard(kind: $0, model: model) }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sample videos").font(.title3.weight(.semibold))
                    Text("Click one to make it your wallpaper. Each downloads once; right-click a downloaded one to edit or delete it.")
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                        ForEach(model.samples, id: \.url) { SampleCard(sample: $0, model: model) }
                    }
                }
            }
            .padding(24)
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(Label("Drop to add to your wallpapers", systemImage: "plus.circle.fill")
                        .font(.title2.weight(.semibold))
                        .padding(14).background(.regularMaterial, in: Capsule()))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            guard model.busy == nil else { return false }
            let target = model.target
            Task { @MainActor in
                var urls: [URL] = []
                for p in providers {
                    if let data = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                       let file = URL(dataRepresentation: data, relativeTo: nil) { urls.append(file) }
                }
                if !urls.isEmpty { model.actions.addFiles(urls, target) }
            }
            return true
        }
        .sheet(item: $model.editing) { editing in
            EditorView(file: editing.file, settings: model.settings(of: editing.file)) { model.actions.saveSettings(editing.file, $0) }
        }
        .task {
            await Samples.refreshOnce()
            model.samples = Samples.list
        }
    }

    /// The Lock Screen, chosen separately from the home screen above.
    private var lockScreenRow: some View {
        HStack(alignment: .center, spacing: 18) {
            Thumbnail(file: model.lockScreen, settings: model.lockScreen.map(model.settings(of:)))
                .frame(width: 110, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 4) {
                Text("Lock Screen").font(.caption).foregroundStyle(.secondary)
                Text(model.lockScreen?.deletingPathExtension().lastPathComponent ?? "Not changed by MotionWall")
                    .font(.headline).lineLimit(1)
                Text("Chosen separately from your home screen above. A video shows as a still picture of its first frame.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Menu("Choose…") {
                ForEach(model.collection, id: \.self) { file in
                    Button(file.deletingPathExtension().lastPathComponent) { model.actions.useOnLockScreen(file) }
                }
            }
            .fixedSize()
            .disabled(model.collection.isEmpty)
            if model.hasLockScreenBackup {
                Button("Undo Old Screen Saver Change…") { model.actions.restoreLockScreen() }
                    .help("Earlier versions of MotionWall changed the macOS screen saver. This puts it back.")
                    .disabled(model.busy != nil)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var current: some View {
        HStack(alignment: .center, spacing: 18) {
            Thumbnail(file: model.wallpaper, settings: model.wallpaper.map(model.settings(of:)))
                .frame(width: 220, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 8) {
                if model.displays.count > 1 {
                    Picker("Show on", selection: $model.target) {
                        Text("All Displays").tag(String?.none)
                        ForEach(model.displays) { Text($0.name).tag(String?.some($0.key)) }
                    }
                    .fixedSize()
                    .help("Choose a display to give it a wallpaper of its own")
                }
                if let name = model.wallpaperName {
                    Text(model.isVideo ? "Home screen · Playing" : "Home screen · Picture").font(.caption).foregroundStyle(.secondary)
                    Text(name).font(.title2.weight(.semibold)).lineLimit(1)
                } else {
                    Text("Welcome to MotionWall").font(.title2.weight(.semibold))
                    Text("Choose a video or picture of your own, or try a sample below.")
                        .foregroundStyle(.secondary)
                }
                if model.weatherWallpaper != nil, let sky = model.sky {
                    Text("\(sky.title), so this is your \(sky == .rain ? "rain" : "snow") wallpaper. Choosing another puts yours back until the weather changes.")
                        .font(.callout).foregroundStyle(.secondary)
                } else if model.target == nil && model.displaysDiffer {
                    Text("Your displays show different wallpapers. Choosing one here puts it on all of them.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let busy = model.busy {
                    Label(busy, systemImage: "arrow.down.circle").foregroundStyle(.secondary)
                } else if model.preparingLoop {
                    Label("Preparing the loop…", systemImage: "hourglass").foregroundStyle(.secondary)
                } else if model.savingBattery && !model.paused {
                    Label("Paused to save battery", systemImage: "battery.50percent").foregroundStyle(.secondary)
                }
                HStack {
                    Button("Choose Your Own…") { model.actions.chooseFiles(model.target) }
                        .keyboardShortcut("o")
                        .disabled(model.busy != nil)
                    if let file = model.wallpaper {
                        Button("Edit…") { model.editing = .init(file: file) }
                            .help("Trim it, change its speed, darken it, or show all of it")
                    }
                    if model.isVideo {
                        Button(model.paused ? "Resume" : "Pause") { model.actions.togglePause() }
                    }
                    if model.canGoNext {
                        Button { model.actions.next() } label: { Image(systemName: "forward.fill") }
                            .help("Next wallpaper: your favourites if you have two or more, otherwise all of them")
                            .disabled(model.busy != nil)
                    }
                }
                .controlSize(.large)
                if let file = model.wallpaper, model.isVideo {
                    Picker("Loop", selection: Binding(get: { model.settings(of: file).loop },
                                                      set: { style in model.update(file) { $0.loop = style } })) {
                        ForEach(LoopStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .help("Restart jumps back to the start. Blend fades the end into the start. Forward and Back plays the video backward to its start, so motion never jumps.")
                }
                Text("Any video (such as .mp4 or .mov) or picture (such as .png, .jpg or .heic). You can also drop files on this window or on the menu bar icon.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The Playing or Favourite badges on a card.
private struct CardBadges: View {
    let playing: Bool
    let elsewhere: Bool
    let favourite: Bool

    var body: some View {
        HStack(spacing: 6) {
            if favourite {
                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                    .padding(6).background(.ultraThinMaterial, in: Circle())
            }
            Spacer()
            if playing || elsewhere {
                Label(playing ? "Playing" : "On a display", systemImage: playing ? "checkmark.circle.fill" : "display")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .padding(8)
    }
}

/// The right-click items every wallpaper card shares.
private struct CardMenu: View {
    let file: URL
    @ObservedObject var model: AppModel

    var body: some View {
        Button("Edit…") { model.editing = .init(file: file) }
        let favourite = model.settings(of: file).favourite
        Button(favourite ? "Remove from Favourites" : "Add to Favourites") { model.update(file) { $0.favourite.toggle() } }
        Button("Use as Lock Screen") { model.actions.useOnLockScreen(file) }
        if model.displays.count > 1 {
            Menu("Use On") {
                Button("All Displays") { model.actions.use(file, nil) }
                ForEach(model.displays) { d in Button(d.name) { model.actions.use(file, d.key) } }
            }
            .disabled(model.busy != nil)
        }
    }
}

/// One of your own videos or pictures.
struct YourCard: View {
    let file: URL
    @ObservedObject var model: AppModel
    @State private var hovering = false

    var body: some View {
        let playing = model.isShownHere(file)
        let inUse = model.inUse(file)
        let name = file.deletingPathExtension().lastPathComponent
        Button { model.actions.use(file, model.target) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    Thumbnail(file: file, settings: model.settings(of: file))
                        .aspectRatio(16 / 10, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    CardBadges(playing: playing, elsewhere: inUse, favourite: model.settings(of: file).favourite)
                }
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(playing ? Color.accentColor : .white.opacity(hovering ? 0.35 : 0.08), lineWidth: playing ? 2 : 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline).lineLimit(1)
                    Text(Library.isPicture(file) ? "Picture" : "Video").font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(model.busy != nil || playing)
        .help(playing ? "This is your wallpaper" : "Use \(name)")
        .contextMenu {
            CardMenu(file: file, model: model)
            Divider()
            Button("Remove from MotionWall") { model.actions.removeYours(file) }
                .disabled(inUse)
        }
    }
}

/// A small picture of a library file: the picture itself, or MotionWall's still of the video.
private struct Thumbnail: View {
    let file: URL?
    /// Its settings, so the picture is made again after an edit.
    let settings: WallpaperSettings?
    @State private var image: NSImage?
    private struct Key: Equatable { let file: URL?; let settings: WallpaperSettings? }

    var body: some View {
        // The black box sets the size; the picture fills it as an overlay and is cut to it, so a
        // picture of another shape can't make the thumbnail wider than the space it was given.
        Color.black.overlay {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else if file != nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
            }
        }
        .clipped()
        .task(id: Key(file: file, settings: settings)) {
            guard let file else { image = nil; return }
            guard let source = await DesktopStill.picture(for: file) else { return }
            image = await Task.detached { () -> NSImage? in
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                               kCGImageSourceCreateThumbnailWithTransform: true,
                               kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary
                guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
        }
    }
}

private struct LiveCard: View {
    let kind: LiveWallpaper
    @ObservedObject var model: AppModel
    @State private var hovering = false
    @State private var preview: NSImage?

    var body: some View {
        let file = Library.live.appendingPathComponent("\(kind.title).mwlive")
        let playing = model.isShownHere(file)
        Button { model.actions.use(kind.ensureFile(), model.target) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    Color.black
                        .aspectRatio(16 / 10, contentMode: .fit)
                        .overlay {
                            if let preview { Image(nsImage: preview).resizable().aspectRatio(contentMode: .fill) }
                            else { ProgressView().controlSize(.small) }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    CardBadges(playing: playing, elsewhere: model.inUse(file), favourite: model.live.contains(file) && model.settings(of: file).favourite)
                }
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(playing ? Color.accentColor : .white.opacity(hovering ? 0.35 : 0.08), lineWidth: playing ? 2 : 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.headline)
                    Text(kind.hint).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(kind.summary)
        .contextMenu {
            if model.live.contains(file) {
                let favourite = model.settings(of: file).favourite
                Button(favourite ? "Remove from Favourites" : "Add to Favourites") { model.update(file) { $0.favourite.toggle() } }
                Button("Use as Lock Screen") { model.actions.useOnLockScreen(file) }
            }
        }
        .task { preview = LiveGPU.preview(kind) }
    }
}

private struct SampleCard: View {
    let sample: SampleVideo
    @ObservedObject var model: AppModel
    @State private var hovering = false

    var body: some View {
        let file = Library.samples.appendingPathComponent(sample.fileName)
        let playing = model.isShownHere(file)
        let isDownloaded = model.downloaded.contains(sample.fileName)
        let inUse = model.inUse(file)
        Button { model.actions.playSample(sample, model.target) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    // As in Thumbnail: the box sets the size, the preview only fills it.
                    Color.black
                        .aspectRatio(16 / 10, contentMode: .fit)
                        .overlay {
                            AsyncImage(url: sample.preview) { image in
                                image.resizable().aspectRatio(contentMode: .fill)
                            } placeholder: {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    CardBadges(playing: playing, elsewhere: inUse, favourite: isDownloaded && model.settings(of: file).favourite)
                }
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(playing ? Color.accentColor : .white.opacity(hovering ? 0.35 : 0.08), lineWidth: playing ? 2 : 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(sample.name).font(.headline)
                    Text("\(sample.description) · " + (isDownloaded ? "Downloaded"
                                                                     : "\(Int((Double(sample.bytes) / 1_000_000).rounded())) MB"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(model.busy != nil || playing)
        .help(playing ? "This is your wallpaper" : isDownloaded ? "Use \(sample.name)" : "Download and use \(sample.name)")
        .contextMenu {
            if isDownloaded {
                CardMenu(file: file, model: model)
                Divider()
                Button("Delete Download") { model.actions.deleteDownload(sample) }
                    .disabled(inUse)
            }
        }
    }
}

// MARK: Settings

struct SettingsPane: View {
    @ObservedObject var model: AppModel

    /// Lets you choose an app, and keeps its name and bundle identifier.
    private func addPausingApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose an app"
        panel.message = "The wallpaper will pause while this app is in front."
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  !model.pauseApps.contains(where: { $0.id == id }) else { continue }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            model.pauseApps.append(PausingApp(id: id, name: name))
        }
    }
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("Playback") {
                Toggle("Pause behind full-screen apps", isOn: $model.pauseBehindFullScreen)
                Toggle("Only on the display with the full-screen app", isOn: $model.pauseOnlyThatDisplay)
                    .disabled(!model.pauseBehindFullScreen)
                    .padding(.leading, 18)
            }
            Section {
                ForEach(model.pauseApps) { app in
                    LabeledContent(app.name) {
                        Button("Remove") { model.pauseApps.removeAll { $0.id == app.id } }
                    }
                }
                HStack {
                    Spacer()
                    Button("Add an App…") { addPausingApp() }
                }
            } header: {
                Text("Pause for these apps")
            } footer: {
                Text(model.pausedByApp.map { "Paused now because \($0) is in front." }
                     ?? "The wallpaper pauses while one of these apps is the one in front, for a game or a video editor that needs all your Mac's power. It plays again when you switch away.")
                    .foregroundStyle(.secondary)
            }
            Section {
                ForEach(ShortcutAction.allCases) { action in
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack {
                            Text(action.title)
                            Spacer()
                            ShortcutField(combo: model.shortcuts[action]) { model.setShortcut(action, $0) }
                                .frame(width: 150, height: 24)
                        }
                        if let problem = model.shortcutProblems[action] {
                            Text(problem).font(.callout).foregroundStyle(.red)
                        }
                    }
                }
            } header: {
                Text("Keyboard shortcuts")
            } footer: {
                Text("Work from any app. Click a box and press the keys, including Command, Control or Option. Press Delete to clear one, or Escape to cancel.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Motion") {
                    HStack {
                        Text("Calm").font(.caption).foregroundStyle(.secondary)
                        Slider(value: $model.liveMotion, in: 0...1)
                        Text("Lively").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Interactive wallpapers")
            } footer: {
                Text("How much they drift and how strongly they react to your pointer and clicks. Lower is subtler.")
                    .foregroundStyle(.secondary)
            }
            Section("Battery") {
                Toggle(isOn: $model.pauseInLowPowerMode) {
                    Text("Pause in Low Power Mode")
                    Text("Low Power Mode is in System Settings › Battery.")
                }
                Toggle("Pause on battery power", isOn: $model.pauseOnBattery)
            }
            Section {
                Toggle(isOn: $model.checkForUpdates) {
                    Text("Check for updates")
                    Text("Asks GitHub once a day whether a newer MotionWall is out. It only tells you; it never downloads or installs anything by itself.")
                }
                if let update = model.update {
                    LabeledContent("MotionWall \(update.version) is available") {
                        Button("Download…") { model.actions.openUpdate() }
                    }
                }
                LabeledContent(model.updateStatus ?? (model.checkingForUpdate ? "Checking…" : "")) {
                    Button("Check Now") { model.actions.checkForUpdate() }.disabled(model.checkingForUpdate)
                }
            } header: {
                Text("Updates")
            } footer: {
                if model.update != nil {
                    Text("Quit MotionWall, download the new version and drag it into Applications, replacing the old one. Your wallpapers and settings stay.")
                        .foregroundStyle(.secondary)
                }
            }
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: { on in
                    model.actions.setOpenAtLogin(on)
                    openAtLogin = SMAppService.mainApp.status == .enabled
                }))
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                HStack {
                    Link("Help", destination: projectURL.appendingPathComponent("#readme"))
                    Link("Source code on GitHub", destination: projectURL)
                    Spacer()
                    Button("Quit MotionWall") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            openAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
