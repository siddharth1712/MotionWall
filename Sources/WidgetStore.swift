// Desktop widgets: what each one shows and how it looks, saved in widgets.json, plus the fonts
// people add for them.

import AppKit
import Combine
import CoreText

struct DesktopWidget: Identifiable, Equatable, Codable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case dayDate, clock, date, text, countdown, battery, quote
        var id: String { rawValue }
        var title: String {
            switch self {
            case .dayDate: return "Day and Date"
            case .clock: return "Clock"
            case .date: return "Date"
            case .text: return "Text"
            case .countdown: return "Countdown"
            case .battery: return "Battery"
            case .quote: return "Line of the Day"
            }
        }
        var symbol: String {
            switch self {
            case .dayDate: return "calendar"
            case .clock: return "clock"
            case .date: return "calendar.badge.clock"
            case .text: return "textformat"
            case .countdown: return "hourglass"
            case .battery: return "battery.75percent"
            case .quote: return "quote.bubble"
            }
        }
    }

    enum Weight: String, Codable, CaseIterable, Identifiable {
        case ultraLight, light, regular, medium, bold
        var id: String { rawValue }
        var title: String { rawValue == "ultraLight" ? "Ultra Light" : rawValue.capitalized }
    }

    var id = UUID()
    var kind: Kind
    /// Where the widget's centre sits, as a fraction of the main display (0,0 = top left).
    var x = 0.5
    var y = 0.16
    var scale = 1.0
    /// The large line: the day name, the clock digits, the date or the text.
    var font = "Avenir Next"
    var weight = Weight.light
    /// Extra space between letters of the large line, as a fraction of its size.
    var letterSpacing = 0.45
    var uppercase = true
    /// The smaller lines under it.
    var detailFont = "Avenir Next"
    var color = "#FFFFFF"
    var shadow = true
    var opacity = 1.0
    var use24Hour = false
    var showSeconds = false
    var showDay = true
    var showDate = true
    var showTime = true
    var text = "Make something today."
    /// The day a Countdown counts down to.
    var countdownDate = Calendar.current.date(byAdding: .day, value: 30, to: Calendar.current.startOfDay(for: .now)) ?? .now

    init(kind: Kind) {
        self.kind = kind
        switch kind {
        case .dayDate: break
        case .clock: y = 0.2; weight = .ultraLight; letterSpacing = 0.02; showDate = true
        case .date: y = 0.12; letterSpacing = 0.3
        case .text: y = 0.85; weight = .regular; letterSpacing = 0.05; uppercase = false
        case .countdown: y = 0.2; weight = .ultraLight; letterSpacing = 0.1; text = "days to go"
        case .battery: y = 0.12; weight = .light; letterSpacing = 0.2
        case .quote:
            y = 0.85; weight = .regular; letterSpacing = 0.05; uppercase = false
            text = "Make something today.\nSmall steps count.\nBegin where you are."
        }
    }

    // Older or hand-edited files may lack newer settings; each missing one keeps its default.
    enum CodingKeys: String, CodingKey {
        case id, kind, x, y, scale, font, weight, letterSpacing, uppercase, detailFont, color, shadow, opacity,
             use24Hour, showSeconds, showDay, showDate, showTime, text, countdownDate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decode(Kind.self, forKey: .kind))
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws {
            if let v = try c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
        try read(.id, &id); try read(.x, &x); try read(.y, &y); try read(.scale, &scale)
        try read(.font, &font); try read(.weight, &weight); try read(.letterSpacing, &letterSpacing)
        try read(.uppercase, &uppercase); try read(.detailFont, &detailFont); try read(.color, &color)
        try read(.shadow, &shadow); try read(.opacity, &opacity); try read(.use24Hour, &use24Hour)
        try read(.showSeconds, &showSeconds); try read(.showDay, &showDay); try read(.showDate, &showDate)
        try read(.showTime, &showTime); try read(.text, &text); try read(.countdownDate, &countdownDate)
    }
}

@MainActor
final class WidgetStore: ObservableObject {
    static let shared = WidgetStore()
    static let file = Library.folder.appendingPathComponent("widgets.json")

    @Published var widgets: [DesktopWidget] = [] { didSet { scheduleSave() } }
    /// While true, widgets sit above the desktop icons and can be dragged.
    @Published var moving = false
    /// Set when widgets.json couldn't be read, so it isn't overwritten until something changes.
    private(set) var loadError: String?
    private var saveWork: DispatchWorkItem?

    private init() {
        guard let data = try? Data(contentsOf: Self.file) else { return }
        do {
            let decoded = try JSONDecoder().decode([DesktopWidget].self, from: data)
            widgets = decoded
            saveWork?.cancel()      // just loaded: nothing to write back
        } catch {
            loadError = "\(Self.file.path): \(error.localizedDescription)"
        }
    }

    func add(_ kind: DesktopWidget.Kind) -> DesktopWidget {
        var w = DesktopWidget(kind: kind)
        // Stack new widgets a little below each other so they don't land on top of one another.
        let taken = widgets.filter { abs($0.x - w.x) < 0.05 && abs($0.y - w.y) < 0.05 }.count
        w.y = min(0.9, w.y + Double(taken) * 0.08)
        widgets.append(w)
        return w
    }

    func remove(_ id: UUID) { widgets.removeAll { $0.id == id } }

    /// Dragging changes positions many times a second; write the file once things settle.
    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = widgets
        let work = DispatchWorkItem {
            do {
                try FileManager.default.createDirectory(at: Library.folder, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(snapshot).write(to: Self.file, options: .atomic)
            } catch {
                NSLog("MotionWall: couldn't save widgets: \(error)")
            }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

/// Fonts people add for widgets are copied into MotionWall's folder and registered for this app
/// only, so they work whether or not they're installed in Font Book.
enum WidgetFonts {
    static let folder = Library.folder.appendingPathComponent("Fonts")
    static let popular = ["Avenir Next", "Helvetica Neue", "Futura", "Gill Sans", "Optima", "Didot",
                          "Baskerville", "Copperplate", "Menlo", "American Typewriter", "Snell Roundhand"]
    static let fileTypes = ["otf", "ttf", "ttc", "otc"]

    /// Family names of the added fonts, in the order they were added.
    private(set) static var added: [String] = []

    static var all: [String] { NSFontManager.shared.availableFontFamilies }

    static func registerAll() {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? [])
            .filter { fileTypes.contains($0.pathExtension.lowercased()) }
            .sorted { creation($0) < creation($1) }
        for file in files { _ = register(file) }
    }

    /// Copies a font file in and returns its family name.
    static func add(_ source: URL) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(source.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            CTFontManagerUnregisterFontsForURL(dest as CFURL, .process, nil)
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: source, to: dest)
        guard let family = register(dest) else {
            try? FileManager.default.removeItem(at: dest)
            throw NSError(domain: "MotionWall", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "\(source.lastPathComponent) isn't a font file macOS can read."])
        }
        return family
    }

    private static func register(_ url: URL) -> String? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let family = descriptors.lazy.compactMap({
                  CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }).first
        else { return nil }
        var error: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            // Already registered (for example, also installed in Font Book) still means it's usable.
            let code = (error?.takeRetainedValue()).map { CFErrorGetCode($0) } ?? 0
            if code != CTFontManagerError.alreadyRegistered.rawValue { return nil }
        }
        if !added.contains(family) { added.append(family) }
        return family
    }

    private static func creation(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }
}
