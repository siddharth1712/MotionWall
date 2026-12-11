// The MotionWall window: Wallpaper, Widgets and Settings in one place, so the menu bar menu can
// stay short.

import AppKit
import ServiceManagement
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case wallpaper, widgets, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wallpaper: return "Wallpaper"
        case .widgets: return "Widgets"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .wallpaper: return "photo.on.rectangle"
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
        var chooseOwn: () -> Void = {}
        var playSample: (SampleVideo) -> Void = { _ in }
        var deleteDownload: (SampleVideo) -> Void = { _ in }
        var togglePause: () -> Void = {}
        var playbackSettingsChanged: () -> Void = {}
        var smoothLoopChanged: () -> Void = {}
        var useOnLockScreen: () -> Void = {}
        var restoreLockScreen: () -> Void = {}
        var setOpenAtLogin: (Bool) -> Void = { _ in }
    }
    var actions = Actions()

    @Published var section = AppSection.wallpaper
    @Published var wallpaper: URL?
    @Published var paused = false
    /// What slow thing is running (copying, downloading, the Lock Screen), if anything.
    @Published var busy: String?
    @Published var preparingLoop = false
    @Published var samples = Samples.list
    /// File names of the samples already downloaded.
    @Published var downloaded: Set<String> = []

    @Published var pauseBehindFullScreen = Library.pauseBehindFullScreen {
        didSet { Library.pauseBehindFullScreen = pauseBehindFullScreen; actions.playbackSettingsChanged() }
    }
    @Published var pauseOnlyThatDisplay = Library.pauseOnlyThatDisplay {
        didSet { Library.pauseOnlyThatDisplay = pauseOnlyThatDisplay; actions.playbackSettingsChanged() }
    }
    @Published var smoothLoop = Library.smoothLoop {
        didSet { Library.smoothLoop = smoothLoop; actions.smoothLoopChanged() }
    }

    var isVideo: Bool { wallpaper.map { !Library.isPicture($0) } ?? false }
    var wallpaperName: String? { wallpaper?.deletingPathExtension().lastPathComponent }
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
            case .widgets: WidgetsView(store: widgets)
            case .settings: SettingsPane(model: model)
            }
        }
    }
}

// MARK: Wallpaper

struct WallpaperPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                current
                VStack(alignment: .leading, spacing: 12) {
                    Text("Sample videos").font(.title3.weight(.semibold))
                    Text("Click one to make it your wallpaper. Each downloads once; right-click a downloaded one to delete it.")
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                        ForEach(model.samples, id: \.url) { SampleCard(sample: $0, model: model) }
                    }
                }
            }
            .padding(24)
        }
        .task {
            await Samples.refreshOnce()
            model.samples = Samples.list
        }
    }

    private var current: some View {
        HStack(alignment: .center, spacing: 18) {
            DesktopPreview(wallpaper: model.wallpaper)
                .frame(width: 220, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08)))
            VStack(alignment: .leading, spacing: 8) {
                if let name = model.wallpaperName {
                    Text(model.isVideo ? "Playing" : "Picture").font(.caption).foregroundStyle(.secondary)
                    Text(name).font(.title2.weight(.semibold)).lineLimit(1)
                } else {
                    Text("Welcome to MotionWall").font(.title2.weight(.semibold))
                    Text("Choose a video or picture of your own, or try a sample below.")
                        .foregroundStyle(.secondary)
                }
                if let busy = model.busy {
                    Label(busy, systemImage: "arrow.down.circle").foregroundStyle(.secondary)
                } else if model.preparingLoop {
                    Label("Preparing Smooth Loop…", systemImage: "hourglass").foregroundStyle(.secondary)
                }
                HStack {
                    Button("Choose Your Own…") { model.actions.chooseOwn() }
                        .keyboardShortcut("o")
                        .controlSize(.large)
                        .disabled(model.busy != nil)
                    if model.isVideo {
                        Button(model.paused ? "Resume" : "Pause") { model.actions.togglePause() }
                            .controlSize(.large)
                    }
                }
                Text("Any video (such as .mp4 or .mov) or picture (such as .png, .jpg or .heic).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

/// The current desktop picture: MotionWall's still of the video, or the picture itself.
private struct DesktopPreview: View {
    let wallpaper: URL?

    var body: some View {
        let url = NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        ZStack {
            Color.black
            if wallpaper != nil, let url, let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary)
            }
        }
        .id(wallpaper)
    }
}

private struct SampleCard: View {
    let sample: SampleVideo
    @ObservedObject var model: AppModel
    @State private var hovering = false

    var body: some View {
        let playing = model.wallpaper?.lastPathComponent == sample.fileName
        let isDownloaded = model.downloaded.contains(sample.fileName)
        Button { model.actions.playSample(sample) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    AsyncImage(url: sample.preview) { image in
                        image.resizable().aspectRatio(contentMode: .fill)
                    } placeholder: {
                        Color.black.overlay(ProgressView().controlSize(.small))
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    if playing {
                        Label("Playing", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(8)
                    }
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
                Button("Delete Download") { model.actions.deleteDownload(sample) }
                    .disabled(playing)
            }
        }
    }
}

// MARK: Settings

struct SettingsPane: View {
    @ObservedObject var model: AppModel
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var hasLockScreenBackup = LockScreenInstaller.real().hasBackup

    var body: some View {
        Form {
            Section("Playback") {
                Toggle("Pause behind full-screen apps", isOn: $model.pauseBehindFullScreen)
                Toggle("Only on the display with the full-screen app", isOn: $model.pauseOnlyThatDisplay)
                    .disabled(!model.pauseBehindFullScreen)
                    .padding(.leading, 18)
                Toggle(isOn: $model.smoothLoop) {
                    Text("Smooth Loop")
                    Text("Blends the end of the video into its start so it doesn't jump. Turn off for videos that already loop perfectly.")
                }
            }
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: { on in
                    model.actions.setOpenAtLogin(on)
                    openAtLogin = SMAppService.mainApp.status == .enabled
                }))
            }
            Section {
                LabeledContent("Use the current video on the Lock Screen and screen saver") {
                    Button("Use on Lock Screen…") { model.actions.useOnLockScreen() }
                        .disabled(!model.isVideo || model.busy != nil)
                }
                LabeledContent("Put back the Lock Screen you had before") {
                    Button("Restore…") {
                        model.actions.restoreLockScreen()
                        hasLockScreenBackup = LockScreenInstaller.real().hasBackup
                    }
                    .disabled(!hasLockScreenBackup || model.busy != nil)
                }
            } header: {
                Text("Lock Screen")
            } footer: {
                if !model.isVideo { Text("Available when your wallpaper is a video.").foregroundStyle(.secondary) }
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
            hasLockScreenBackup = LockScreenInstaller.real().hasBackup
        }
    }
}
