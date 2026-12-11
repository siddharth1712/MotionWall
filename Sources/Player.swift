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
        posterLayer.contentsGravity = .resizeAspectFill
        posterLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(posterLayer)
        let layer = AVPlayerLayer(player: player)
        layer.frame = view.bounds
        layer.videoGravity = .resizeAspectFill
        layer.needsDisplayOnBoundsChange = true
        layer.contentsScale = screen.backingScaleFactor
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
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
        player.pause()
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
    static func apply(videoURL: URL) {
        Task { @MainActor in if let still = await still(for: videoURL) { setOnScreens(still) } }
    }

    /// The still of `videoURL`'s first frame, made once and kept in `Stills`. Takes about 0.2 s
    /// for a new 4K video; nil if the frame can't be read or written.
    static let folder = Library.folder.appendingPathComponent("Stills")

    /// "<name>-<bytes>": the still's file name without its extension.
    private static func stem(_ video: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: video.path)[.size] as? Int) ?? 0
        return "\(video.deletingPathExtension().lastPathComponent)-\(size)"
    }

    /// Removes stills of videos MotionWall no longer keeps.
    static func prune(keeping videos: [URL]) {
        removeFiles(in: folder, notStartingWith: videos.map { stem($0) + "." }, except: nil)
    }

    static func still(for videoURL: URL) async -> URL? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let still = folder.appendingPathComponent("\(stem(videoURL)).png")
        if FileManager.default.fileExists(atPath: still.path) { return still }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        gen.appliesPreferredTrackTransform = true
        guard let image = try? await gen.image(at: .zero).image,
              let dest = CGImageDestinationCreateWithURL(still as CFURL, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? still : nil
    }

    /// Makes `picture` the desktop picture on every screen, filling it like the video does.
    static func setOnScreens(_ picture: URL) {
        for screen in NSScreen.screens where NSWorkspace.shared.desktopImageURL(for: screen) != picture {
            do {
                try NSWorkspace.shared.setDesktopImageURL(picture, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                    .allowClipping: true,
                    .fillColor: NSColor.black])
            } catch { NSLog("MotionWall: couldn't set the desktop picture: \(error)") }
        }
    }
}

struct LoopVideo {
    let asset: AVAsset
}

/// The video track of `url`, ready for `AVPlayerLooper`. A sound track even slightly shorter than
/// the picture makes the player freeze for about 100 ms at every loop point, and the wallpaper is
/// muted anyway, so only the picture is kept.
func makeLoop(url: URL) async throws -> LoopVideo {
    let source = AVURLAsset(url: url)
    guard let track = try await source.loadTracks(withMediaType: .video).first else { return LoopVideo(asset: source) }
    let (range, transform) = try await track.load(.timeRange, .preferredTransform)
    let comp = AVMutableComposition()
    guard let out = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { return LoopVideo(asset: source) }
    out.preferredTransform = transform
    try out.insertTimeRange(range, of: track, at: .zero)
    return LoopVideo(asset: comp)
}

/// Smooth Loop: most clips' last frame isn't the frame before their first, so the picture jumps
/// when the clip starts over. MotionWall renders a version whose end fades into its start, once,
/// saves it in `Loops`, and plays that file like any other video.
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

    /// Where the rendered loop for this video and size lives. The name records what it was made
    /// from, so a different video, a changed file or a bigger display gets a new render.
    static func file(for video: URL, target: CGSize) -> URL {
        folder.appendingPathComponent("\(fileStem(video))\(Int(target.width))x\(Int(target.height))-v1.mp4")
    }

    static func existing(for video: URL, target: CGSize) -> URL? {
        let url = file(for: video, target: target)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Renders the loop (seconds for a short 4K clip), then removes loops made for other videos or
    /// sizes. Returns nil for clips too short to fade (under 4 s), which play as they are.
    static func render(video: URL, target: CGSize) async throws -> URL? {
        let dest = file(for: video, target: target)
        if FileManager.default.fileExists(atPath: dest.path) { return dest }
        guard let (asset, composition) = try await crossfade(video, target: target) else { return nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = folder.appendingPathComponent(".rendering-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: staged) }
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
        try FileManager.default.moveItem(at: staged, to: dest)
        // A loop made for this video at another display size is no longer needed.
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
    private static func crossfade(_ url: URL, target: CGSize) async throws -> (AVAsset, AVVideoComposition)? {
        let source = AVURLAsset(url: url)
        guard let track = try await source.loadTracks(withMediaType: .video).first else { return nil }
        let (range, transform, size, fps) = try await track.load(.timeRange, .preferredTransform,
                                                                 .naturalSize, .nominalFrameRate)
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
