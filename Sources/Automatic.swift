// Changing the wallpaper by itself: shuffling on a timer, following light and dark appearance,
// and showing a rainy or snowy wallpaper while it rains or snows. `Automatic` owns these rules
// and their state; the app delegate shows whatever wallpapers Library then holds.

import AppKit

struct AutomaticSettings: Codable, Equatable {
    /// The one rule that picks your everyday wallpaper.
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case off, shuffle, appearance
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return "Off"
            case .shuffle: return "Shuffle"
            case .appearance: return "Light and Dark"
            }
        }
    }
    var mode = Mode.off
    /// Minutes between shuffles.
    var shuffleMinutes = 60
    var favouritesOnly = false
    /// Library keys (see `Library.key(for:)`) of the light and dark wallpapers.
    var light: String?
    var dark: String?

    var weather = false
    var place: Place?
    var rain: String?
    var snow: String?

    struct Place: Codable, Equatable {
        let name: String
        let latitude: Double
        let longitude: Double
    }

    static let shuffleChoices: [(minutes: Int, title: String)] = [
        (15, "Every 15 minutes"), (60, "Every hour"), (360, "Every 6 hours"), (1440, "Every day")]

    init() {}
    // Missing keys take their defaults, so settings from an older version still load.
    private enum Keys: String, CodingKey { case mode, shuffleMinutes, favouritesOnly, light, dark, weather, place, rain, snow }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        mode = (try? c.decodeIfPresent(Mode.self, forKey: .mode)) ?? .off
        shuffleMinutes = max(15, (try? c.decodeIfPresent(Int.self, forKey: .shuffleMinutes)) ?? 60)
        favouritesOnly = (try? c.decodeIfPresent(Bool.self, forKey: .favouritesOnly)) ?? false
        light = try? c.decodeIfPresent(String.self, forKey: .light)
        dark = try? c.decodeIfPresent(String.self, forKey: .dark)
        weather = (try? c.decodeIfPresent(Bool.self, forKey: .weather)) ?? false
        place = try? c.decodeIfPresent(Place.self, forKey: .place)
        rain = try? c.decodeIfPresent(String.self, forKey: .rain)
        snow = try? c.decodeIfPresent(String.self, forKey: .snow)
    }

    static var saved: AutomaticSettings {
        get {
            UserDefaults.standard.data(forKey: "automatic")
                .flatMap { try? JSONDecoder().decode(AutomaticSettings.self, from: $0) } ?? AutomaticSettings()
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "automatic") }
    }
}

/// The weather MotionWall reacts to.
enum Sky: String, Equatable {
    case clear, rain, snow
    var title: String {
        switch self {
        case .clear: return "No rain or snow"
        case .rain: return "Raining"
        case .snow: return "Snowing"
        }
    }

    /// From a WMO weather code, as Open-Meteo reports it.
    init(code: Int) {
        switch code {
        case 51...67, 80...82, 95...99: self = .rain     // drizzle, rain, showers, thunderstorms
        case 71...77, 85...86: self = .snow              // snow, snow grains, snow showers
        default: self = .clear
        }
    }
}

@MainActor
final class Automatic {
    /// Called after Library's wallpapers change, so they're shown.
    var changed: () -> Void = {}
    /// Called when what the window shows about these rules changes (the weather, errors).
    var statusChanged: () -> Void = {}

    private(set) var sky: Sky?
    private(set) var weatherProblem: String?
    private var lastWeatherCheck: Date?
    /// The sky when you last chose a wallpaper yourself: the weather wallpaper waits until it changes.
    private var dismissedSky: Sky?
    private var appearanceObservation: NSKeyValueObservation?
    private var timer: Timer?

    private var settings: AutomaticSettings { AutomaticSettings.saved }

    func start() {
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.followAppearance() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = 10
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshWeather() }
        }
        followAppearance()
        tick()
    }

    /// Settings changed in the window: apply them now.
    func settingsChanged() {
        lastWeatherCheck = nil
        dismissedSky = nil              // new weather settings show straight away
        if !settings.weather { setSky(nil) }
        followAppearance()
        tick()
        statusChanged()
    }

    /// You chose a wallpaper yourself: the shuffle timer starts over, and a weather wallpaper
    /// steps aside until the weather changes.
    func userChose() {
        UserDefaults.standard.set(Date(), forKey: "lastShuffle")
        if Library.weatherWallpaper != nil {
            dismissedSky = sky
            Library.weatherWallpaper = nil
        }
    }

    /// Checks the weather now rather than at the next half hour (after waking, for example).
    func refreshWeather() {
        lastWeatherCheck = nil
        tick()
    }

    private func tick() {
        let s = settings
        if s.mode == .shuffle {
            let last = UserDefaults.standard.object(forKey: "lastShuffle") as? Date ?? .distantPast
            if Date().timeIntervalSince(last) >= Double(s.shuffleMinutes) * 60 - 5 { shuffle() }
        }
        if s.weather, s.place != nil,
           lastWeatherCheck.map({ Date().timeIntervalSince($0) >= 30 * 60 }) ?? true {
            lastWeatherCheck = Date()
            Task { await checkWeather() }
        }
    }

    // MARK: shuffle

    /// A different wallpaper at random from your favourites (if chosen, and you have two or
    /// more) or everything you have, on every display, or on each display separately.
    func shuffle() {
        UserDefaults.standard.set(Date(), forKey: "lastShuffle")
        let all = Library.collection
        let favourites = all.filter { Library.settings(for: $0).favourite }
        let pool = settings.favouritesOnly && favourites.count >= 2 ? favourites : all
        guard pool.count >= 2 else { return }
        func pick(avoiding current: URL?) -> URL? {
            pool.filter { $0.standardizedFileURL != current?.standardizedFileURL }.randomElement()
        }
        if Library.ownWallpapers.isEmpty {
            if let next = pick(avoiding: Library.currentWallpaper) { Library.use(next, display: nil) }
        } else {
            for screen in NSScreen.screens {
                let key = Library.displayKey(screen)
                if let next = pick(avoiding: Library.wallpaper(forDisplay: key)) { Library.use(next, display: key) }
            }
        }
        changed()
    }

    // MARK: light and dark

    private func followAppearance() {
        let s = settings
        guard s.mode == .appearance else { return }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard let file = Library.file(forKey: dark ? s.dark : s.light),
              file.standardizedFileURL != Library.currentWallpaper?.standardizedFileURL || !Library.ownWallpapers.isEmpty
        else { return }
        Library.use(file, display: nil)
        changed()
    }

    // MARK: weather

    /// Finds a place by name with Open-Meteo's geocoding. Only the name you type is sent.
    static func findPlace(_ name: String) async throws -> AutomaticSettings.Place {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1")]
        struct Result: Decodable {
            struct Hit: Decodable { let name: String; let latitude: Double; let longitude: Double; let country: String?; let admin1: String? }
            let results: [Hit]?
        }
        let hit = try await fetch(Result.self, from: c.url!).results?.first
        guard let hit else { throw problem("No place called “\(name)” was found. Try the name of a nearby city.") }
        let label = [hit.name, hit.admin1, hit.country].compactMap { $0 }.reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }.joined(separator: ", ")
        return .init(name: label, latitude: hit.latitude, longitude: hit.longitude)
    }

    private func checkWeather() async {
        guard let place = settings.place else { return }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [.init(name: "latitude", value: String(format: "%.2f", place.latitude)),
                        .init(name: "longitude", value: String(format: "%.2f", place.longitude)),
                        .init(name: "current", value: "weather_code")]
        struct Result: Decodable { struct Current: Decodable { let weather_code: Int }; let current: Current }
        do {
            let code = try await Self.fetch(Result.self, from: c.url!).current.weather_code
            weatherProblem = nil
            guard settings.weather else { return }
            setSky(Sky(code: code))
        } catch {
            weatherProblem = "Couldn't check the weather: \(error.localizedDescription)"
            lastWeatherCheck = Date().addingTimeInterval(-25 * 60)     // try again in about 5 minutes
        }
        statusChanged()
    }

    private func setSky(_ new: Sky?) {
        if new != sky { dismissedSky = nil }
        sky = new
        let s = settings
        var file: URL?
        if new != dismissedSky {
            switch new {
            case .rain: file = Library.file(forKey: s.rain)
            case .snow: file = Library.file(forKey: s.snow)
            default: file = nil
            }
        }
        guard file?.standardizedFileURL != Library.weatherWallpaper?.standardizedFileURL else { return }
        Library.weatherWallpaper = file
        changed()
    }

    private static func fetch<T: Decodable>(_ type: T.Type, from url: URL) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw problem("The weather service didn't answer.") }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func problem(_ text: String) -> NSError {
        NSError(domain: "MotionWall", code: 30, userInfo: [NSLocalizedDescriptionKey: text])
    }
}
