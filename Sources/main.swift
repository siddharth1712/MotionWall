// MotionWall: a video wallpaper for macOS. Lives in the menu bar.

import AppKit
import AVFoundation
import ServiceManagement
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var windows: [DesktopWindow] = []
    /// Replaced windows, kept until the new ones are drawing.
    private var retiring: [DesktopWindow] = []
    /// The videos on screen, by wallpaper file. A picture wallpaper is the macOS desktop picture
    /// and has no entry.
    private var showing: [URL: LoopVideo] = [:]
    /// Loop files being rendered while their videos play as they are, by wallpaper file.
    private var renders: [URL: Render] = [:]
    private struct Render { let id = UUID(); let settings: WallpaperSettings; let target: CGSize; let task: Task<Void, Never> }
    /// Bumped by every `showWallpapers`, so an older one that finishes late changes nothing.
    private var showGeneration = 0
    private var windowGeneration = 0
    private var statusItem: NSStatusItem!
    private var checkTimer: Timer?
    private var userPaused = false
    private var hotKeys: HotKeys!
    /// A newer MotionWall on GitHub, once found, and how the last check went.
    private var update: AvailableUpdate?
    private var updateStatus: String?
    private var checkingForUpdate = false
    /// Shown greyed out at the top of the menu while something slow runs.
    private var busyMessage: String?
    private var activity: NSObjectProtocol?
    private var widgets: WidgetOverlay?
    /// Shuffle, light and dark, and the weather.
    private var automatic: Automatic!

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
        if let button = statusItem.button {
            // Drop videos or pictures on the menu bar icon to add them and use the first.
            let drop = FileDropView(frame: button.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onDrop = { [weak self] urls in self?.addFiles(urls, display: nil) }
            button.addSubview(drop)
        }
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
        ws.addObserver(self, selector: #selector(applyDesktopPictures),
                       name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // Pause while the screen is off or the Mac is locked by sleep; resume after.
        for (name, paused) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.screensAsleep = paused; self?.updatePause()
                if paused { self?.showLockPicture(true) }
                else {
                    // Waking to the Lock Screen keeps its picture until you unlock; waking without one doesn't.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        if let self, !self.sessionLocked { self.showLockPicture(false) }
                    }
                }
            }
        }
        // While the Mac is locked the Lock Screen owns every display; macOS leaves other apps'
        // desktop-level windows showing on the second display otherwise.
        let locks = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            locks.addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.screenLocked = locked; self?.updateLock(); self?.updatePause(); self?.showLockPicture(locked)
            }
        }
        // Battery saver: Low Power Mode and the power source.
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.updatePause()
        }
        power.onChange = { [weak self] in self?.updatePause() }
        // Entering full screen animates after those events fire, so also check once a second.
        checkTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updatePause() }
        checkTimer?.tolerance = 0.3

        if Library.setWallpapers.isEmpty {
            // First run: open the Wallpaper section, which welcomes you and offers samples.
            DispatchQueue.main.async { self.showSection(.wallpaper) }
        } else {
            showWallpapers()
        }
        MainActor.assumeIsolated {
            automatic = Automatic()
            automatic.changed = { [weak self] in self?.userPaused = false; self?.showWallpapers() }
            automatic.statusChanged = { [weak self] in self?.syncModel() }
            automatic.start()
            hotKeys = HotKeys()
            hotKeys.pressed = { [weak self] action in
                guard let self else { return }
                switch action {
                case .next: self.nextWallpaper()
                case .pause: self.togglePause()
                case .shuffle: self.automatic.shuffle()
                }
            }
            // A shortcut another app took since last time isn't shown as working.
            // Once a day, a little after launch and then hourly in case the Mac stays awake.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkForUpdate(manual: false) }
            updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                self?.checkForUpdate(manual: false)
            }
            let refused = hotKeys.start()
            if !refused.isEmpty { NSLog("MotionWall: shortcuts macOS refused: \(refused.keys.map(\.rawValue))") }
        }
    }

    // MARK: links

    /// motionwall:// links, for Shortcuts (for example a Focus automation) and other apps:
    /// next, shuffle, pause, resume, and use?name=<a wallpaper's name>. They only switch between
    /// wallpapers you already have, so a link from anywhere can't add or remove anything.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "motionwall" {
            let command = (url.host ?? url.path).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            switch command {
            case "next": nextWallpaper()
            case "shuffle": MainActor.assumeIsolated { automatic.shuffle() }
            case "pause": if !userPaused { togglePause() }
            case "resume", "play": if userPaused { togglePause() }
            case "use":
                guard let name = query.first(where: { $0.name == "name" })?.value,
                      let file = Library.named(name) else {
                    NSLog("MotionWall: no wallpaper is named in \(url.absoluteString)")
                    continue
                }
                use(file, display: nil)
            default:
                NSLog("MotionWall: unknown link \(url.absoluteString)")
            }
        }
    }
    private var screensAsleep = false
    private var screenLocked = false

    private func updateLock() {
        windows.forEach { $0.setCovered(screenLocked) }
        MainActor.assumeIsolated { widgets?.setCovered(screenLocked) }
    }

    // MARK: playback

    /// Shows each display's wallpaper. A picture becomes that display's macOS desktop picture,
    /// with no player running. A video plays its loop file if it's ready; otherwise it plays as
    /// it is while the loop renders in the background, then switches to it. Videos already
    /// playing with the same settings keep playing.
    private func showWallpapers() {
        showGeneration += 1
        let generation = showGeneration
        Task { @MainActor in
            let target = SmoothLoop.targetSize()
            // The menu bar shows the macOS desktop picture behind it, not the video, and macOS takes
            // a moment to change that picture. Change it first, so the menu bar keeps up.
            await DesktopStill.applyToScreens()
            var next: [URL: LoopVideo] = [:]
            var failed: [(URL, Error)] = []
            var seen = Set<URL>()
            for file in NSScreen.screens.compactMap(Library.wallpaper(for:))
            where !Library.isPicture(file) && !Library.isLive(file) && seen.insert(file).inserted {
                let settings = Library.settings(for: file)
                let ready = SmoothLoop.existing(for: file, target: target, settings: settings)
                if let current = showing[file], current.settings == settings {
                    let fits = current.target.map { $0.width >= target.width && $0.height >= target.height } ?? false
                    // Keep it if its loop file is big enough, or if it plays as it is and no loop file is ready yet.
                    if fits || (current.target == nil && ready == nil) { next[file] = current; continue }
                }
                do {
                    next[file] = try await makeLoop(file: file, settings: settings, rendered: ready, target: ready == nil ? nil : target)
                } catch {
                    failed.append((file, error))
                }
            }
            guard generation == showGeneration else { return }
            showing = next
            rebuildWindows()
            updateRenders(target: target)
            syncModel()
            for (file, error) in failed {
                alert("MotionWall can't play this video", "\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    /// Starts rendering the loop file of each video that plays as it is, and stops renders that
    /// are no longer needed. A finished render shows the wallpapers again, which picks it up.
    private func updateRenders(target: CGSize) {
        for (file, render) in renders {
            let stillNeeded = showing[file].map { $0.target == nil && $0.settings == render.settings } ?? false
            if !stillNeeded || render.target != target {
                render.task.cancel()
                renders[file] = nil
            }
        }
        for (file, loop) in showing where loop.target == nil && loop.settings.loop != .plain && renders[file] == nil {
            let settings = loop.settings
            var id: UUID?
            let task = Task { @MainActor in
                var rendered: URL?
                do {
                    rendered = try await SmoothLoop.render(video: file, target: target, settings: settings)
                } catch is CancellationError {
                } catch {
                    // The plain video keeps playing; it just jumps at the loop point.
                    NSLog("MotionWall: couldn't prepare the loop: \(error)")
                }
                guard !Task.isCancelled, renders[file]?.id == id else { return }
                renders[file] = nil
                if rendered != nil { showWallpapers() } else { syncModel() }
            }
            let render = Render(settings: settings, target: target, task: task)
            id = render.id
            renders[file] = render
        }
    }

    @objc private func screensChanged() {
        MainActor.assumeIsolated { widgets?.rebuild() }   // screen notifications arrive on the main thread
        // New or changed displays need windows, desktop pictures and perhaps bigger loop files.
        showWallpapers()
    }

    /// Gives each display a window for its video. Windows already showing the right video stay;
    /// replaced ones keep playing underneath until every new one is drawing, since closing them
    /// first showed the desktop picture, a still of the previous video.
    private func rebuildWindows() {
        windowGeneration += 1
        let generation = windowGeneration
        var kept: [DesktopWindow] = [], fresh: [DesktopWindow] = []
        for screen in NSScreen.screens {
            guard let file = Library.wallpaper(for: screen) else { continue }
            if Library.isLive(file) {
                let settings = Library.settings(for: file)
                if let w = windows.first(where: { ($0 as? LiveWindow)?.shows(file, settings, on: screen) == true }) { kept.append(w) }
                else if let w = LiveWindow(screen: screen, file: file, settings: settings) { fresh.append(w) }
            } else if let loop = showing[file] {
                if let w = windows.first(where: { ($0 as? DesktopVideoWindow)?.shows(loop, on: screen) == true }) { kept.append(w) }
                else { fresh.append(DesktopVideoWindow(screen: screen, loop: loop)) }
            }
        }
        retiring += windows.filter { w in !kept.contains { $0 === w } }
        windows = kept + fresh
        if screenLocked { updateLock() }
        if fresh.isEmpty { closeRetiring() }
        for w in fresh {
            w.onShown = { [weak self] in
                // A newer set of windows, if any, closes the old ones when it is shown instead.
                guard let self, self.windowGeneration == generation, fresh.allSatisfy(\.isShown) else { return }
                self.closeRetiring()
            }
        }
        updatePause()
    }

    private func closeRetiring() {
        retiring.forEach { $0.close() }
        retiring = []
    }

    @objc private func applyDesktopPictures() {
        Task { @MainActor in await DesktopStill.applyToScreens() }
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
        let battery = savingBattery
        for w in windows {
            let behindFullScreen = Library.pauseOnlyThatDisplay ? covered.contains(w.displayID) : !covered.isEmpty
            let hard = userPaused || screensAsleep || screenLocked || behindFullScreen || pausingApp != nil
            if let live = w as? LiveWindow {
                // A frozen interactive wallpaper looks broken, so saving battery slows it down instead.
                live.savingPower = battery
                w.setPaused(hard)
            } else {
                w.setPaused(hard || battery)
            }
        }
        if pausingApp != lastPausingApp {
            lastPausingApp = pausingApp
            syncModel()
        }
        updateIcon()
        if battery != lastSavingBattery {
            lastSavingBattery = battery
            NSLog("MotionWall: battery saver \(battery ? "paused" : "resumed") the video")
            syncModel()
        }
    }

    /// Whether the battery settings pause the video now.
    private var savingBattery: Bool {
        (Library.pauseInLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled)
            || (Library.pauseOnBattery && power.onBattery)
    }
    /// The app in front that you chose to pause the wallpaper for, if there is one.
    private var pausingApp: String? {
        guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return nil }
        return Library.pauseApps.first { $0.id == front }?.name
    }
    private var lastPausingApp: String?
    private var updateTimer: Timer?

    /// Asks GitHub whether a newer MotionWall is out. A check you ask for shows its result in Settings.
    private func checkForUpdate(manual: Bool) {
        guard manual || (UpdateCheck.enabled && UpdateCheck.due), !checkingForUpdate else { return }
        checkingForUpdate = true
        updateStatus = nil
        syncModel()
        Task { @MainActor in
            defer { checkingForUpdate = false; syncModel() }
            do {
                update = try await UpdateCheck.fetch()
                UpdateCheck.lastCheck = Date()
                updateStatus = update == nil ? "You have the latest version (\(UpdateCheck.current))." : nil
            } catch {
                // A failed automatic check stays quiet and tries again later.
                if manual { updateStatus = "Couldn't check for updates: \(error.localizedDescription)" }
            }
        }
    }

    @objc private func openUpdatePage() {
        if let update { NSWorkspace.shared.open(update.page) }
    }
    private let power = PowerSource()
    private var lastSavingBattery = false

    private func updateIcon() {
        let paused = windows.isEmpty ? Library.setWallpapers.isEmpty : windows.allSatisfy(\.isPaused)
        statusItem?.button?.image = Mark.menuBarImage(paused: paused)
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let screens = NSScreen.screens
        let shown = screens.map { Library.wallpaper(for: $0) }
        func label(_ file: URL) -> String {
            (Library.isPicture(file) ? "Picture: " : Library.isLive(file) ? "Interactive: " : "Playing: ") + file.deletingPathExtension().lastPathComponent
        }
        if Set(shown.compactMap { $0 }).count > 1 {
            for (screen, file) in zip(screens, shown) {
                menu.addItem(disabled("\(screen.localizedName): " + (file.map { $0.deletingPathExtension().lastPathComponent } ?? "none")))
            }
        } else if let file = shown.compactMap({ $0 }).first {
            menu.addItem(disabled(label(file)))
        } else {
            menu.addItem(disabled("No wallpaper chosen"))
        }
        if Library.weatherWallpaper != nil, let sky = MainActor.assumeIsolated({ automatic?.sky }), sky != .clear {
            menu.addItem(disabled("\(sky.title), so showing your \(sky == .rain ? "rain" : "snow") wallpaper"))
        }
        if let busyMessage { menu.addItem(disabled(busyMessage)) }
        else if !renders.isEmpty { menu.addItem(disabled("Preparing the loop…")) }
        else if !windows.isEmpty, !userPaused, let app = pausingApp { menu.addItem(disabled("Paused while \(app) is in front")) }
        else if !windows.isEmpty, savingBattery, !userPaused { menu.addItem(disabled("Paused to save battery")) }
        if !windows.isEmpty {
            menu.addItem(item(userPaused ? "Resume" : "Pause", #selector(togglePause), key: "p"))
        }
        if Library.collection.count >= 2 {
            menu.addItem(item("Next Wallpaper", #selector(nextWallpaper), key: "n"))
        }
        menu.addItem(.separator())
        if let update { menu.addItem(item("Update Available: \(update.version)…", #selector(openUpdatePage))) }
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
                chooseFiles: { [weak self] display in self?.chooseFiles(display: display) },
                addFiles: { [weak self] urls, display in self?.addFiles(urls, display: display) },
                use: { [weak self] file, display in self?.use(file, display: display) },
                playSample: { [weak self] sample, display in self?.downloadAndUse(sample, display: display) },
                deleteDownload: { [weak self] in Samples.deleteDownload($0); self?.syncModel() },
                removeYours: { [weak self] in Library.remove($0); self?.syncModel() },
                saveSettings: { [weak self] file, settings in self?.saveSettings(settings, for: file) },
                saveAutomatic: { [weak self] settings in
                    AutomaticSettings.saved = settings
                    self?.automatic.settingsChanged()
                    self?.syncModel()
                },
                togglePause: { [weak self] in self?.togglePause() },
                next: { [weak self] in self?.nextWallpaper() },
                shuffle: { [weak self] in MainActor.assumeIsolated { self?.automatic.shuffle() } },
                playbackSettingsChanged: { [weak self] in self?.updatePause() },
                checkForUpdate: { [weak self] in self?.checkForUpdate(manual: true) },
                openUpdate: { [weak self] in self?.openUpdatePage() },
                setShortcuts: { [weak self] combos in MainActor.assumeIsolated { self?.hotKeys.set(combos) ?? [:] } },
                useOnLockScreen: { [weak self] in self?.useOnLockScreen($0) },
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
            m.mainWallpaper = Library.currentWallpaper
            m.weatherWallpaper = Library.weatherWallpaper
            m.lockScreen = Library.file(forKey: Library.lockScreenKey)
            m.hasLockScreenBackup = LockScreenInstaller.real().hasBackup
            m.automatic = AutomaticSettings.saved
            m.sky = automatic?.sky
            m.weatherProblem = automatic?.weatherProblem
            m.displays = NSScreen.screens.map { AppModel.Display(key: Library.displayKey($0), name: $0.localizedName) }
            if let t = m.target, !m.displays.contains(where: { $0.key == t }) { m.target = nil }
            m.ownWallpapers = Library.ownWallpapers
            m.paused = userPaused
            m.busy = busyMessage
            m.preparingLoop = !renders.isEmpty
            m.downloaded = Set(Samples.list.compactMap { Samples.downloaded($0)?.lastPathComponent })
            m.yours = Library.yours
            m.live = Library.liveFiles
            m.settings = Dictionary((Library.collection + Library.setWallpapers).map { ($0.standardizedFileURL, Library.settings(for: $0)) },
                                    uniquingKeysWith: { a, _ in a })
            m.savingBattery = savingBattery
            m.pausedByApp = pausingApp
            m.update = update
            m.updateStatus = updateStatus
            m.checkingForUpdate = checkingForUpdate
        }
    }

    // MARK: actions

    private func chooseFiles(display: String?) {
        let panel = NSOpenPanel()
        panel.title = "Choose videos or pictures for your wallpaper"
        panel.prompt = "Use as Wallpaper"
        panel.message = "Choose more than one to add them all to your wallpapers. The first becomes your wallpaper."
        panel.allowedContentTypes = [.movie, .image]
        panel.allowsMultipleSelection = true
        NSApp.activate()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        addFiles(panel.urls, display: display)
    }

    /// Adds videos and pictures to your wallpapers, and makes the first that works the wallpaper
    /// of `display` (or every display). Used by Choose, and by dropping files on the window or
    /// the menu bar icon.
    private func addFiles(_ sources: [URL], display: String?) {
        guard busyMessage == nil else { return }
        Task { @MainActor in
            defer { setBusy(nil) }
            var first: URL?
            var problems: [String] = []
            for source in sources {
                setBusy("Preparing \(source.lastPathComponent)…")
                do {
                    // Unusual picture formats become HEIC and animated pictures become videos, in a
                    // temporary folder that's removed once MotionWall has its own copy.
                    let prepared = try await WallpaperFormats.prepare(source)
                    let file: URL
                    switch prepared { case .picture(let url), .video(let url): file = url }
                    defer { if file != source { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
                    let added = try await Library.add(file)
                    if first == nil {
                        first = added
                        use(added, display: display)
                    }
                } catch {
                    problems.append("\(source.lastPathComponent): \(error.localizedDescription)")
                }
            }
            syncModel()
            if !problems.isEmpty {
                alert(problems.count == 1 ? "MotionWall couldn't use that file" : "MotionWall couldn't use some files",
                      problems.joined(separator: "\n\n"))
            }
            if first != nil { offerLoginItemOnce() }
        }
    }

    /// Makes a file in your library or a downloaded sample the wallpaper of `display` (or every
    /// display). No copying, so it's instant.
    private func use(_ file: URL, display: String?) {
        MainActor.assumeIsolated { automatic?.userChose() }
        Library.use(file, display: display)
        userPaused = false
        showWallpapers()
    }

    private func saveSettings(_ settings: WallpaperSettings, for file: URL) {
        guard settings != Library.settings(for: file) else { return }
        Library.setSettings(settings, for: file)
        if Library.isInUse(file) { showWallpapers() } else { syncModel() }
    }

    /// Moves every display on to the next wallpaper: your favourites if you have two or more,
    /// otherwise everything you have.
    @objc private func nextWallpaper() {
        MainActor.assumeIsolated { automatic?.userChose() }
        let own = Library.ownWallpapers
        if own.isEmpty {
            if let next = Library.next(after: Library.currentWallpaper) { use(next, display: nil) }
            return
        }
        for screen in NSScreen.screens {
            let key = Library.displayKey(screen)
            if let next = Library.next(after: Library.wallpaper(forDisplay: key)) { Library.use(next, display: key) }
        }
        userPaused = false
        showWallpapers()
    }

    private func downloadAndUse(_ sample: SampleVideo, display: String?) {
        if let file = Samples.downloaded(sample) {          // downloaded before: no waiting
            use(file, display: display)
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
                use(file, display: display)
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

    /// Chooses the wallpaper the Lock Screen shows. macOS draws the Lock Screen from the desktop
    /// picture, so MotionWall swaps this one in while the Mac is locked (or its screens sleep)
    /// and puts the home picture back afterwards. A video shows as a still of its first frame.
    private func useOnLockScreen(_ chosen: URL?) {
        guard let file = chosen ?? lockScreenVideo else { return }
        Library.lockScreenKey = Library.key(for: file)
        syncModel()
    }

    /// Whether the session is locked right now.
    private var sessionLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Puts the Lock Screen wallpaper in as the desktop picture, or the home pictures back.
    private func showLockPicture(_ on: Bool) {
        Task { @MainActor in
            DesktopStill.holdingLockPicture = false
            if on, let file = Library.file(forKey: Library.lockScreenKey), let picture = await DesktopStill.picture(for: file) {
                for screen in NSScreen.screens { DesktopStill.set(picture, on: screen, fit: Library.settings(for: file).fit) }
                DesktopStill.holdingLockPicture = true
            } else if !on {
                await DesktopStill.applyToScreens()
            }
        }
    }

    private func restoreLockScreen() {
        guard confirm("Restore your original Lock Screen?",
                      "An earlier MotionWall changed the screen saver settings in macOS. This puts back the ones it saved first and removes its video from macOS's wallpaper list. Your Lock Screen choice here is kept.",
                      button: "Restore") else { return }
        do {
            try LockScreenInstaller.real().restore()
            syncModel()
            Task { @MainActor in await DesktopStill.applyToScreens() }
            alert("Restored", "Your original screen saver settings are back.")
        } catch {
            alert("MotionWall couldn't restore the Lock Screen", "\(error)")
        }
    }

    /// The video the Lock Screen gets: the wallpaper of the display with the menu bar.
    private var lockScreenVideo: URL? {
        NSScreen.screens.first.flatMap(Library.wallpaper(for:)).flatMap { Library.isPicture($0) ? nil : $0 }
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

/// Accepts videos and pictures dropped on the menu bar icon. Clicks pass through to the icon.
final class FileDropView: NSView {
    var onDrop: ([URL]) -> Void = { _ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func files(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { url in
            UTType(filenameExtension: url.pathExtension).map { $0.conforms(to: .movie) || $0.conforms(to: .image) } ?? false
        }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { files(sender).isEmpty ? [] : .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { files(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = files(sender)
        guard !urls.isEmpty else { return false }
        onDrop(urls)
        return true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
