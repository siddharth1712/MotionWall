// What you've chosen for one wallpaper file: how it loops, the part that plays, its speed, how
// dark it is, whether it fills the screen, and whether it's a favourite. Library owns where these
// are kept; everything that shows a wallpaper reads them from there.

import AVFoundation

struct WallpaperSettings: Codable, Equatable {
    var loop: LoopStyle
    /// Seconds into the video where it starts playing.
    var start: Double = 0
    /// Seconds into the video where it stops; nil plays to the end.
    var end: Double? = nil
    var speed: Double = 1
    /// How much darker it's shown: 0 (as it is) to 0.7.
    var dim: Double = 0
    /// Show all of it, with black bars, rather than filling the screen.
    var fit = false
    var favourite = false

    static let speeds: [Double] = [0.5, 0.75, 1, 1.5, 2]
    static let maxDim = 0.7
    /// The shortest part of a video that can be kept.
    static let shortest = 1.0

    init(loop: LoopStyle) { self.loop = loop }

    var isTrimmed: Bool { start > 0 || end != nil }

    /// Settings read from storage are kept within the ranges the app offers.
    var clamped: WallpaperSettings {
        var s = self
        s.start = max(0, start.isFinite ? start : 0)
        if let e = end, !(e.isFinite && e > s.start) { s.end = nil }
        s.speed = speed.isFinite ? min(4, max(0.25, speed)) : 1
        s.dim = dim.isFinite ? min(Self.maxDim, max(0, dim)) : 0
        return s
    }

    /// The part of a video with time range `range` that plays: at least `shortest` seconds, or
    /// the whole video if it's shorter.
    func playRange(in range: CMTimeRange) -> CMTimeRange {
        let duration = range.duration.seconds
        guard isTrimmed, duration > Self.shortest else { return range }
        let s = min(start, duration - Self.shortest)
        var e = min(end ?? duration, duration)
        if e - s < Self.shortest { e = s + Self.shortest }
        return CMTimeRange(start: range.start + CMTime(seconds: s, preferredTimescale: 600),
                           end: range.start + CMTime(seconds: e, preferredTimescale: 600))
    }

    /// Part of a rendered file's name: what changes the frames (not speed, darkness or fit,
    /// which are applied while playing).
    var trimTag: String {
        guard isTrimmed else { return "" }
        return "-t\(Int((start * 1000).rounded()))-\(end.map { String(Int(($0 * 1000).rounded())) } ?? "end")"
    }

    // Missing keys take their defaults, so settings saved by an older version still load.
    private enum Keys: String, CodingKey { case loop, start, end, speed, dim, fit, favourite }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        loop = try c.decodeIfPresent(LoopStyle.self, forKey: .loop) ?? Library.defaultLoopStyle
        start = try c.decodeIfPresent(Double.self, forKey: .start) ?? 0
        end = try c.decodeIfPresent(Double.self, forKey: .end)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        dim = try c.decodeIfPresent(Double.self, forKey: .dim) ?? 0
        fit = try c.decodeIfPresent(Bool.self, forKey: .fit) ?? false
        favourite = try c.decodeIfPresent(Bool.self, forKey: .favourite) ?? false
    }
}
