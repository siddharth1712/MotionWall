// Controlling MotionWall from the keyboard and from other apps: keyboard shortcuts that work
// anywhere, and pausing while chosen apps (a game, a video editor) are in front.

import AppKit
import Carbon.HIToolbox
import SwiftUI

/// One key with its modifiers. Kept in Carbon's terms (what RegisterEventHotKey wants), with the
/// label to show, so it doesn't depend on the keyboard layout being the same later.
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String

    init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    /// From a key press; nil unless it has Command, Control or Option, since a plain letter
    /// (or Shift and a letter) as a global shortcut would stop you typing it.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        var symbols = ""
        if flags.contains(.control) { carbon |= UInt32(controlKey); symbols += "⌃" }
        if flags.contains(.option) { carbon |= UInt32(optionKey); symbols += "⌥" }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey); symbols += "⇧" }
        if flags.contains(.command) { carbon |= UInt32(cmdKey); symbols += "⌘" }
        guard carbon & UInt32(controlKey | optionKey | cmdKey) != 0 else { return nil }
        keyCode = UInt32(event.keyCode)
        modifiers = carbon
        label = symbols + KeyCombo.keyName(code: event.keyCode, characters: event.charactersIgnoringModifiers)
    }

    private static func keyName(code: UInt16, characters: String?) -> String {
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = named[Int(code)] { return name }
        return characters?.uppercased().trimmingCharacters(in: .whitespaces).nonEmpty ?? "Key \(code)"
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// What a shortcut does. The raw value is what's saved.
enum ShortcutAction: String, CaseIterable, Identifiable {
    case next, pause, shuffle
    var id: String { rawValue }
    var title: String {
        switch self {
        case .next: return "Next Wallpaper"
        case .pause: return "Pause or Resume"
        case .shuffle: return "Shuffle Now"
        }
    }
    /// The number macOS reports back when this shortcut is pressed.
    var hotKeyID: UInt32 { UInt32(Self.allCases.firstIndex(of: self)!) + 1 }
}

/// An app that pauses the wallpaper while it's the app in front.
struct PausingApp: Codable, Equatable, Identifiable {
    let id: String          // bundle identifier
    let name: String
}

/// The keyboard shortcuts, registered with macOS through Carbon's hot key API. That needs no
/// Accessibility or Input Monitoring permission, because macOS tells MotionWall only about the
/// exact keys that were registered.
@MainActor
final class HotKeys {
    /// Called when a registered shortcut is pressed.
    var pressed: (ShortcutAction) -> Void = { _ in }

    private var registered: [ShortcutAction: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private static weak var current: HotKeys?
    private static let signature: OSType = 0x4D57_414C       // "MWAL"

    static var saved: [ShortcutAction: KeyCombo] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "shortcuts"),
                  let raw = try? JSONDecoder().decode([String: KeyCombo].self, from: data) else { return [:] }
            return Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in ShortcutAction(rawValue: key).map { ($0, value) } })
        }
        set {
            let raw = Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) })
            UserDefaults.standard.set(try? JSONEncoder().encode(raw), forKey: "shortcuts")
        }
    }

    /// Registers every saved shortcut. Returns the ones macOS refused, because another app has them.
    @discardableResult
    func start() -> [ShortcutAction: String] {
        HotKeys.current = self
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                      id.signature == HotKeys.signature,
                      let action = ShortcutAction.allCases.first(where: { $0.hotKeyID == id.id })
                else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async { MainActor.assumeIsolated { HotKeys.current?.pressed(action) } }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        return apply(HotKeys.saved)
    }

    /// Saves and registers these shortcuts. Returns a reason for each one that couldn't be used.
    func set(_ combos: [ShortcutAction: KeyCombo]) -> [ShortcutAction: String] {
        let problems = apply(combos)
        // A shortcut another app has isn't kept, so the window never shows one that doesn't work.
        HotKeys.saved = combos.filter { problems[$0.key] == nil }
        return problems
    }

    private func apply(_ combos: [ShortcutAction: KeyCombo]) -> [ShortcutAction: String] {
        registered.values.forEach { UnregisterEventHotKey($0) }
        registered = [:]
        var problems: [ShortcutAction: String] = [:]
        for (action, combo) in combos {
            // Two actions can't share one shortcut.
            if let other = combos.first(where: { $0.key != action && $0.value == combo && registered[$0.key] != nil }) {
                problems[action] = "\(combo.label) is already used for \(other.key.title)."
                continue
            }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, EventHotKeyID(signature: HotKeys.signature, id: action.hotKeyID),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { registered[action] = ref }
            else { problems[action] = "\(combo.label) is already used by macOS or another app. Try another." }
        }
        return problems
    }
}

// MARK: shortcut field

/// A field that records the next key combination you press.
struct ShortcutField: NSViewRepresentable {
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void

    func makeNSView(context: Context) -> RecorderView { RecorderView() }

    func updateNSView(_ view: RecorderView, context: Context) {
        view.combo = combo
        view.onChange = onChange
    }

    final class RecorderView: NSView {
        var combo: KeyCombo? { didSet { refresh() } }
        var onChange: (KeyCombo?) -> Void = { _ in }
        private let button = NSButton(title: "", target: nil, action: nil)
        private var recording = false { didSet { refresh() } }
        private var monitor: Any?

        override init(frame: NSRect) {
            super.init(frame: frame)
            button.bezelStyle = .rounded
            button.target = self
            button.action = #selector(toggle)
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
                button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor)])
            refresh()
        }
        required init?(coder: NSCoder) { fatalError() }

        override var intrinsicContentSize: NSSize { NSSize(width: 150, height: 24) }

        private func refresh() {
            button.title = recording ? "Type the shortcut…" : (combo?.label ?? "Click to set")
        }

        @objc private func toggle() { recording ? stop() : start() }

        private func start() {
            recording = true
            // Catches the key press before the app's menus would, so ⌘-keys can be recorded.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown {
                    if event.window !== self.window || !self.button.frame.contains(self.convert(event.locationInWindow, from: nil)) { self.stop() }
                    return event
                }
                switch Int(event.keyCode) {
                case kVK_Escape: self.stop()
                case kVK_Delete, kVK_ForwardDelete: self.stop(); self.onChange(nil)
                default:
                    if let combo = KeyCombo(event: event) { self.stop(); self.onChange(combo) } else { NSSound.beep() }
                }
                return nil
            }
        }

        private func stop() {
            recording = false
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
