// The Automatic section of the MotionWall window: shuffle, light and dark, the weather, and links
// for Focus and Shortcuts.

import AppKit
import SwiftUI

struct AutomaticPane: View {
    @ObservedObject var model: AppModel
    @State private var placeText = ""
    @State private var finding = false
    @State private var placeProblem: String?
    @State private var linkFile: URL?
    @State private var copied = false

    private var a: AutomaticSettings { model.automatic }

    var body: some View {
        Form {
            everyday
            weather
            focus
        }
        .formStyle(.grouped)
        .onAppear { placeText = a.place?.name ?? "" }
    }

    // MARK: everyday

    @ViewBuilder private var everyday: some View {
        Section {
            Picker("Change my wallpaper", selection: Binding(get: { a.mode }, set: { m in model.update { $0.mode = m } })) {
                ForEach(AutomaticSettings.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            switch a.mode {
            case .off:
                Text("Your wallpaper changes only when you choose one.").foregroundStyle(.secondary)
            case .shuffle:
                Picker("How often", selection: Binding(get: { a.shuffleMinutes }, set: { v in model.update { $0.shuffleMinutes = v } })) {
                    ForEach(AutomaticSettings.shuffleChoices, id: \.minutes) { Text($0.title).tag($0.minutes) }
                }
                Toggle(isOn: Binding(get: { a.favouritesOnly }, set: { v in model.update { $0.favouritesOnly = v } })) {
                    Text("Only my favourites")
                    Text(favouritesNote)
                }
                HStack {
                    Spacer()
                    Button("Shuffle Now") { model.actions.shuffle() }
                        .disabled(model.collection.count < 2)
                }
            case .appearance:
                wallpaperPicker("In Light Mode", key: \.light)
                wallpaperPicker("In Dark Mode", key: \.dark)
            }
        } header: {
            Text("Every day")
        } footer: {
            Group {
                switch a.mode {
                case .shuffle where model.collection.count < 2:
                    Text("Add at least two wallpapers in the Wallpaper section to shuffle.")
                case .shuffle:
                    Text("Picks one of your wallpapers at random. With different wallpapers on each display, each display shuffles.")
                case .appearance:
                    Text("Follows System Settings › Appearance, including Auto, which turns dark in the evening.")
                case .off:
                    EmptyView()
                }
            }
            .foregroundStyle(.secondary)
        }
    }

    private var favouritesNote: String {
        let count = model.collection.filter { model.settings(of: $0).favourite }.count
        switch count {
        case 0: return "You have no favourites yet. Right-click a wallpaper to add one."
        case 1: return "You have one favourite. With fewer than two, all your wallpapers are used."
        default: return "You have \(count) favourites."
        }
    }

    // MARK: weather

    @ViewBuilder private var weather: some View {
        Section {
            Toggle(isOn: Binding(get: { a.weather }, set: { v in model.update { $0.weather = v } })) {
                Text("Change with the weather")
                Text("Shows a wallpaper of your choice while it rains or snows, then goes back to yours.")
            }
            if a.weather {
                LabeledContent("Where") {
                    HStack {
                        TextField("City", text: $placeText, prompt: Text("Your city"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 220)
                            .onSubmit(findPlace)
                        Button(finding ? "Finding…" : "Find", action: findPlace)
                            .disabled(finding || placeText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if let placeProblem {
                    Text(placeProblem).font(.callout).foregroundStyle(.red)
                } else if let place = a.place {
                    LabeledContent("Now") {
                        Text(model.weatherProblem ?? (model.sky.map { "\($0.title) in \(place.name)" } ?? "Checking \(place.name)…"))
                            .foregroundStyle(.secondary)
                    }
                }
                wallpaperPicker("When it rains", key: \.rain)
                wallpaperPicker("When it snows", key: \.snow)
            }
        } header: {
            Text("Weather")
        } footer: {
            if a.weather {
                Text("MotionWall asks Open-Meteo (open-meteo.com), a free weather service, every 30 minutes. It sends the city you type once, then only its rounded location. Nothing else is sent.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func findPlace() {
        let name = placeText.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        finding = true
        placeProblem = nil
        Task {
            defer { finding = false }
            do {
                let place = try await Automatic.findPlace(name)
                placeText = place.name
                model.update { $0.place = place }
            } catch {
                placeProblem = error.localizedDescription
            }
        }
    }

    // MARK: focus and links

    @ViewBuilder private var focus: some View {
        Section {
            Text("macOS doesn't tell other apps which Focus is on, so this uses the Shortcuts app. Make an automation there that opens a MotionWall link when your Focus turns on:")
            VStack(alignment: .leading, spacing: 4) {
                Text("1. Choose a wallpaper below and click Copy Link.")
                Text("2. In Shortcuts, click Automation in the sidebar, then the + button.")
                Text("3. Choose Focus, pick a Focus, choose when it turns on, then click Next.")
                Text("4. Add the Open URLs action and paste the link into it.")
                Text("If Shortcuts has no Automation in its sidebar, this version of macOS can't do it yet.")
            }
            .foregroundStyle(.secondary)
            Picker("Wallpaper", selection: $linkFile) {
                Text("Choose…").tag(URL?.none)
                ForEach(model.collection, id: \.self) { Text(name($0)).tag(URL?.some($0)) }
            }
            HStack {
                Text(linkFile.map(link) ?? "motionwall://use?name=…")
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1)
                    .foregroundStyle(linkFile == nil ? .tertiary : .primary)
                Spacer()
                Button(copied ? "Copied" : "Copy Link") {
                    guard let linkFile else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link(linkFile), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                .disabled(linkFile == nil)
            }
            Button("Open Shortcuts") {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.shortcuts") {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
        } header: {
            Text("Focus")
        } footer: {
            Text("Other links work the same way, in Shortcuts or anywhere: motionwall://next, motionwall://shuffle, motionwall://pause and motionwall://resume.")
                .foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func name(_ file: URL) -> String { file.deletingPathExtension().lastPathComponent }

    private func link(_ file: URL) -> String {
        var c = URLComponents()
        c.scheme = "motionwall"
        c.host = "use"
        c.queryItems = [.init(name: "name", value: name(file))]
        return c.string ?? "motionwall://use"
    }

    // MARK: helpers

    private func wallpaperPicker(_ title: String, key: WritableKeyPath<AutomaticSettings, String?>) -> some View {
        Picker(title, selection: Binding(get: { a[keyPath: key] }, set: { v in model.update { $0[keyPath: key] = v } })) {
            Text("None").tag(String?.none)
            ForEach(model.collection, id: \.self) { file in
                Text(name(file)).tag(String?.some(Library.key(for: file)))
            }
            if let current = a[keyPath: key], !model.collection.contains(where: { Library.key(for: $0) == current }) {
                Text("A removed wallpaper").tag(String?.some(current))
            }
        }
    }
}
