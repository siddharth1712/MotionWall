// MotionWall: a video wallpaper for macOS. Lives in the menu bar.

import AppKit
import AVFoundation
import ServiceManagement
import UniformTypeIdentifiers

let projectURL = URL(string: "https://github.com/siddharth1712/MotionWall")!

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [DesktopVideoWindow] = []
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
        widgets = WidgetOverlay()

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
            DispatchQueue.main.async { self.showWelcome() }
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
        if Library.isPicture(video) {
            loop = nil
            loopTarget = nil
            rebuildWindows()                  // closes any video windows
            DesktopStill.setOnScreens(video)
            updateIcon()
            return
        }
        Task { @MainActor in
            let target = SmoothLoop.targetSize()
            let ready = Library.smoothLoop ? SmoothLoop.existing(for: video, target: target) : nil
            do {
                loop = try await makeLoop(url: ready ?? video)
                loopTarget = ready == nil ? nil : target
                rebuildWindows()
                DesktopStill.apply(videoURL: video)
            } catch {
                alert("MotionWall can't play this video", "\(video.lastPathComponent): \(error.localizedDescription)")
                return
            }
            if Library.smoothLoop, ready == nil { renderSmoothLoop(video, target: target) }
        }
    }

    private func renderSmoothLoop(_ video: URL, target: CGSize) {
        loopRender = Task { @MainActor in
            defer { if !Task.isCancelled { loopRender = nil } }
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

    private func rebuildWindows() {
        windows.forEach { $0.close() }
        windows = []
        guard let loop else { return }
        windows = NSScreen.screens.map { DesktopVideoWindow(screen: $0, loop: loop) }
        updatePause()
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
        if let busyMessage { menu.addItem(disabled(busyMessage)) ; menu.addItem(.separator()) }

        let wallpaper = Library.currentWallpaper
        let isVideo = wallpaper.map { !Library.isPicture($0) } ?? false
        if let wallpaper {
            let name = wallpaper.deletingPathExtension().lastPathComponent
            menu.addItem(disabled(isVideo ? "Playing: \(name)" : "Picture: \(name)"))
        } else {
            menu.addItem(disabled("No wallpaper chosen"))
        }
        if loopRender != nil { menu.addItem(disabled("Preparing Smooth Loop…")) }
        menu.addItem(item("Choose Wallpaper…", #selector(chooseWallpaper), key: "o"))
        menu.addItem(samplesMenu())
        if isVideo {
            menu.addItem(item(userPaused ? "Resume" : "Pause", #selector(togglePause), key: "p"))
        }
        menu.addItem(.separator())

        // Playback settings only mean something for a video.
        if isVideo || wallpaper == nil {
            menu.addItem(item("Pause Behind Full-Screen Apps", #selector(toggleFullScreenPause), on: Library.pauseBehindFullScreen))
            let only = item("Only on That Display", #selector(toggleOnlyThatDisplay), on: Library.pauseOnlyThatDisplay)
            only.indentationLevel = 1
            only.isEnabled = Library.pauseBehindFullScreen
            menu.addItem(only)
            menu.addItem(item("Smooth Loop", #selector(toggleSmoothLoop), on: Library.smoothLoop))
        }
        menu.addItem(item("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        menu.addItem(.separator())

        menu.addItem(item("Widgets…", #selector(showWidgets), key: ","))
        if !WidgetStore.shared.widgets.isEmpty {
            menu.addItem(item(WidgetStore.shared.moving ? "Done Moving Widgets" : "Move Widgets",
                              #selector(toggleMovingWidgets)))
        }
        menu.addItem(.separator())

        let lock = NSMenuItem(title: "Lock Screen", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let use = item("Use This Video on the Lock Screen…", #selector(useOnLockScreen))
        use.isEnabled = isVideo && busyMessage == nil
        sub.addItem(use)
        let restore = item("Restore Original Lock Screen…", #selector(restoreLockScreen))
        restore.isEnabled = LockScreenInstaller.real().hasBackup && busyMessage == nil
        sub.addItem(restore)
        lock.submenu = sub
        menu.addItem(lock)
        menu.addItem(.separator())

        menu.addItem(item("Help", #selector(openHelp)))
        menu.addItem(item("About MotionWall", #selector(about)))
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

    // MARK: actions

    @objc private func chooseWallpaper() {
        let panel = NSOpenPanel()
        panel.title = "Choose a video or picture for your wallpaper"
        panel.prompt = "Use as Wallpaper"
        panel.allowedContentTypes = [.movie, .image]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        guard panel.runModal() == .OK, let source = panel.url else { return }
        Task { @MainActor in
            setBusy("Copying \(source.lastPathComponent)…")
            defer { setBusy(nil) }
            do {
                if Library.isPicture(source) {
                    guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
                          CGImageSourceGetCount(image) > 0 else {
                        alert("MotionWall can't open that picture", "Choose a picture such as a .png, .jpg or .heic file."); return
                    }
                } else {
                    let tracks = try await AVURLAsset(url: source).loadTracks(withMediaType: .video)
                    guard !tracks.isEmpty else {
                        alert("That file has no video", "Choose a video such as an .mp4 or .mov, or a picture."); return
                    }
                }
                let video = try await Library.adopt(source)
                userPaused = false
                play(video)
                offerLoginItemOnce()
            } catch {
                alert("MotionWall couldn't use that file", error.localizedDescription)
            }
        }
    }

    // MARK: sample videos

    private func samplesMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Sample Videos", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let playing = Library.currentWallpaper?.lastPathComponent
        for (i, sample) in Samples.list.enumerated() {
            let mb = Int((Double(sample.bytes) / 1_000_000).rounded())
            let entry = item("\(sample.name): \(sample.description) (\(mb) MB)", #selector(playSample(_:)),
                             on: playing == sample.fileName)
            entry.tag = i
            if busyMessage != nil { entry.action = nil }       // one download or copy at a time
            sub.addItem(entry)
        }
        parent.submenu = sub
        Task { @MainActor in await Samples.refreshOnce() }      // picks up new samples for next time
        return parent
    }

    @objc private func playSample(_ sender: NSMenuItem) {
        guard Samples.list.indices.contains(sender.tag) else { return }
        downloadAndPlay(Samples.list[sender.tag])
    }

    private func downloadAndPlay(_ sample: SampleVideo) {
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
                defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
                setBusy("Copying \(sample.name)…")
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

    @objc private func showWidgets() { MainActor.assumeIsolated { WidgetsWindowController.shared.show() } }
    /// Moving starts from the Widgets window, which takes you to the desktop first if a
    /// full-screen app is in front.
    @objc private func toggleMovingWidgets() {
        MainActor.assumeIsolated {
            let store = WidgetStore.shared
            if store.moving { store.moving = false; return }
            WidgetsWindowController.shared.show()
            // Start once the switch to the desktop has finished (show() takes about 0.5 s).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { store.moving = true }
        }
    }

    @objc private func togglePause() { userPaused.toggle(); updatePause() }
    @objc private func toggleFullScreenPause() { Library.pauseBehindFullScreen.toggle(); updatePause() }
    @objc private func toggleOnlyThatDisplay() { Library.pauseOnlyThatDisplay.toggle(); updatePause() }
    @objc private func toggleSmoothLoop() {
        Library.smoothLoop.toggle()
        if let video = Library.currentWallpaper { play(video) }
    }

    @objc private func toggleLogin() {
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

    @objc private func useOnLockScreen() {
        guard let video = Library.currentWallpaper else { return }
        let name = video.deletingPathExtension().lastPathComponent
        guard confirm("Use “\(name)” on the Lock Screen?",
                      """
                      MotionWall adds this video to macOS's wallpaper list and selects it for the Lock Screen \
                      and screen saver. macOS plays it there itself, even when MotionWall isn't running.

                      This takes a minute or two. It changes macOS wallpaper settings that Apple doesn't \
                      document, so a macOS update could undo it. MotionWall saves your current settings first, \
                      so you can choose Lock Screen › Restore Original Lock Screen at any time.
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

    @objc private func restoreLockScreen() {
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

    @objc private func openHelp() { NSWorkspace.shared.open(projectURL.appendingPathComponent("#readme")) }

    @objc private func about() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: NSAttributedString(string: "A video wallpaper for macOS.\n\(projectURL.absoluteString)"),
        ])
    }

    // MARK: first run

    private func showWelcome() {
        guard !Library.hasShownWelcome || Library.currentWallpaper == nil else { return }
        Library.hasShownWelcome = true
        switch choose("Welcome to MotionWall",
                   """
                   MotionWall plays a video behind your desktop icons, on every display and every Space.

                   Choose a video or picture of your own, or try one of MotionWall's sample videos. You can \
                   change it, pause it, or quit any time from the MotionWall icon in the menu bar.
                   """, buttons: ["Choose Wallpaper…", "Try a Sample", "Later"]) {
        case 0: chooseWallpaper()
        case 1: if let first = Samples.list.first { downloadAndPlay(first) }
        default: break
        }
    }

    private func offerLoginItemOnce() {
        guard SMAppService.mainApp.status != .enabled, !UserDefaults.standard.bool(forKey: "askedLogin") else { return }
        UserDefaults.standard.set(true, forKey: "askedLogin")
        if confirm("Open MotionWall at login?",
                   "Your video wallpaper starts by itself whenever you log in. You can change this later from the menu bar.",
                   button: "Open at Login") {
            toggleLogin()
        }
    }

    // MARK: helpers

    private func setBusy(_ message: String?) {
        busyMessage = message
        statusItem.button?.appearsDisabled = message != nil
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    /// Shows an alert with these buttons and returns the index of the one clicked.
    private func choose(_ title: String, _ text: String, buttons: [String]) -> Int {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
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
