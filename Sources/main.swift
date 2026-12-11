// MotionWall: a video wallpaper for macOS. Lives in the menu bar.

import AppKit
import AVFoundation
import ServiceManagement
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [DesktopVideoWindow] = []
    /// Replaced windows, kept until the new ones are drawing.
    private var retiring: [DesktopVideoWindow] = []
    private var loop: LoopVideo?
    private var statusItem: NSStatusItem!
    private var checkTimer: Timer?
    private var userPaused = false
    /// Shown greyed out at the top of the menu while something slow runs.
    private var busyMessage: String?
    private var activity: NSObjectProtocol?
    private var widgets: WidgetOverlay?
    /// Renders the Smooth Loop file for the current video while the plain video plays.
    private var loopRender: Task<Void, Never>?
    /// The display size the playing Smooth Loop was rendered for; nil while playing the plain video.
    private var loopTarget: CGSize?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy (for example opened by hand while the login item runs) hands over and quits.
        let me = ProcessInfo.processInfo.processIdentifier
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first(where: { $0.processIdentifier != me }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }
        // Keep macOS from App-Napping a background app, which delays redraws.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep], reason: "Playing the video wallpaper")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        WidgetFonts.registerAll()
        Library.keepSampleCopies(of: Samples.builtIn)
        widgets = WidgetOverlay()
        connectWindow()

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(self, selector: #selector(updatePauseSoon), name: name, object: nil)
        }
        // macOS keeps a desktop picture per Space; give each Space the still when you reach it.
        ws.addObserver(self, selector: #selector(applyDesktopStill),
                       name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // Pause while the screen is off or the Mac is locked by sleep; resume after.
        for (name, paused) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.screensAsleep = paused; self?.updatePause()
            }
        }
        // Entering full screen animates after those events fire, so also check once a second.
        checkTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updatePause() }
        checkTimer?.tolerance = 0.3

        if let video = Library.currentWallpaper {
            play(video)
        } else {
            // First run: open the Wallpaper section, which welcomes you and offers samples.
            DispatchQueue.main.async { self.showSection(.wallpaper) }
        }
    }
    private var screensAsleep = false

    // MARK: playback

    /// Shows the wallpaper. A picture becomes the macOS desktop picture, with no player running.
    /// A video plays its Smooth Loop file if it's ready; otherwise it plays as it is while the
    /// loop renders in the background, then switches to it.
    private func play(_ video: URL) {
        loopRender?.cancel()
        loopRender = nil
        defer { syncModel() }
        if Library.isPicture(video) {
            loop = nil
            loopTarget = nil
            DesktopStill.setOnScreens(video)  // first, so closing the video reveals the new picture
            rebuildWindows()                  // closes any video windows
            updateIcon()
            return
        }
        Task { @MainActor in
            let target = SmoothLoop.targetSize()
            let ready = Library.smoothLoop ? SmoothLoop.existing(for: video, target: target) : nil
            // The menu bar shows the macOS desktop picture behind it, not the video, and macOS takes
            // a moment to change that picture. Change it first, so the menu bar keeps up.
            if let still = await DesktopStill.still(for: video) { DesktopStill.setOnScreens(still) }
            do {
                loop = try await makeLoop(url: ready ?? video)
                loopTarget = ready == nil ? nil : target
                rebuildWindows()
            } catch {
                alert("MotionWall can't play this video", "\(video.lastPathComponent): \(error.localizedDescription)")
                return
            }
            if Library.smoothLoop, ready == nil { renderSmoothLoop(video, target: target) }
        }
    }

    private func renderSmoothLoop(_ video: URL, target: CGSize) {
        defer { syncModel() }
        loopRender = Task { @MainActor in
            defer { if !Task.isCancelled { loopRender = nil; syncModel() } }
            do {
                guard let file = try await SmoothLoop.render(video: video, target: target),
                      !Task.isCancelled, Library.smoothLoop, Library.currentWallpaper == video else { return }
                loop = try await makeLoop(url: file)
                loopTarget = target
                rebuildWindows()
            } catch is CancellationError {
            } catch {
                // The plain video keeps playing; it just jumps at the loop point.
                NSLog("MotionWall: couldn't prepare the smooth loop: \(error)")
            }
        }
    }

    @objc private func screensChanged() {
        rebuildWindows()
        MainActor.assumeIsolated { widgets?.rebuild() }   // screen notifications arrive on the main thread
        applyDesktopStill()                               // a newly connected display has its own desktop picture
        // A bigger display needs a bigger Smooth Loop; a smaller one shows the current one fine.
        let target = MainActor.assumeIsolated { SmoothLoop.targetSize() }
        if let video = Library.currentWallpaper, Library.smoothLoop, let loopTarget,
           target.width > loopTarget.width || target.height > loopTarget.height {
            play(video)
        }
    }

    /// Replaces the video windows. The old ones keep playing underneath until every new one is
    /// drawing; closing them first showed the desktop picture, a still of the previous video.
    private func rebuildWindows() {
        retiring += windows
        windows = []
        guard let loop else { closeRetiring(); return }
        let fresh = NSScreen.screens.map { DesktopVideoWindow(screen: $0, loop: loop) }
        windows = fresh
        for w in fresh {
            w.onShown = { [weak self] in
                // A newer set of windows, if any, closes the old ones when it is shown instead.
                guard let self, self.windows.elementsEqual(fresh, by: ===), fresh.allSatisfy(\.isShown) else { return }
                self.closeRetiring()
            }
        }
        updatePause()
    }

    private func closeRetiring() {
        retiring.forEach { $0.close() }
        retiring = []
    }

    @objc private func applyDesktopStill() {
        guard let wallpaper = Library.currentWallpaper else { return }
        if Library.isPicture(wallpaper) { DesktopStill.setOnScreens(wallpaper) }
        else if loop != nil { DesktopStill.apply(videoURL: wallpaper) }
    }

    /// The window list lags the swipe animation slightly, so check now and a few more times.
    @objc private func updatePauseSoon() {
        updatePause()
        for delay in [0.1, 0.25, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.updatePause() }
        }
    }

    private func updatePause() {
        let covered = Library.pauseBehindFullScreen ? FullscreenDetector.coveredDisplays() : []
        for w in windows {
            let behindFullScreen = Library.pauseOnlyThatDisplay ? covered.contains(w.displayID) : !covered.isEmpty
            w.setPaused(userPaused || screensAsleep || behindFullScreen)
        }
        updateIcon()
    }

    private func updateIcon() {
        let picture = Library.currentWallpaper.map(Library.isPicture) ?? false
        let paused = !picture && (windows.isEmpty || windows.allSatisfy(\.isPaused))
        statusItem?.button?.image = Mark.menuBarImage(paused: paused)
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let wallpaper = Library.currentWallpaper
        let isVideo = wallpaper.map { !Library.isPicture($0) } ?? false
        if let wallpaper {
            let name = wallpaper.deletingPathExtension().lastPathComponent
            menu.addItem(disabled(isVideo ? "Playing: \(name)" : "Picture: \(name)"))
        } else {
            menu.addItem(disabled("No wallpaper chosen"))
        }
        if let busyMessage { menu.addItem(disabled(busyMessage)) }
        else if loopRender != nil { menu.addItem(disabled("Preparing Smooth Loop…")) }
        if isVideo {
            menu.addItem(item(userPaused ? "Resume" : "Pause", #selector(togglePause), key: "p"))
        }
        menu.addItem(.separator())
        menu.addItem(item("Wallpaper…", #selector(showWallpaper), key: "o"))
        menu.addItem(item("Widgets…", #selector(showWidgets)))
        menu.addItem(item("Settings…", #selector(showSettings), key: ","))
        if MainActor.assumeIsolated({ WidgetStore.shared.moving }) {
            menu.addItem(item("Done Moving Widgets", #selector(stopMovingWidgets)))
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit MotionWall", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
    }

    private func item(_ title: String, _ action: Selector, key: String = "", on: Bool? = nil, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = target ?? self
        if let on { i.state = on ? .on : .off }
        return i
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    // MARK: the window

    private func showSection(_ section: AppSection) {
        MainActor.assumeIsolated { AppWindowController.shared.show(section) }
    }
    @objc private func showWallpaper() { showSection(.wallpaper) }
    @objc private func showWidgets() { showSection(.widgets) }
    @objc private func showSettings() { showSection(.settings) }
    @objc private func stopMovingWidgets() { MainActor.assumeIsolated { WidgetStore.shared.moving = false } }

    /// Gives the window the app's actions. Everything here runs on the main thread.
    private func connectWindow() {
        MainActor.assumeIsolated {
            AppModel.shared.actions = AppModel.Actions(
                chooseOwn: { [weak self] in self?.chooseWallpaper() },
                playSample: { [weak self] in self?.downloadAndPlay($0) },
                deleteDownload: { [weak self] in Samples.deleteDownload($0); self?.syncModel() },
                togglePause: { [weak self] in self?.togglePause() },
                playbackSettingsChanged: { [weak self] in self?.updatePause() },
                smoothLoopChanged: { [weak self] in
                    if let video = Library.currentWallpaper { self?.play(video) }
                },
                useOnLockScreen: { [weak self] in self?.useOnLockScreen() },
                restoreLockScreen: { [weak self] in self?.restoreLockScreen() },
                setOpenAtLogin: { [weak self] on in
                    if on != (SMAppService.mainApp.status == .enabled) { self?.toggleLogin() }
                })
        }
        syncModel()
    }

    /// Copies what the window shows from the app's state.
    private func syncModel() {
        MainActor.assumeIsolated {
            let m = AppModel.shared
            m.wallpaper = Library.currentWallpaper
            m.paused = userPaused
            m.busy = busyMessage
            m.preparingLoop = loopRender != nil
            m.downloaded = Set(Samples.list.compactMap { Samples.downloaded($0)?.lastPathComponent })
        }
    }

    // MARK: actions

    private func chooseWallpaper() {
        let panel = NSOpenPanel()
        panel.title = "Choose a video or picture for your wallpaper"
        panel.prompt = "Use as Wallpaper"
        panel.allowedContentTypes = [.movie, .image]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        guard panel.runModal() == .OK, let source = panel.url else { return }
        Task { @MainActor in
            setBusy("Preparing \(source.lastPathComponent)…")
            defer { setBusy(nil) }
            do {
                // Unusual picture formats become HEIC and animated pictures become videos, in a
                // temporary folder that's removed once MotionWall has its own copy.
                let prepared = try await WallpaperFormats.prepare(source)
                let file: URL
                switch prepared { case .picture(let url), .video(let url): file = url }
                defer { if file != source { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
                let video = try await Library.adopt(file)
                userPaused = false
                play(video)
                offerLoginItemOnce()
            } catch {
                alert("MotionWall couldn't use that file", error.localizedDescription)
            }
        }
    }

    private func downloadAndPlay(_ sample: SampleVideo) {
        if let file = Samples.downloaded(sample) {          // downloaded before: no waiting
            Task { @MainActor in
                do {
                    let video = try await Library.adopt(file)
                    userPaused = false
                    play(video)
                } catch {
                    alert("MotionWall couldn't use \(sample.name)", error.localizedDescription)
                }
            }
            return
        }
        Task { @MainActor in
            setBusy("Downloading \(sample.name)…")
            defer { setBusy(nil) }
            do {
                nonisolated(unsafe) let me = self      // progress arrives on the main thread
                let file = try await Samples.download(sample) { fraction in
                    DispatchQueue.main.async {
                        me.setBusy("Downloading \(sample.name)… \(Int(fraction * 100))%")
                    }
                }
                let video = try await Library.adopt(file)
                userPaused = false
                play(video)
                offerLoginItemOnce()
            } catch {
                alert("MotionWall couldn't download \(sample.name)",
                      "\(error.localizedDescription)\n\nCheck your internet connection and try again.")
            }
        }
    }

    @objc private func togglePause() { userPaused.toggle(); updatePause(); syncModel() }

    private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            alert("MotionWall couldn't change Open at Login", error.localizedDescription)
        }
        if service.status == .requiresApproval {
            alert("Allow MotionWall in Login Items",
                  "macOS needs your OK. In the window that opens, turn on MotionWall under “Open at Login”.")
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private func useOnLockScreen() {
        guard let video = Library.currentWallpaper else { return }
        let name = video.deletingPathExtension().lastPathComponent
        guard confirm("Use “\(name)” on the Lock Screen?",
                      """
                      MotionWall adds this video to macOS's wallpaper list and selects it for the Lock Screen \
                      and screen saver. macOS plays it there itself, even when MotionWall isn't running.

                      This takes a minute or two. It changes macOS wallpaper settings that Apple doesn't \
                      document, so a macOS update could undo it. MotionWall saves your current settings first, \
                      so you can restore it at any time in Settings › Lock Screen.
                      """, button: "Use on Lock Screen") else { return }
        Task { @MainActor in
            defer { setBusy(nil) }
            do {
                try await LockScreenInstaller.real().install(video: video) { step in
                    Task { @MainActor in self.setBusy("Lock Screen: \(step)") }
                }
                DesktopStill.apply(videoURL: video)    // the desktop keeps showing MotionWall's still
                alert("Done", "Lock your Mac (Control-Command-Q) to see “\(name)” on the Lock Screen.")
            } catch {
                alert("MotionWall couldn't set the Lock Screen", "\(error)")
            }
        }
    }

    private func restoreLockScreen() {
        guard confirm("Restore your original Lock Screen?",
                      "This puts back the wallpaper settings MotionWall saved before it first changed the Lock Screen, and removes MotionWall's video from macOS's wallpaper list.",
                      button: "Restore") else { return }
        do {
            try LockScreenInstaller.real().restore()
            if let video = Library.currentWallpaper, loop != nil { DesktopStill.apply(videoURL: video) }
            alert("Restored", "Your original Lock Screen is back.")
        } catch {
            alert("MotionWall couldn't restore the Lock Screen", "\(error)")
        }
    }

    private func offerLoginItemOnce() {
        guard SMAppService.mainApp.status != .enabled, !UserDefaults.standard.bool(forKey: "askedLogin") else { return }
        UserDefaults.standard.set(true, forKey: "askedLogin")
        if confirm("Open MotionWall at login?",
                   "Your video wallpaper starts by itself whenever you log in. You can change this later in Settings.",
                   button: "Open at Login") {
            toggleLogin()
        }
    }

    // MARK: helpers

    private func setBusy(_ message: String?) {
        busyMessage = message
        statusItem.button?.appearsDisabled = message != nil
        syncModel()
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    private func confirm(_ title: String, _ text: String, button: String) -> Bool {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
