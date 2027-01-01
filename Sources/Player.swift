// Playback: one borderless window per screen, just above the desktop picture and below the
// desktop icons, playing the video in a seamless loop.

import AppKit
import AVFoundation

/// One window and looping player for one screen.
final class DesktopVideoWindow {
    let window: NSWindow
    let displayID: CGDirectDisplayID
    private let player = AVQueuePlayer()
    private let looper: AVPlayerLooper
    private let loop: LoopVideo
    /// A still frame under the video. macOS can drop a video layer's picture while the window
    /// is hidden (another Space, a full-screen app); this shows instead of black until the
    /// video draws again.
    private let posterLayer = CALayer()
    private let maxPosterSize: CGSize
    private(set) var isPaused = false
    /// True once the video is drawing and the window has faded in.
    private(set) var isShown = false
    /// Called once, when `isShown` becomes true.
    var onShown: (() -> Void)?
    private var readyObservation: NSKeyValueObservation?

    /// Just above the desktop picture, below the desktop icons.
    static let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)

    /// Whether this window shows `loop` on `screen` as it is now, so it can be kept.
    func shows(_ loop: LoopVideo, on screen: NSScreen) -> Bool {
        self.loop === loop && displayID == screen.displayID && window.frame == screen.frame
    }

    init(screen: NSScreen, loop: LoopVideo) {
        displayID = screen.displayID
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless,
                          backing: .buffered, defer: false, screen: screen)
        window.setFrame(screen.frame, display: true)
        window.isReleasedWhenClosed = false
        window.level = Self.level
        window.ignoresMouseEvents = true          // clicks go through to the desktop and its icons
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        // On every Space, fixed in Mission Control, left out of Cmd-`, allowed next to full-screen apps.
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.canHide = false

        self.loop = loop
        maxPosterSize = CGSize(width: screen.frame.width * screen.backingScaleFactor,
                               height: screen.frame.height * screen.backingScaleFactor)
        let item = AVPlayerItem(asset: loop.asset)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false   // a wallpaper must not keep the screen awake
        looper = AVPlayerLooper(player: player, templateItem: item)

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        posterLayer.frame = view.bounds
        let fit = loop.settings.fit
        posterLayer.contentsGravity = fit ? .resizeAspect : .resizeAspectFill
        posterLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(posterLayer)
        let layer = AVPlayerLayer(player: player)
        layer.frame = view.bounds
        layer.videoGravity = fit ? .resizeAspect : .resizeAspectFill
        layer.needsDisplayOnBoundsChange = true
        layer.contentsScale = screen.backingScaleFactor
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        if loop.settings.dim > 0 {           // darker: black over the video, drawn by the GPU
            let shade = CALayer()
            shade.frame = view.bounds
            shade.backgroundColor = .black
            shade.opacity = Float(loop.settings.dim)
            shade.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            view.layer?.addSublayer(shade)
        }
        view.autoresizingMask = [.width, .height]
        window.contentView = view

        // Show without taking focus, in front of any window it replaces, and fade in once the
        // first frame is drawing, so the change never shows black or the desktop picture. A
        // window on a hidden Space may not draw yet, so it fades in after 2 s regardless.
        window.alphaValue = 0
        window.orderFrontRegardless()
        updatePoster(at: .zero)
        player.play()
        readyObservation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async { self?.fadeIn() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.fadeIn() }
    }

    private var fadingIn = false
    private func fadeIn() {
        guard !fadingIn else { return }
        fadingIn = true
        readyObservation = nil
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            window.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            guard let self, !self.isShown else { return }
            self.isShown = true
            self.onShown?()
            self.onShown = nil
        }
    }

    /// Takes the window off the screen while the Mac is locked, so the Lock Screen is the only
    /// wallpaper on every display, then puts it back.
    func setCovered(_ covered: Bool) {
        if covered { window.orderOut(nil) } else { window.orderFrontRegardless() }
    }

    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        if paused {
            player.pause()
            updatePoster(at: player.currentItem?.currentTime() ?? .zero)   // the frame you'll come back to
        } else {
            player.play()
        }
    }

    /// Decodes one frame off the main thread and puts it under the video.
    private func updatePoster(at time: CMTime) {
        let gen = AVAssetImageGenerator(asset: loop.asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = maxPosterSize
        gen.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        gen.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        gen.generateCGImageAsynchronously(for: time) { [weak self] image, _, _ in
            guard let image else { return }
            DispatchQueue.main.async {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                self?.posterLayer.contents = image
                CATransaction.commit()
            }
        }
    }

    func close() {
        readyObservation = nil
        onShown = nil
        // Stop the looper and empty the player, and take the video out of the window, so nothing
        // keeps decoding or holds frames once the window is gone.
        looper.disableLooping()
        player.pause()
        player.removeAllItems()
        window.contentView = nil
        window.orderOut(nil)
        window.close()
    }
}

/// Deletes the files in `folder` whose names start with none of `keep` (and not with `except`).
func removeFiles(in folder: URL, notStartingWith keep: [String], except: String?) {
    for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
        let name = file.lastPathComponent
        if let except, name.hasPrefix(except) { continue }
        if !keep.contains(where: { name.hasPrefix($0) }) { try? FileManager.default.removeItem(at: file) }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// Which screens have another app's full-screen window on them: an on-screen, layer-0 window
/// owned by another process whose bounds equal the screen's bounds to within 1 point.
enum FullscreenDetector {
    static func coveredDisplays() -> Set<CGDirectDisplayID> {
        let me = ProcessInfo.processInfo.processIdentifier
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        // Window bounds and CGDisplayBounds share the same top-left global coordinates.
        let windowRects: [CGRect] = info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? Int32, pid != me,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: b) else { return nil }
            return rect
        }
        var covered = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            let d = CGDisplayBounds(screen.displayID)
            if windowRects.contains(where: { r in
                abs(r.minX - d.minX) <= 1 && abs(r.minY - d.minY) <= 1 &&
                abs(r.width - d.width) <= 1 && abs(r.height - d.height) <= 1
            }) { covered.insert(screen.displayID) }
        }
        return covered
    }
}

/// Sets a still frame of the video as the real macOS desktop picture on every screen.
/// While you swipe between Spaces, macOS slides in each Space's own desktop picture rather than
/// MotionWall's window, so without this you'd briefly see whatever is underneath (often black).
enum DesktopStill {
    /// Rendered desktop pictures: the first frame of each video, and darkened copies of pictures.
    static let folder = Library.folder.appendingPathComponent("Stills")

    /// "<name>-<bytes>": the start of every still made from `file`.
    private static func stem(_ file: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        return "\(file.deletingPathExtension().lastPathComponent)-\(size)"
    }

    /// Removes stills of files MotionWall no longer keeps. A still is "<stem>.png", or
    /// "<stem>~<what changed it>.<ext>" for a trimmed or darkened one.
    static func prune(keeping files: [URL]) {
        removeFiles(in: folder, notStartingWith: files.flatMap { [stem($0) + ".", stem($0) + "~"] }, except: nil)
    }

    /// The desktop picture for `file` with its settings: the picture itself, or a still made once
    /// and kept in `Stills` (about 0.2 s for a new 4K video). A video's still is the first frame
    /// that plays. Darkened as the wallpaper is. nil if it can't be read or written.
    static func picture(for file: URL) async -> URL? {
        if Library.isLive(file) { return await liveStill(for: file) }
        let settings = Library.settings(for: file)
        let isPicture = Library.isPicture(file)
        if isPicture && settings.dim == 0 { return file }
        var variant: [String] = []
        if !isPicture, settings.start > 0 { variant.append("s\(Int((settings.start * 1000).rounded()))") }
        if settings.dim > 0 { variant.append("d\(Int((settings.dim * 100).rounded()))") }
        let name = stem(file) + (variant.isEmpty ? "" : "~" + variant.joined(separator: "-"))
        let ext = isPicture ? "heic" : "png"
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let still = folder.appendingPathComponent(name).appendingPathExtension(ext)
        if fm.fileExists(atPath: still.path) { return still }

        var image: CGImage?
        if isPicture {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: 8192] as CFDictionary
            image = CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
        } else {
            let asset = AVURLAsset(url: file)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = .zero
            var at = CMTime.zero
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let range = try? await track.load(.timeRange) {
                at = settings.playRange(in: range).start - range.start
            }
            image = try? await gen.image(at: at).image
        }
        guard var image else { return nil }
        if settings.dim > 0, let darker = darken(image, by: settings.dim) { image = darker }
        let type = isPicture ? "public.heic" : "public.png"
        guard let dest = CGImageDestinationCreateWithURL(still as CFURL, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, isPicture ? [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary : nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        // Each file has one set of settings, so its stills made with earlier settings can go.
        for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old != still && (old.lastPathComponent.hasPrefix(stem(file) + ".") || old.lastPathComponent.hasPrefix(stem(file) + "~")) {
            try? fm.removeItem(at: old)
        }
        return still
    }

    /// The desktop picture of an interactive wallpaper: one quiet frame of it at the largest display's size.
    @MainActor private static func liveStill(for file: URL) async -> URL? {
        guard let kind = LiveWallpaper.kind(of: file), let gpu = LiveGPU.shared else { return nil }
        let dim = Library.settings(for: file).dim
        let name = stem(file) + "~live\(LiveShaders.version)" + (dim > 0 ? "-d\(Int((dim * 100).rounded()))" : "")
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let still = folder.appendingPathComponent(name).appendingPathExtension("png")
        if fm.fileExists(atPath: still.path) { return still }
        let biggest = NSScreen.screens.map { CGSize(width: $0.frame.width * $0.backingScaleFactor, height: $0.frame.height * $0.backingScaleFactor) }
            .max { $0.width < $1.width } ?? CGSize(width: 2560, height: 1600)
        let scale = min(1, 3840 / biggest.width)
        guard let image = gpu.image(kind, width: Int(biggest.width * scale), height: Int(biggest.height * scale), dim: dim),
              let dest = CGImageDestinationCreateWithURL(still as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old != still && (old.lastPathComponent.hasPrefix(stem(file) + "~live")) { try? fm.removeItem(at: old) }
        return still
    }

    /// Darkens as the video window's black layer does: blended in sRGB, as the display shows it.
    private static func darken(_ image: CGImage, by amount: Double) -> CGImage? {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.draw(image, in: rect)
        ctx.setFillColor(CGColor(gray: 0, alpha: amount))
        ctx.fill(rect)
        return ctx.makeImage()
    }

    /// Makes `picture` the macOS desktop picture of `screen`, filling it like the video does (or
    /// fitting, with black bars).
    static func set(_ picture: URL, on screen: NSScreen, fit: Bool) {
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
            .allowClipping: !fit,
            .fillColor: NSColor.black]
        let ws = NSWorkspace.shared
        if ws.desktopImageURL(for: screen) == picture,
           (ws.desktopImageOptions(for: screen)?[.allowClipping] as? Bool) == !fit { return }
        do { try ws.setDesktopImageURL(picture, for: screen, options: options) }
        catch { NSLog("MotionWall: couldn't set the desktop picture: \(error)") }
    }

    /// Gives every display the desktop picture of its wallpaper. A display's macOS desktop
    /// picture shows in the menu bar and while you swipe between Spaces, so it matches.
    /// True while the Lock Screen's picture stands in as the desktop picture.
    @MainActor static var holdingLockPicture = false

    @MainActor static func applyToScreens() async {
        guard !holdingLockPicture else { return }
        for screen in NSScreen.screens {
            guard let file = Library.wallpaper(for: screen), let picture = await picture(for: file) else { continue }
            set(picture, on: screen, fit: Library.settings(for: file).fit)
        }
    }
}

/// A wallpaper video ready to play, with the settings it was made with. A class, so windows can
/// tell whether they already show it.
final class LoopVideo {
    let file: URL
    let asset: AVAsset
    let settings: WallpaperSettings
    /// The display size its loop file was rendered for; nil while it plays the video as it is.
    let target: CGSize?
    init(file: URL, asset: AVAsset, settings: WallpaperSettings, target: CGSize?) {
        self.file = file; self.asset = asset; self.settings = settings; self.target = target
    }
}

/// The picture of `file` (or of its rendered loop, `rendered`), ready for `AVPlayerLooper`: the part
/// that plays, at its speed. A rendered loop is already trimmed. A sound track even slightly shorter
/// than the picture makes the player freeze for about 100 ms at every loop point, and the wallpaper
/// is muted anyway, so only the picture is kept.
func makeLoop(file: URL, settings: WallpaperSettings, rendered: URL? = nil, target: CGSize? = nil) async throws -> LoopVideo {
    let source = AVURLAsset(url: rendered ?? file)
    func whole() -> LoopVideo { LoopVideo(file: file, asset: source, settings: settings, target: target) }
    guard let track = try await source.loadTracks(withMediaType: .video).first else { return whole() }
    let (full, transform) = try await track.load(.timeRange, .preferredTransform)
    let range = rendered == nil ? settings.playRange(in: full) : full
    let comp = AVMutableComposition()
    guard let out = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { return whole() }
    out.preferredTransform = transform
    try out.insertTimeRange(range, of: track, at: .zero)
    if settings.speed != 1 {
        out.scaleTimeRange(CMTimeRange(start: .zero, duration: range.duration),
                           toDuration: CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / settings.speed))
    }
    return LoopVideo(file: file, asset: comp, settings: settings, target: target)
}

/// How a video starts over.
enum LoopStyle: String, CaseIterable, Identifiable, Codable {
    /// Jumps straight back to the start: right for videos made to loop.
    case plain
    /// The end fades into the start.
    case blend
    /// Plays forward, then backward, so any motion loops without a jump or a fade.
    case bounce
    var id: String { rawValue }
    var title: String {
        switch self {
        case .plain: return "Restart"
        case .blend: return "Blend"
        case .bounce: return "Forward and Back"
        }
    }
}

/// Loop files: most clips' last frame isn't the frame before their first, so the picture jumps
/// when the clip starts over. MotionWall renders a version that loops without the jump (blended
/// or forward and back), once, saves it in `Loops`, and plays that file like any other video.
///
/// Blending the frames live instead would make AVFoundation render every full-size frame into
/// MotionWall's own memory: 1–2 GB for a 4K clip, against about 15 MB for plain playback.
enum SmoothLoop {
    static let folder = Library.folder.appendingPathComponent("Loops")

    /// The pixel size to render: enough to fill the largest display, never larger than the video.
    @MainActor static func targetSize() -> CGSize {
        NSScreen.screens.reduce(CGSize.zero) { size, screen in
            CGSize(width: max(size.width, screen.frame.width * screen.backingScaleFactor),
                   height: max(size.height, screen.frame.height * screen.backingScaleFactor))
        }
    }

    /// The shape of the display with the menu bar, for previews.
    @MainActor static var screenAspect: CGFloat {
        guard let f = NSScreen.screens.first?.frame, f.height > 0 else { return 16 / 10 }
        return f.width / f.height
    }

    /// Where the rendered loop for this video and size lives. The name records what it was made
    /// from, so a different video, a changed file or a bigger display gets a new render.
    static func file(for video: URL, target: CGSize, settings: WallpaperSettings) -> URL {
        let kind = settings.loop == .bounce ? "-bounce" : ""
        return folder.appendingPathComponent(
            "\(fileStem(video))\(Int(target.width))x\(Int(target.height))\(kind)\(settings.trimTag)-v1.mp4")
    }

    static func existing(for video: URL, target: CGSize, settings: WallpaperSettings) -> URL? {
        guard settings.loop != .plain else { return nil }
        let url = file(for: video, target: target, settings: settings)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Renders the loop of the part of the video that plays (seconds for a short 4K clip), then
    /// removes the video's loops of other sizes, styles and trims. Returns nil when there's
    /// nothing to render: `plain`, or a part too short to blend (under 4 s), which plays as it is.
    static func render(video: URL, target: CGSize, settings: WallpaperSettings) async throws -> URL? {
        guard settings.loop != .plain else { return nil }
        let dest = file(for: video, target: target, settings: settings)
        if FileManager.default.fileExists(atPath: dest.path) { return dest }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = folder.appendingPathComponent(".rendering-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: staged) }
        if settings.loop == .bounce {
            guard try await ForwardAndBack.render(video, settings: settings, target: target, to: staged) else { return nil }
        } else {
            guard let (asset, composition) = try await crossfade(video, settings: settings, target: target) else { return nil }
            // HEVC where the Mac can encode it (all Apple silicon), otherwise H.264.
            var lastError: Error?
            for preset in [AVAssetExportPresetHEVCHighestQuality, AVAssetExportPresetHighestQuality] {
                do {
                    try await export(asset, composition, preset: preset, to: staged)
                    lastError = nil
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                    try? FileManager.default.removeItem(at: staged)
                }
            }
            if let lastError { throw lastError }
        }
        try FileManager.default.moveItem(at: staged, to: dest)
        // A loop made for this video at another display size, style or trim is no longer needed.
        let prefix = fileStem(video)
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where old != dest && old.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: old)
        }
        return dest
    }

    /// "<name>-<bytes>-": the start of every loop file made from `video`.
    static func fileStem(_ video: URL) -> String {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: video.path)[.size] as? Int) ?? 0
        return "\(video.deletingPathExtension().lastPathComponent)-\(bytes)-"
    }

    /// Removes loops made from videos MotionWall no longer keeps.
    static func prune(keeping videos: [URL]) {
        removeFiles(in: folder, notStartingWith: videos.map(fileStem), except: ".rendering-")
    }

    private static func export(_ asset: AVAsset, _ composition: AVVideoComposition, preset: String, to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw NSError(domain: "MotionWall", code: 2, userInfo: [NSLocalizedDescriptionKey: "No exporter for \(preset)"])
        }
        session.videoComposition = composition
        session.outputURL = url
        session.outputFileType = .mp4
        nonisolated(unsafe) let s = session
        try await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                s.exportAsynchronously { done.resume() }
            }
            if Task.isCancelled { throw CancellationError() }
            if s.status != .completed {
                throw s.error ?? NSError(domain: "MotionWall", code: 3, userInfo: [NSLocalizedDescriptionKey: "Rendering stopped (\(s.status.rawValue))"])
            }
        } onCancel: {
            s.cancelExport()
        }
    }

    /// With F ≈ 1 s: one pass plays the source from F to end − F, then crossfades the source's
    /// last F seconds into its first F seconds, ending just before frame F, where the next pass
    /// starts. So the rendered file's last frame leads straight into its first.
    private static func crossfade(_ url: URL, settings: WallpaperSettings, target: CGSize) async throws -> (AVAsset, AVVideoComposition)? {
        let source = AVURLAsset(url: url)
        guard let track = try await source.loadTracks(withMediaType: .video).first else { return nil }
        let (full, transform, size, fps) = try await track.load(.timeRange, .preferredTransform,
                                                                .naturalSize, .nominalFrameRate)
        let range = settings.playRange(in: full)
        guard range.duration.seconds >= 4 else { return nil }

        // F: the keyframe at or just before 1 s, so each pass begins on a keyframe.
        var fade = CMTime(seconds: 1, preferredTimescale: 600)
        if let cursor = track.makeSampleCursor(presentationTimeStamp: range.start + fade) {
            while !cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue,
                  cursor.stepInPresentationOrder(byCount: -1) == -1 {}
            let k = cursor.presentationTimeStamp - range.start
            if cursor.currentSampleSyncInfo.sampleIsFullSync.boolValue, k.seconds >= 0.25 { fade = k }
        }
        let plainLength = range.duration - fade - fade        // source F … end − F
        let comp = AVMutableComposition()
        guard let main = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let tail = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        try main.insertTimeRange(CMTimeRange(start: range.start + fade, duration: plainLength), of: track, at: .zero)
        try main.insertTimeRange(CMTimeRange(start: range.start, duration: fade), of: track, at: plainLength)
        try tail.insertTimeRange(CMTimeRange(start: range.end - fade, duration: fade), of: track, at: plainLength)

        // Upright size of the video, then scaled down to fill `target` (never up).
        let upright = size.applying(transform)
        let shown = CGSize(width: abs(upright.width), height: abs(upright.height))
        let scale = min(1, max(target.width / shown.width, target.height / shown.height))
        let place = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
        func layer(_ t: AVCompositionTrack) -> AVMutableVideoCompositionLayerInstruction {
            let l = AVMutableVideoCompositionLayerInstruction(assetTrack: t)
            l.setTransform(place, at: .zero)
            return l
        }
        let plain = AVMutableVideoCompositionInstruction()
        plain.timeRange = CMTimeRange(start: .zero, duration: plainLength)
        plain.layerInstructions = [layer(main)]
        let fadeRange = CMTimeRange(start: plainLength, duration: fade)
        let tailLayer = layer(tail)
        tailLayer.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: fadeRange)
        let blend = AVMutableVideoCompositionInstruction()
        blend.timeRange = fadeRange
        blend.layerInstructions = [tailLayer, layer(main)]          // first = on top

        let vc = AVMutableVideoComposition()
        vc.instructions = [plain, blend]
        // Encoders want even dimensions.
        vc.renderSize = CGSize(width: (shown.width * scale / 2).rounded() * 2, height: (shown.height * scale / 2).rounded() * 2)
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale((fps > 0 ? fps : 30).rounded()))
        return (comp, vc)
    }
}
