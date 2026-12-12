// Sample videos people can try with one click. The list lives in the motionwall-media repo, so
// samples can be added or swapped without a new app release; the copy below is used until it
// loads (or if it can't). The videos are files on that repo's "samples-v1" release.

import CryptoKit
import Foundation

struct SampleVideo: Codable, Equatable {
    let name: String
    let description: String
    let url: URL
    let bytes: Int
    let sha256: String
    /// A small still picture for the Wallpaper window. Optional in samples.json.
    var preview: URL? = nil

    /// The file name MotionWall saves it as, which is also what the menu shows as playing.
    var fileName: String { "\(name).mp4" }
}

enum Samples {
    static let listURL = URL(string: "https://raw.githubusercontent.com/siddharth1712/motionwall-media/main/samples.json")!
    private static let release = "https://github.com/siddharth1712/motionwall-media/releases/download/samples-v1/"
    private static let previews = "https://cdn.jsdelivr.net/gh/siddharth1712/motionwall-media@v3/previews/"

    static let builtIn: [SampleVideo] = [
        SampleVideo(name: "Flow", description: "Slow blue brushstrokes in the dark",
                    url: URL(string: release + "Flow.mp4")!, bytes: 45_323_676,
                    sha256: "dad7ce538700a63b4641b0420990e2c3278688f16b60d0c6193e05aa777f2554",
                    preview: URL(string: previews + "Flow.jpg")),
        SampleVideo(name: "Neon City", description: "A glowing city of neon towers at night",
                    url: URL(string: release + "Neon-City.mp4")!, bytes: 60_577_279,
                    sha256: "4450266fd563ef2b2e17b035f7ef898791dcd72bbce72ef97e63cb1eda92d020",
                    preview: URL(string: previews + "Neon-City.jpg")),
        SampleVideo(name: "Night Room", description: "A quiet room of old computers at night",
                    url: URL(string: release + "Night-Room.mp4")!, bytes: 1_984_315,
                    sha256: "13b02580cb9acca2f28f1e0811b1cf1803a741d932ddcbaf78f5de58fa799abe",
                    preview: URL(string: previews + "Night-Room.jpg")),
        // The release's file names for these two are the wrong way round: Water.mp4 is the rain.
        SampleVideo(name: "Rain", description: "Rain on a corner shop in a forest",
                    url: URL(string: release + "Water.mp4")!, bytes: 56_876_999,
                    sha256: "d9f50338cec108b6690ae452c37f03161d52fb39e8420ebb9b7265e5fa7349b5",
                    preview: URL(string: previews + "Water.jpg")),
        SampleVideo(name: "Water", description: "Calm water",
                    url: URL(string: release + "Rain.mp4")!, bytes: 13_473_740,
                    sha256: "f949737a78a3f6a93e70ff79b0884e8a3dac940eed7dcab16400931a9bf6e001",
                    preview: URL(string: previews + "Rain.jpg")),
    ]

    /// Read and replaced on the main thread only.
    private(set) static var list = builtIn
    private static var refreshed = false

    /// Loads the current list once per launch. Keeps the built-in list if it can't.
    @MainActor static func refreshOnce() async {
        guard !refreshed else { return }
        refreshed = true
        struct Manifest: Decodable { let samples: [SampleVideo] }
        do {
            var request = URLRequest(url: listURL, timeoutInterval: 15)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let samples = try JSONDecoder().decode(Manifest.self, from: data).samples.compactMap(checked)
            if !samples.isEmpty { list = samples }
        } catch {
            NSLog("MotionWall: couldn't load the sample list: \(error)")
        }
    }

    /// The list arrives from the internet, so each entry must point at MotionWall's own repo: its
    /// video on that repo's GitHub releases, its preview on jsDelivr's copy of that repo. Anything
    /// else is dropped (a preview elsewhere is just left out). The name becomes a file name.
    static func checked(_ s: SampleVideo) -> SampleVideo? {
        func from(_ url: URL, host: String, path: String) -> Bool {
            url.scheme == "https" && url.host == host && url.user == nil && url.port == nil && url.path.hasPrefix(path)
        }
        let nameOK = !s.name.isEmpty && s.name.count <= 60 && !s.name.hasPrefix(".")
            && s.name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !"/:\\".unicodeScalars.contains($0) }
        guard nameOK, s.bytes > 0, s.bytes < 2_000_000_000,
              s.sha256.count == 64, s.sha256.allSatisfy(\.isHexDigit),
              from(s.url, host: "github.com", path: "/siddharth1712/motionwall-media/releases/download/")
        else { return nil }
        var sample = s
        if let preview = s.preview, !from(preview, host: "cdn.jsdelivr.net", path: "/gh/siddharth1712/motionwall-media@") {
            sample.preview = nil
        }
        return sample
    }

    /// The downloaded copy of a sample, if it's there and the right size. Checked in full with
    /// SHA-256 when it was downloaded.
    static func downloaded(_ sample: SampleVideo) -> URL? {
        let url = Library.samples.appendingPathComponent(sample.fileName)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
        return size == sample.bytes ? url : nil
    }

    /// Downloads a sample, checks it's exactly the expected file, and keeps it in
    /// `Library.samples`, so choosing it again needs no download.
    static func download(_ sample: SampleVideo, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: Library.samples, withIntermediateDirectories: true)
        let staged = Library.samples.appendingPathComponent(".downloading-\(UUID().uuidString).mp4")
        defer { try? fm.removeItem(at: staged) }
        try await fetch(sample.url, to: staged, progress: progress)
        let size = (try fm.attributesOfItem(atPath: staged.path)[.size] as? Int) ?? 0
        guard size == sample.bytes, try sha256(of: staged) == sample.sha256.lowercased() else {
            throw NSError(domain: "MotionWall", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "The download of \(sample.name) didn't arrive complete. Please try again."])
        }
        let dest = Library.samples.appendingPathComponent(sample.fileName)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: staged, to: dest)
        return dest
    }

    /// Deletes a downloaded sample to free space, with its settings, loop files and still. Not
    /// while it's a wallpaper.
    static func deleteDownload(_ sample: SampleVideo) {
        guard let url = downloaded(sample), !Library.isInUse(url) else { return }
        try? FileManager.default.removeItem(at: url)
        Library.forgetSettings(of: url)
        Library.pruneRendered()
    }

    private static func fetch(_ url: URL, to dest: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        final class Box: @unchecked Sendable { var task: URLSessionDownloadTask?; var timer: Timer? }
        let box = Box()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                let task = URLSession.shared.downloadTask(with: url) { tmp, response, error in
                    // `tmp` is deleted when this returns, so move it now.
                    let result: Result<Void, Error>
                    if let error {
                        result = .failure(error)
                    } else if let code = (response as? HTTPURLResponse)?.statusCode, code != 200 {
                        result = .failure(NSError(domain: "MotionWall", code: code, userInfo: [NSLocalizedDescriptionKey:
                            "The server answered \(code)."]))
                    } else if let tmp {
                        result = Result { try FileManager.default.moveItem(at: tmp, to: dest) }
                    } else {
                        result = .failure(URLError(.unknown))
                    }
                    DispatchQueue.main.async { box.timer?.invalidate() }
                    done.resume(with: result)
                }
                box.task = task
                DispatchQueue.main.async {
                    box.timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                        progress(task.progress.fractionCompleted)
                    }
                }
                task.resume()
            }
        } onCancel: {
            box.task?.cancel()
        }
    }

    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
