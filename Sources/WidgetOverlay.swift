// Draws the widgets on the main display: above the video, below the desktop icons, and click-through,
// except while "Move Widgets" is on, when they rise above the icons and can be dragged.

import AppKit
import Combine
import SwiftUI

/// One widget, redrawn every second.
struct WidgetView: View {
    let widget: DesktopWidget

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(context.date)
        }
        .foregroundStyle(Color(hex: widget.color))
        .opacity(widget.opacity)
        .shadow(color: .black.opacity(widget.shadow ? 0.45 : 0), radius: 6 * widget.scale, y: 1)
        .multilineTextAlignment(.center)
        .fixedSize()
        .allowsHitTesting(false)
    }

    @ViewBuilder private func content(_ now: Date) -> some View {
        let s = widget.scale
        switch widget.kind {
        case .dayDate:
            VStack(spacing: 10 * s) {
                if widget.showDay { headline(format(now, "EEEE"), size: 52) }
                if widget.showDate { detail(format(now, "d MMMM, yyyy") + ".") }
                if widget.showTime { detail("- \(time(now)) -") }
            }
        case .clock:
            VStack(spacing: 6 * s) {
                headline(time(now), size: 96)
                if widget.showDate { detail(format(now, "EEEE d MMMM")) }
            }
        case .date:
            headline(format(now, "d MMMM yyyy"), size: 40)
        case .text:
            headline(widget.text, size: 36)
        case .countdown:
            let days = Self.daysUntil(widget.countdownDate, from: now)
            VStack(spacing: 8 * s) {
                headline(days > 0 ? "\(days)" : (days == 0 ? "Today" : "Done"), size: 96)
                if !widget.text.isEmpty { detail(widget.text) }
            }
        case .battery:
            let battery = BatteryLevel.read()
            VStack(spacing: 8 * s) {
                headline(battery.map { "\($0.percent)%" } ?? "No battery", size: battery == nil ? 36 : 52)
                if let battery { detail(battery.charging ? "Charging" : (battery.onPower ? "Plugged in" : "On battery")) }
            }
        case .quote:
            headline(Self.lineOfTheDay(widget.text, now: now), size: 36)
        }
    }

    /// Whole calendar days from `now` to the day `date` falls on.
    static func daysUntil(_ date: Date, from now: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
    }

    /// One of the lines, in order, a new one each day.
    static func lineOfTheDay(_ text: String, now: Date) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "" }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: now) ?? 0
        return lines[day % lines.count]
    }

    private func headline(_ string: String, size: CGFloat) -> some View {
        let px = size * widget.scale
        let spacing = px * widget.letterSpacing
        return Text(widget.uppercase ? string.uppercased() : string)
            .font(.custom(widget.font, size: px).weight(widget.weight.font))
            .tracking(spacing)
            .padding(.leading, spacing)     // tracking also adds space after the last letter; balance it
            .lineSpacing(px * 0.1)
    }

    private func detail(_ string: String) -> some View {
        let px = 18 * widget.scale
        return Text(string.uppercased())
            .font(.custom(widget.detailFont, size: px).weight(.medium))
            .tracking(px * 0.22)
            .padding(.leading, px * 0.22)
    }

    private func time(_ date: Date) -> String {
        let base = widget.use24Hour ? "HH:mm" : "h:mm"
        let fmt = base + (widget.showSeconds ? ":ss" : "") + (widget.use24Hour ? "" : " a")
        return format(date, fmt)
    }

    private func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = .current
        f.dateFormat = pattern
        return f.string(from: date)
    }
}

extension DesktopWidget.Weight {
    var font: Font.Weight {
        switch self {
        case .ultraLight: return .ultraLight
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .bold: return .bold
        }
    }
}

extension Color {
    init(hex: String) {
        var v: UInt64 = 0xFFFFFF
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

/// All widgets laid out over the display.
struct WidgetLayer: View {
    @ObservedObject var store: WidgetStore
    @State private var dragStart: [UUID: CGPoint] = [:]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if store.moving {
                    Color.black.opacity(0.35)
                    VStack(spacing: 12) {
                        Text("Drag your widgets where you want them")
                            .font(.system(size: 15, weight: .medium))
                        Button("Done") { store.moving = false }
                            .keyboardShortcut(.cancelAction)
                            .controlSize(.large)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26).padding(.vertical, 18)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .environment(\.colorScheme, .dark)
                    .position(x: geo.size.width / 2, y: geo.size.height - 120)
                }
                ForEach(store.widgets) { w in
                    WidgetView(widget: w)
                        .padding(10)
                        .overlay {
                            if store.moving {
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(.white.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                            }
                        }
                        .contentShape(Rectangle())
                        .position(x: w.x * geo.size.width, y: w.y * geo.size.height)
                        .gesture(drag(w, in: geo.size), including: store.moving ? .all : .none)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func drag(_ w: DesktopWidget, in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                let start = dragStart[w.id] ?? CGPoint(x: w.x, y: w.y)
                dragStart[w.id] = start
                guard let i = store.widgets.firstIndex(where: { $0.id == w.id }) else { return }
                store.widgets[i].x = min(max(start.x + value.translation.width / size.width, 0), 1)
                store.widgets[i].y = min(max(start.y + value.translation.height / size.height, 0), 1)
            }
            .onEnded { _ in dragStart[w.id] = nil }
    }
}

private final class OverlayWindow: NSWindow {
    var acceptsKey = false
    override var canBecomeKey: Bool { acceptsKey }
}

/// Owns the widget window and keeps it on the main display.
@MainActor
final class WidgetOverlay {
    static let level = NSWindow.Level(rawValue: DesktopVideoWindow.level.rawValue + 1)
    static let movingLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    private let store = WidgetStore.shared
    private var window: OverlayWindow?
    private var observer: AnyCancellable?
    private var spaceObserver: NSObjectProtocol?

    init() {
        observer = store.$moving.dropFirst().sink { [weak self] moving in
            DispatchQueue.main.async { self?.applyMoving(moving) }
        }
        // The window list lags the Space swipe, so check again a little after it.
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            for delay in [0.1, 0.4] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated { if let self { self.applyMoving(self.store.moving) } }
                }
            }
        }
        rebuild()
    }

    /// Call when displays change.
    func rebuild() {
        window?.close()
        guard let screen = NSScreen.screens.first else { window = nil; return }   // the menu bar display
        let w = OverlayWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.backgroundColor = .clear
        w.isOpaque = false
        w.hasShadow = false
        // Every desktop Space, but not other apps' full-screen Spaces: there's no desktop to put
        // widgets on, and while moving they'd cover the full-screen app.
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.contentView = NSHostingView(rootView: WidgetLayer(store: store))
        w.setFrame(screen.frame, display: false)
        window = w
        applyMoving(store.moving)
    }

    /// Hidden while the Mac is locked, so the Lock Screen shows alone.
    private var covered = false
    func setCovered(_ covered: Bool) {
        self.covered = covered
        applyMoving(store.moving)
    }

    private func applyMoving(_ wantMoving: Bool) {
        guard let window else { return }
        if covered { window.orderOut(nil); return }
        // Raising the layer while another app is full screen shows it over that app. Wait for the
        // desktop: the Space-change observer calls this again.
        let main = NSScreen.screens.first?.displayID
        let moving = wantMoving && !(main.map { FullscreenDetector.coveredDisplays().contains($0) } ?? false)
        window.level = moving ? Self.movingLevel : Self.level
        window.ignoresMouseEvents = !moving
        window.acceptsKey = moving
        if moving {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
    }
}
