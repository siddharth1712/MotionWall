// Turns any picture macOS can read into something MotionWall can use as a wallpaper: a still in a
// format the desktop accepts, or a video for an animated picture (GIF, animated PNG or WebP).

import AVFoundation
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

enum WallpaperFormats {
    /// Picture formats used as the desktop picture as they are. Anything else ImageIO reads (WebP,
    /// AVIF, JPEG XL, camera RAW, PSD…) is converted to HEIC once.
    private static let desktopReady: [UTType] = [.png, .jpeg, .heic, .heif, .tiff]

    enum Prepared {
        case picture(URL)
        case video(URL)
    }

    /// Checks `source` and returns the file to add: the original, or a converted copy in a new
    /// temporary folder (the caller adds it to the library, which copies it, then may delete the folder).
    static func prepare(_ source: URL) async throws -> Prepared {
        if Library.isPicture(source) {
            guard let image = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(image) > 0 else {
                throw problem("MotionWall can't open that picture. Try a .png, .jpg or .heic file.")
            }
            if CGImageSourceGetCount(image) > 1, let video = try await animation(image, name: source) {
                return .video(video)
            }
            let type = UTType(filenameExtension: source.pathExtension)
            if let type, desktopReady.contains(where: { type.conforms(to: $0) }) { return .picture(source) }
            return .picture(try heic(image, name: source))
        }
        let tracks = (try? await AVURLAsset(url: source).loadTracks(withMediaType: .video)) ?? []
        guard !tracks.isEmpty else {
            let ext = source.pathExtension.uppercased()
            throw problem(ext.isEmpty ? "That file has no video MotionWall can play."
                : "macOS can't play \(ext) videos, so MotionWall can't either. Convert it to MP4 or MOV first, or choose another video.")
        }
        return .video(source)
    }

    private static func problem(_ text: String) -> NSError {
        NSError(domain: "MotionWall", code: 10, userInfo: [NSLocalizedDescriptionKey: text])
    }

    private static func scratch(_ name: URL, ext: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MotionWall-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name.deletingPathExtension().lastPathComponent).appendingPathExtension(ext)
    }

    /// The first frame as HEIC, upright.
    private static func heic(_ image: CGImageSource, name: URL) throws -> URL {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 8192] as CFDictionary
        guard let frame = CGImageSourceCreateThumbnailAtIndex(image, 0, options) else {
            throw problem("MotionWall can't read that picture.")
        }
        let out = try scratch(name, ext: "heic")
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            throw problem("MotionWall couldn't convert that picture.")
        }
        CGImageDestinationAddImage(dest, frame, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw problem("MotionWall couldn't convert that picture.") }
        return out
    }

    /// How long frame `i` shows, from whichever animation dictionary the format uses.
    private static func delay(_ image: CGImageSource, _ i: Int) -> Double {
        let props = CGImageSourceCopyPropertiesAtIndex(image, i, nil) as? [CFString: Any] ?? [:]
        let keys: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
        ]
        for (dict, unclamped, clamped) in keys {
            guard let d = props[dict] as? [CFString: Any] else { continue }
            let value = (d[unclamped] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? (d[clamped] as? Double) ?? 0
            // Browsers show very short delays as 0.1 s; so does MotionWall.
            return value < 0.02 ? 0.1 : value
        }
        return 0.1
    }

    /// An animated picture as an H.264 video, each frame shown for its own delay. Transparent
    /// areas become black. nil if it turns out to have one frame.
    private static func animation(_ image: CGImageSource, name: URL) async throws -> URL? {
        let count = CGImageSourceGetCount(image)
        guard count > 1, let first = CGImageSourceCreateImageAtIndex(image, 0, nil) else { return nil }
        // Even dimensions, at most 4K on the long side.
        let scale = min(1, 3840 / Double(max(first.width, first.height)))
        let width = max(2, Int(Double(first.width) * scale) / 2 * 2)
        let height = max(2, Int(Double(first.height) * scale) / 2 * 2)

        let out = try scratch(name, ext: "mp4")
        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? problem("MotionWall couldn't convert that animation.") }
        writer.startSession(atSourceTime: .zero)

        let timescale: CMTimeScale = 600
        var time = CMTime.zero
        var last: CVPixelBuffer?
        for i in 0..<count {
            try Task.checkCancellation()
            guard let frame = CGImageSourceCreateImageAtIndex(image, i, nil),
                  let pool = adaptor.pixelBufferPool else { continue }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                   bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                ctx.interpolationQuality = .high
                ctx.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: time)
            last = buffer
            time = time + CMTime(seconds: delay(image, i), preferredTimescale: timescale)
        }
        // Hold the last frame for its delay, so the loop timing is right.
        if let last {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(last, withPresentationTime: time - CMTime(value: 1, timescale: timescale))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: time)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? problem("MotionWall couldn't convert that animation.") }
        return out
    }
}
