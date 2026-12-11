// The Widgets window: add, style and remove desktop widgets, and start moving them.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// MotionWall is a menu bar app, and macOS lets a menu bar app's windows open on top of another
/// app's full-screen Space. The Widgets window is for arranging the desktop, so while it's open
/// MotionWall becomes an ordinary app with a Dock icon: macOS then shows the window on a desktop
/// Space and switches there, and you can get back to it from the Dock or Cmd-Tab.
@MainActor
final class WidgetsWindowController: NSObject, NSWindowDelegate {
    static let shared = WidgetsWindowController()
    private var window: NSWindow?

    func show() {
        let wasMenuBarOnly = NSApp.activationPolicy() != .regular
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Widgets"
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 680, height: 460)
            w.contentViewController = NSHostingController(rootView: WidgetsView(store: .shared))
            w.setContentSize(NSSize(width: 780, height: 560))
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

struct WidgetsView: View {
    @ObservedObject var store: WidgetStore
    @State private var selection: UUID?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(store.widgets) { w in
                    Label(w.kind == .text ? (w.text.isEmpty ? "Text" : w.text) : w.kind.title, systemImage: w.kind.symbol)
                        .lineLimit(1)
                        .tag(w.id)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 4) {
                    addMenu { Image(systemName: "plus") }
                        .help("Add a widget")
                    Button { remove() } label: { Image(systemName: "minus") }
                        .disabled(selection == nil)
                        .help("Remove the selected widget")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            if let i = store.widgets.firstIndex(where: { $0.id == selection }) {
                WidgetEditor(widget: $store.widgets[i])
            } else {
                emptyState
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(store.moving ? "Done Moving" : "Move on Desktop") { store.moving.toggle() }
                    .disabled(store.widgets.isEmpty)
                    .help("Drag your widgets into place on the desktop")
            }
        }
        .onAppear { if selection == nil { selection = store.widgets.first?.id } }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.3.group").font(.system(size: 40, weight: .light)).foregroundStyle(.secondary)
            Text(store.widgets.isEmpty ? "Put a clock, the date or your own words on your desktop"
                                       : "Choose a widget on the left")
                .font(.title3)
            if store.widgets.isEmpty {
                HStack {
                    ForEach(DesktopWidget.Kind.allCases) { kind in
                        Button { selection = store.add(kind).id } label: { Label(kind.title, systemImage: kind.symbol) }
                    }
                }
            }
            if let error = store.loadError {
                Text("Your saved widgets couldn't be read (\(error)). Adding a widget replaces that file.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: 420)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func addMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            ForEach(DesktopWidget.Kind.allCases) { kind in
                Button { selection = store.add(kind).id } label: { Label(kind.title, systemImage: kind.symbol) }
            }
        } label: { label() }
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func remove() {
        guard let id = selection, let i = store.widgets.firstIndex(where: { $0.id == id }) else { return }
        store.remove(id)
        selection = store.widgets.indices.contains(i) ? store.widgets[i].id : store.widgets.last?.id
    }
}

struct WidgetEditor: View {
    @Binding var widget: DesktopWidget
    @State private var fontError: String?
    /// Bumped after a font is added, so the menus list it.
    @State private var fontsVersion = 0

    var body: some View {
        Form {
            Section {
                preview
            }
            Section("Shows") { contentControls }
            Section("Look") {
                fontMenu("Font", selection: $widget.font)
                Picker("Weight", selection: $widget.weight) {
                    ForEach(DesktopWidget.Weight.allCases) { Text($0.title).tag($0) }
                }
                if hasDetailLines { fontMenu("Small text font", selection: $widget.detailFont) }
                LabeledSlider(title: "Size", value: $widget.scale, range: 0.4...3, format: { "\(Int(($0 * 100).rounded()))%" })
                LabeledSlider(title: "Letter spacing", value: $widget.letterSpacing, range: 0...1,
                              format: { String(format: "%.2f", $0) })
                Toggle("Capital letters", isOn: $widget.uppercase)
                ColorPicker("Colour", selection: Binding(get: { Color(hex: widget.color) },
                                                         set: { widget.color = $0.hex }), supportsOpacity: false)
                LabeledSlider(title: "Opacity", value: $widget.opacity, range: 0.2...1, format: { "\(Int(($0 * 100).rounded()))%" })
                Toggle("Soft shadow", isOn: $widget.shadow)
                HStack {
                    Button("Add Font File…") { addFont() }
                    Text("Use any .otf or .ttf font, even one that isn't installed.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let fontError { Text(fontError).font(.footnote).foregroundStyle(.red) }
            }
            Section("Position") {
                HStack {
                    Button("Move on Desktop") { WidgetStore.shared.moving = true }
                    Button("Centre Horizontally") { widget.x = 0.5 }
                    Spacer()
                    Text("\(Int((widget.x * 100).rounded()))% across, \(Int((widget.y * 100).rounded()))% down")
                        .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .formStyle(.grouped)
        .id(fontsVersion)
    }

    private var hasDetailLines: Bool {
        (widget.kind == .dayDate && (widget.showDate || widget.showTime)) || (widget.kind == .clock && widget.showDate)
    }

    private var preview: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.04)], startPoint: .top, endPoint: .bottom)
            WidgetView(widget: widget)
                .scaleEffect(min(1, 0.8 / max(widget.scale, 0.01)))
        }
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .listRowInsets(EdgeInsets())
    }

    @ViewBuilder private var contentControls: some View {
        switch widget.kind {
        case .dayDate:
            Toggle("Day of the week", isOn: $widget.showDay)
            Toggle("Date", isOn: $widget.showDate)
            Toggle("Time", isOn: $widget.showTime)
            if widget.showTime { timeControls }
        case .clock:
            timeControls
            Toggle("Date underneath", isOn: $widget.showDate)
        case .date:
            Text("Today's date, such as \(Date.now.formatted(.dateTime.day().month(.wide).year())).")
                .foregroundStyle(.secondary)
        case .text:
            TextField("Text", text: $widget.text, prompt: Text("Make something today."), axis: .vertical)
                .lineLimit(1...4)
        }
    }

    @ViewBuilder private var timeControls: some View {
        Toggle("24-hour time", isOn: $widget.use24Hour)
        Toggle("Seconds", isOn: $widget.showSeconds)
    }

    private func fontMenu(_ title: String, selection: Binding<String>) -> some View {
        LabeledContent(title) {
            Menu(selection.wrappedValue) {
                if !WidgetFonts.added.isEmpty {
                    Section("Your fonts") { fontButtons(WidgetFonts.added, selection) }
                }
                Section("Popular") { fontButtons(WidgetFonts.popular.filter { WidgetFonts.all.contains($0) }, selection) }
                Menu("All Fonts") { fontButtons(WidgetFonts.all, selection) }
            }
            .fixedSize()
        }
    }

    private func fontButtons(_ names: [String], _ selection: Binding<String>) -> some View {
        ForEach(names, id: \.self) { name in
            Button(name) { selection.wrappedValue = name }
        }
    }

    private func addFont() {
        let panel = NSOpenPanel()
        panel.title = "Choose a font file"
        panel.prompt = "Add Font"
        panel.allowedContentTypes = WidgetFonts.fileTypes.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            widget.font = try WidgetFonts.add(url)
            fontError = nil
            fontsVersion += 1
        } catch {
            fontError = error.localizedDescription
        }
    }
}

private struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range).frame(minWidth: 160)
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
            }
        }
    }
}
