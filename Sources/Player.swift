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
        item.videoComposition = loop.videoComposition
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

        // Show without taking focus, then fade in.
        window.alphaValue = 0
        window.orderFrontRegardless()
        updatePoster(at: .zero)
        player.play()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.6
            window.animator().alphaValue = 1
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
        gen.videoComposition = loop.videoComposition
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
        player.pause()
        window.close()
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
        let dir = Library.folder.appendingPathComponent("Stills")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let size = (try? FileManager.default.attributesOfItem(atPath: videoURL.path)[.size] as? Int) ?? 0
        let still = dir.appendingPathComponent("\(videoURL.deletingPathExtension().lastPathComponent)-\(size).png")
        let setOnScreens = {
            for screen in NSScreen.screens where NSWorkspace.shared.desktopImageURL(for: screen) != still {
                do {
                    try NSWorkspace.shared.setDesktopImageURL(still, for: screen, options: [
                        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                        .allowClipping: true,          // fill the screen like the video does
                        .fillColor: NSColor.black])
                } catch { NSLog("MotionWall: couldn't set the desktop picture: \(error)") }
            }
        }
        if FileManager.default.fileExists(atPath: still.path) { setOnScreens(); return }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: videoURL))
        gen.appliesPreferredTrackTransform = true
        gen.generateCGImageAsynchronously(for: .zero) { image, _, _ in
            guard let image,
                  let dest = CGImageDestinationCreateWithURL(still as CFURL, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return }
            DispatchQueue.main.async(execute: setOnScreens)
        }
    }
}

struct LoopVideo {
    let asset: AVAsset
    let videoComposition: AVVideoComposition?
}

/// Prepares a video to loop without a visible restart. Nothing is re-encoded or saved.
///
/// - Video track only. A sound track even slightly shorter than the picture makes the player
///   freeze for about 100 ms at every loop point; the wallpaper is muted anyway.
/// - Smooth loop (optional). Most clips' last frame isn't the frame before their first, so the
///   picture jumps when it starts over. With F ≈ 1 s, one pass plays the source from F to
///   end − F, then crossfades the source's last F seconds into its first F seconds, ending just
///   before frame F, where the next pass starts. Each pass begins on plain playback at a
///   keyframe, so the player has one decoder to start at the loop point.
func makeLoop(url: URL, crossfade: Bool) async throws -> LoopVideo {
    let source = AVURLAsset(url: url)
    let asIs = { LoopVideo(asset: source, videoComposition: nil) }
    guard let track = try await source.loadTracks(withMediaType: .video).first else { return asIs() }
    let (range, transform, size, fps) = try await track.load(.timeRange, .preferredTransform,
                                                             .naturalSize, .nominalFrameRate)
    guard crossfade, range.duration.seconds >= 4 else {
        let comp = AVMutableComposition()
        guard let out = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return asIs() }
        out.preferredTransform = transform
        try out.insertTimeRange(range, of: track, at: .zero)
        return LoopVideo(asset: comp, videoComposition: nil)
    }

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
    else { return asIs() }
    try main.insertTimeRange(CMTimeRange(start: range.start + fade, duration: plainLength), of: track, at: .zero)
    try main.insertTimeRange(CMTimeRange(start: range.start, duration: fade), of: track, at: plainLength)
    try tail.insertTimeRange(CMTimeRange(start: range.end - fade, duration: fade), of: track, at: plainLength)

    func layer(_ t: AVCompositionTrack) -> AVMutableVideoCompositionLayerInstruction {
        let l = AVMutableVideoCompositionLayerInstruction(assetTrack: t)
        l.setTransform(transform, at: .zero)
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
    let shown = size.applying(transform)
    vc.renderSize = CGSize(width: abs(shown.width), height: abs(shown.height))
    vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale((fps > 0 ? fps : 30).rounded()))
    return LoopVideo(asset: comp, videoComposition: vc)
}
