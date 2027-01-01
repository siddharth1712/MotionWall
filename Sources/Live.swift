// Interactive wallpapers: wallpapers drawn live by the GPU that react to the pointer and to clicks.
// Each is a Metal shader (LiveShaders.swift) in a window of its own on each display, placed and
// paused like the video windows. A wallpaper MotionWall keeps in its library is a tiny marker
// file in `Library.live`, so favourites, shuffle, Next Wallpaper and the Automatic rules treat it
// like any other wallpaper.

import AppKit
import MetalKit
import QuartzCore
import simd

/// What every wallpaper window offers the app delegate, whatever it draws.
protocol DesktopWindow: AnyObject {
    var displayID: CGDirectDisplayID { get }
    var isPaused: Bool { get }
    var isShown: Bool { get }
    var onShown: (() -> Void)? { get set }
    func setPaused(_ paused: Bool)
    func setCovered(_ covered: Bool)
    func close()
}

extension DesktopVideoWindow: DesktopWindow {}

enum LiveWallpaper: String, CaseIterable, Identifiable {
    /// How much the wallpapers move and react, 0 (very calm) to 1 (lively). Set in Settings.
    nonisolated(unsafe) static var motion: Double = Library.liveMotion

    case mesh, nebula, silk, spotlight, lattice, contours, threads, orbit, fireflies

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var summary: String {
        switch self {
        case .mesh: return "A smooth gradient that bends toward your pointer"
        case .nebula: return "Dense flowing gas that swirls around your pointer"
        case .silk: return "Satin folds lit by a light that follows your pointer"
        case .spotlight: return "A soft light that reveals a faint grid as it passes"
        case .lattice: return "A fine grid of points that bends around your pointer"
        case .contours: return "Thin map lines of a landscape that rises under your pointer"
        case .threads: return "Hairlines that lean toward your pointer"
        case .orbit: return "Slow rotating rings that turn toward your pointer"
        case .fireflies: return "Tiny lights that drift and gather near your pointer"
        }
    }

    /// What to try, shown under the name.
    var hint: String {
        switch self {
        case .mesh: return "Hover to warm and brighten the colours. Click for a soft wave."
        case .nebula: return "Hover to stir the gas. Click for a shock that pushes it outward."
        case .silk: return "Move to sweep the light across the folds. Click for a ripple."
        case .spotlight: return "Move to light the grid. Click for a ring of light."
        case .lattice: return "Hover to swell the grid. Click to send a shock wave across it."
        case .contours: return "Hover to raise the land. Click to send a ring through it."
        case .threads: return "Hover to pull the lines. Click for a wave."
        case .orbit: return "Hover to light the arcs. Click to send a pulse outward."
        case .fireflies: return "Hover to call them. Click to scatter them."
        }
    }

    /// How much of the screen's pixels are drawn. Thin lines need them all; the soft lights don't.
    var renderScale: CGFloat {
        switch self {
        case .lattice, .threads, .orbit: return 1.0
        case .contours, .spotlight: return 0.75
        case .mesh, .nebula, .silk: return 0.5
        case .fireflies: return 0.7
        }
    }

    var fragment: String { "\(rawValue)_frag" }

    /// The marker file that makes this a wallpaper in the library; created the first time it's chosen.
    @discardableResult
    func ensureFile() -> URL {
        let url = Library.live.appendingPathComponent("\(title).mwlive")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: Library.live, withIntermediateDirectories: true)
            try? Data(rawValue.utf8).write(to: url, options: .atomic)
        }
        return url
    }

    static func kind(of file: URL) -> LiveWallpaper? {
        guard Library.isLive(file) else { return nil }
        let name = file.deletingPathExtension().lastPathComponent
        // The first version's wallpapers became these.
        let renamed = ["Aurora": "Lattice", "Ink": "Contours", "Ripples": "Threads", "Spectrum": "Orbit"]
        let current = renamed[name] ?? name
        return allCases.first { $0.title == current }
    }
}

// MARK: GPU

/// The Metal device and the compiled shaders, shared by every window and still.
final class LiveGPU {
    static let shared: LiveGPU? = LiveGPU()

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let library: MTLLibrary
    private var pipelines: [LiveWallpaper: MTLRenderPipelineState] = [:]

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do { library = try device.makeLibrary(source: LiveShaders.source, options: nil) }
        catch { NSLog("MotionWall: couldn't compile the interactive wallpapers: \(error)"); return nil }
        self.device = device
        self.queue = queue
    }

    func pipeline(_ kind: LiveWallpaper) -> MTLRenderPipelineState? {
        if let p = pipelines[kind] { return p }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: "live_vertex")
        d.fragmentFunction = library.makeFunction(name: kind.fragment)
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let p = try? device.makeRenderPipelineState(descriptor: d) else { return nil }
        pipelines[kind] = p
        return p
    }

    /// The values a shader reads: 3 header vectors, 8 clicks, 24 points of the pointer's trail.
    static func uniforms(width: Float, height: Float, time: Float, dim: Float,
                         pointer: SIMD2<Float> = SIMD2(0.5, 0.5), velocity: SIMD2<Float> = .zero,
                         hover: Float = 0, hue: Float = 0,
                         clicks: [SIMD4<Float>] = [], trail: [SIMD4<Float>] = []) -> [SIMD4<Float>] {
        var u = [SIMD4<Float>](repeating: .zero, count: 35)
        u[0] = SIMD4(width, height, time, dim)
        u[1] = SIMD4(pointer.x, pointer.y, velocity.x, velocity.y)
        u[2] = SIMD4(hover, hue, 0, 0)
        for (i, c) in clicks.prefix(8).enumerated() { u[3 + i] = c }
        for (i, s) in trail.prefix(24).enumerated() { u[11 + i] = s }
        return u
    }

    func encode(_ kind: LiveWallpaper, uniforms: [SIMD4<Float>], into encoder: MTLRenderCommandEncoder) -> Bool {
        guard let p = pipeline(kind) else { return false }
        encoder.setRenderPipelineState(p)
        uniforms.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        return true
    }

    /// One still frame, at a quiet moment with no pointer, for desktop pictures and previews.
    func image(_ kind: LiveWallpaper, width: Int, height: Int, time: Float = 7, dim: Double = 0) -> CGImage? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = .renderTarget
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc), let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass),
              encode(kind, uniforms: Self.uniforms(width: Float(width), height: Float(height), time: time, dim: Float(dim)),
                     into: encoder) else { return nil }
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        }
    }

    private static var previews: [LiveWallpaper: NSImage] = [:]

    /// A small picture of a wallpaper for its card in the window.
    static func preview(_ kind: LiveWallpaper) -> NSImage? {
        if let cached = previews[kind] { return cached }
        guard let cg = shared?.image(kind, width: 640, height: 400) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: 640, height: 400))
        previews[kind] = image
        return image
    }
}

// MARK: what's on the desktop

/// Whether the pointer is over the desktop itself rather than another app's window, so a wallpaper
/// reacts only to what you can see it under. Checked ten times a second at most.
enum DesktopProbe {
    private static var rects: [CGRect] = []
    private static var checked: TimeInterval = 0

    static func isDesktopVisible(at point: CGPoint) -> Bool {
        #if LIVE_TEST
        return true
        #else
        let now = CACurrentMediaTime()
        if now - checked > 0.1 { refresh(); checked = now }
        return !rects.contains { $0.contains(point) }
        #endif
    }

    /// The on-screen windows of other apps at the normal level, in the screen coordinates the pointer uses.
    private static func refresh() {
        let me = ProcessInfo.processInfo.processIdentifier
        let top = NSScreen.screens.first?.frame.height ?? 0
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { rects = []; return }
        rects = info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let pid = w[kCGWindowOwnerPID as String] as? Int32, pid != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) >= 0.1,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
        }
    }
}

// MARK: window

/// One screen's interactive wallpaper. It reads the pointer itself every frame (no event
/// monitors, so no permission), and draws at 60 frames a second while you use it, 30 when idle.
final class LiveWindow: NSObject, DesktopWindow, MTKViewDelegate {
    let window: NSWindow
    let displayID: CGDirectDisplayID
    private let file: URL
    private let kind: LiveWallpaper
    private let dim: Double
    private let gpu: LiveGPU
    private let view: MTKView
    private(set) var isPaused = false
    private(set) var isShown = false
    var onShown: (() -> Void)?

    private var last = CACurrentMediaTime()
    private var pointer = SIMD2<Float>(0.5, 0.5)
    private var previous = SIMD2<Float>(0.5, 0.5)
    private var hover: Float = 0
    private var hue: Float = 0
    private var hueTarget: Float = 0
    private var trail: [(pos: SIMD2<Float>, born: Double)] = []
    private var clicks: [(pos: SIMD2<Float>, born: Double)] = []
    private var wasDown = false
    private var lastInput = CACurrentMediaTime()
    private var fps = 60
    private var clock: Float = 0
    /// Battery settings ask for less work: draw at 20 frames a second at most.
    var savingPower = false
    private var frames = 0
    private var fading = false

    init?(screen: NSScreen, file: URL, settings: WallpaperSettings) {
        guard let kind = LiveWallpaper.kind(of: file), let gpu = LiveGPU.shared, gpu.pipeline(kind) != nil else { return nil }
        self.file = file
        self.kind = kind
        self.gpu = gpu
        dim = settings.dim
        displayID = screen.displayID
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        view = MTKView(frame: NSRect(origin: .zero, size: screen.frame.size), device: gpu.device)
        super.init()
        window.setFrame(screen.frame, display: true)
        window.isReleasedWhenClosed = false
        window.level = DesktopVideoWindow.level
        window.ignoresMouseEvents = true          // clicks go through to the desktop and its icons
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.canHide = false

        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = fps
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: screen.frame.width * screen.backingScaleFactor * kind.renderScale,
                                   height: screen.frame.height * screen.backingScaleFactor * kind.renderScale)
        view.autoresizingMask = [.width, .height]
        view.delegate = self
        window.contentView = view

        // As the video windows: in front of the window it replaces, faded in once it's drawing.
        window.alphaValue = 0
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.fadeIn() }
    }

    /// Whether this window already shows `file` with these settings on `screen`, so it can be kept.
    func shows(_ file: URL, _ settings: WallpaperSettings, on screen: NSScreen) -> Bool {
        self.file.standardizedFileURL == file.standardizedFileURL && dim == settings.dim
            && displayID == screen.displayID && window.frame == screen.frame
    }

    private func fadeIn() {
        guard !fading else { return }
        fading = true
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
        // A window paused before it has drawn would stay black: draw a few frames first.
        if paused { for _ in frames..<3 { view.draw() } }
        isPaused = paused
        view.isPaused = paused
        if !paused { last = CACurrentMediaTime() }
    }

    func setCovered(_ covered: Bool) {
        if covered { window.orderOut(nil) } else { window.orderFrontRegardless() }
    }

    func close() {
        onShown = nil
        view.isPaused = true
        view.delegate = nil
        window.contentView = nil
        window.orderOut(nil)
        window.close()
    }

    // MARK: drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(max(now - last, 0.001), 0.1))
        last = now
        let m = Float(LiveWallpaper.motion)
        let calm = 0.25 + 0.75 * m                   // 0.25 (very calm) ... 1
        clock += dt * (0.2 + 0.8 * m)
        let frame = window.frame
        let location = NSEvent.mouseLocation
        let visible = frame.contains(location) && DesktopProbe.isDesktopVisible(at: location)

        hover += ((visible ? 1 : 0) - hover) * min(1, dt * (1.5 + 2.0 * m))
        var target = pointer
        if visible {
            target = SIMD2(Float((location.x - frame.minX) / frame.width), Float((location.y - frame.minY) / frame.height))
            pointer += (target - pointer) * min(1, dt * (3.0 + 6.0 * m))
            if trail.last.map({ simd_distance($0.pos, pointer) > 0.004 }) ?? true {
                trail.append((pointer, now))
                lastInput = now
            }
        }
        trail.removeAll { now - $0.born > 3.5 }
        if trail.count > 24 { trail.removeFirst(trail.count - 24) }

        let down = NSEvent.pressedMouseButtons & 1 != 0
        if down, !wasDown, visible {
            clicks.append((target, now))
            hueTarget += 0.15 + 0.55 * m
            lastInput = now
        }
        wasDown = down
        clicks.removeAll { now - $0.born > 6 }
        if clicks.count > 8 { clicks.removeFirst(clicks.count - 8) }
        hue += (hueTarget - hue) * min(1, dt * 1.5)

        let wanted = savingPower ? 20 : (now - lastInput < 4 ? 60 : 30)
        if wanted != fps { fps = wanted; view.preferredFramesPerSecond = wanted }

        let velocity = (pointer - previous) / dt
        previous = pointer
        let uniforms = LiveGPU.uniforms(
            width: Float(view.drawableSize.width), height: Float(view.drawableSize.height),
            time: clock, dim: Float(dim), pointer: pointer, velocity: velocity, hover: hover * calm, hue: hue,
            clicks: clicks.map { SIMD4($0.pos.x, $0.pos.y, Float(now - $0.born) * (0.45 + 0.55 * m), 1) },
            trail: trail.map { SIMD4($0.pos.x, $0.pos.y, Float(now - $0.born), 1) })

        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = gpu.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        _ = gpu.encode(kind, uniforms: uniforms, into: encoder)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        frames += 1
        if frames >= 3 { fadeIn() }
    }
}
