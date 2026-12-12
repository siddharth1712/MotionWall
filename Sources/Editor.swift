// The editor for one wallpaper: the part of a video that plays, its speed and loop, how dark it
// is, and whether it fills the screen. Changes show in the preview and apply when you click Save.

import AppKit
import AVFoundation
import SwiftUI

struct EditorView: View {
    let file: URL
    @State var settings: WallpaperSettings
    let onSave: (WallpaperSettings) -> Void
    @Environment(\.dismiss) private var dismiss
    /// The video's length in seconds, once loaded.
    @State private var duration: Double?

    private var isPicture: Bool { Library.isPicture(file) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    EditorPreview(file: file, settings: settings)
                        .aspectRatio(SmoothLoop.screenAspect, contentMode: .fit)
                        .frame(height: 220)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .listRowInsets(EdgeInsets())
                } header: {
                    Text(file.deletingPathExtension().lastPathComponent).font(.title3.weight(.semibold))
                }
                if !isPicture { videoSections }
                Section("Look") {
                    LabeledContent("Darken") {
                        HStack {
                            Slider(value: $settings.dim, in: 0...WallpaperSettings.maxDim)
                            Text("\(Int((settings.dim * 100).rounded()))%").monospacedDigit()
                                .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                        }
                    }
                    Picker("Size", selection: $settings.fit) {
                        Text("Fill the screen").tag(false)
                        Text("Show all of it").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button("Reset") {
                    var plain = WallpaperSettings(loop: Library.defaultLoopStyle)
                    plain.favourite = settings.favourite
                    settings = plain
                }
                .help("Undo every change here")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { onSave(settings); dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 560, height: isPicture ? 500 : 760)
        .task {
            guard !isPicture, let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
                  let range = try? await track.load(.timeRange) else { return }
            duration = range.duration.seconds
        }
    }

    @ViewBuilder private var videoSections: some View {
        Section {
            if let duration, duration > WallpaperSettings.shortest {
                let end = settings.end ?? duration
                LabeledContent("Starts at") {
                    HStack {
                        Slider(value: Binding(get: { min(settings.start, duration) }, set: { v in
                            settings.start = min(v, end - WallpaperSettings.shortest) < 0.05 ? 0 : min(v, end - WallpaperSettings.shortest)
                        }), in: 0...duration)
                        Text(time(settings.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                    }
                }
                LabeledContent("Ends at") {
                    HStack {
                        Slider(value: Binding(get: { min(end, duration) }, set: { v in
                            let e = max(v, settings.start + WallpaperSettings.shortest)
                            settings.end = e >= duration - 0.05 ? nil : e
                        }), in: 0...duration)
                        Text(time(end)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                    }
                }
            } else {
                Text(duration == nil ? "Reading the video…" : "This video is too short to trim.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Part that plays")
        } footer: {
            if let duration {
                let length = ((settings.end ?? duration) - settings.start) / settings.speed
                Text(settings.loop == .bounce ? "Plays \(time(length)) forward, then the same backward."
                                              : "Plays \(time(length)) before it starts again.").foregroundStyle(.secondary)
            }
        }
        Section("Playback") {
            Picker("Speed", selection: $settings.speed) {
                ForEach(WallpaperSettings.speeds, id: \.self) { Text(speedTitle($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Loop", selection: $settings.loop) {
                ForEach(LoopStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func time(_ seconds: Double) -> String {
        let s = max(0, seconds)
        return s < 60 ? String(format: "%.1f s", s) : String(format: "%d:%04.1f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60))
    }

    private func speedTitle(_ speed: Double) -> String {
        switch speed {
        case 0.5: return "½×"
        case 0.75: return "¾×"
        case 1: return "Normal"
        case 1.5: return "1½×"
        default: return "\(Int(speed))×"
        }
    }
}

/// A small live preview with the settings applied, as the desktop will show it.
private struct EditorPreview: NSViewRepresentable {
    let file: URL
    let settings: WallpaperSettings

    func makeNSView(context: Context) -> PreviewView { PreviewView(file: file) }

    func updateNSView(_ view: PreviewView, context: Context) { view.apply(settings) }

    static func dismantleNSView(_ view: PreviewView, coordinator: ()) { view.stop() }
}

private final class PreviewView: NSView {
    private let file: URL
    private let isPicture: Bool
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let playerLayer: AVPlayerLayer
    private let pictureLayer = CALayer()
    private let shade = CALayer()
    /// The trim and speed the player has, so it's only rebuilt when they change.
    private var loaded: WallpaperSettings?
    private var loading: Task<Void, Never>?

    init(file: URL) {
        self.file = file
        isPicture = Library.isPicture(file)
        playerLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = .black
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        for l in [pictureLayer, playerLayer, shade] as [CALayer] { layer?.addSublayer(l) }
        shade.backgroundColor = .black
        if isPicture {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                           kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary
            pictureLayer.contents = CGImageSourceCreateWithURL(file as CFURL, nil)
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in [pictureLayer, playerLayer, shade] { l.frame = bounds }
        CATransaction.commit()
    }

    func apply(_ settings: WallpaperSettings) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shade.opacity = Float(settings.dim)
        playerLayer.videoGravity = settings.fit ? .resizeAspect : .resizeAspectFill
        pictureLayer.contentsGravity = settings.fit ? .resizeAspect : .resizeAspectFill
        CATransaction.commit()
        guard !isPicture else { return }
        // Only the trim and speed change what plays; wait for the sliders to settle.
        if let loaded, loaded.start == settings.start, loaded.end == settings.end, loaded.speed == settings.speed { return }
        loaded = settings
        loading?.cancel()
        loading = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled,
                  let loop = try? await makeLoop(file: self.file, settings: settings), !Task.isCancelled else { return }
            self.looper?.disableLooping()
            self.player.removeAllItems()
            self.looper = AVPlayerLooper(player: self.player, templateItem: AVPlayerItem(asset: loop.asset))
            self.player.play()
        }
    }

    func stop() {
        loading?.cancel()
        looper?.disableLooping()
        player.pause()
        player.removeAllItems()
    }
}
