// Forward-and-back loop: the video plays forward, then backward to its start, so any motion
// loops with no jump and no fade. Rendered once into `Loops`, like the blend loop.

import AVFoundation

enum ForwardAndBack {
    /// Frames held at once while reversing. Each is a display-size YUV frame (about 8 MB for a
    /// 3K display), so this bounds memory at roughly 100 MB whatever the video's length.
    private static let framesPerChunk = 12

    /// Writes the forward-and-back version of the part of `url` that plays, scaled down to fill
    /// `target` (never up), to `out`. Returns false for a part with fewer than three frames,
    /// which plays as it is.
    static func render(_ url: URL, settings: WallpaperSettings, target: CGSize, to out: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
        let (full, transform, size, fps, dataRate) = try await track.load(
            .timeRange, .preferredTransform, .naturalSize, .nominalFrameRate, .estimatedDataRate)
        let range = settings.playRange(in: full)
        let rate = Double(fps > 0 ? fps : 30)
        let upright = size.applying(transform)
        let shown = CGSize(width: abs(upright.width), height: abs(upright.height))
        guard shown.width > 0, shown.height > 0 else { return false }
        let scale = min(1, max(target.width / shown.width, target.height / shown.height))
        // Frames are decoded at this size in the file's own orientation; the output keeps the
        // file's rotation, which the player applies, as it does for the original.
        let frameSize = CGSize(width: max(2, (size.width * scale / 2).rounded() * 2),
                               height: max(2, (size.height * scale / 2).rounded() * 2))

        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
        // The source's own bitrate, scaled to the new size: more would only make a bigger file.
        let sourceBits = dataRate > 0 ? Double(dataRate) * Double(scale * scale) : .infinity
        let input = try writerInput(for: writer, size: frameSize, fps: rate, sourceBits: sourceBits)
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? failure("couldn't start writing") }
        writer.startSession(atSourceTime: .zero)
        var finished = false
        defer { if !finished { writer.cancelWriting() } }

        func append(_ buffer: CVPixelBuffer, at time: CMTime) async throws {
            while !input.isReadyForMoreMediaData {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(2))
            }
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw writer.error ?? failure("couldn't write a frame")
            }
        }

        // Forward: every frame, at its own time.
        var times: [CMTime] = []
        try await read(asset, track, size: frameSize, range: range, origin: range.start) { buffer, time in
            try await append(buffer, at: time)
            times.append(time)
        }
        guard times.count >= 3, let first = times.first, let last = times.last else { return false }

        // Backward: from the frame before the last down to the frame after the first, so the
        // video turns at each end without showing a frame twice. Frame t is shown at 2·last − t.
        // A chunk at a time from the end, since the decoder only runs forward. Chunks start and
        // end on the frame times read going forward: a reader asked to start mid-frame also hands
        // over the frame before, stamped with the start time.
        var end = times.count
        while end > 0 {
            try Task.checkCancellation()
            let start = max(0, end - framesPerChunk)
            let wanted = Set(times[start..<end])
            let rangeEnd = end < times.count ? times[end] : range.duration
            var frames: [CMTime: CVPixelBuffer] = [:]
            try await read(asset, track, size: frameSize, range: CMTimeRange(start: range.start + times[start],
                           end: range.start + rangeEnd), origin: range.start) { buffer, time in
                if wanted.contains(time) { frames[time] = buffer }      // the last one at a time wins
            }
            for time in times[start..<end].reversed() where time != last && time != first {
                guard let buffer = frames[time] else { throw failure("a frame went missing") }
                try await append(buffer, at: last + last - time)
            }
            end = start
        }

        input.markAsFinished()
        writer.endSession(atSourceTime: last + last - first)
        await writer.finishWriting()
        finished = true
        guard writer.status == .completed else { throw writer.error ?? failure("rendering stopped") }
        return true
    }

    /// Decodes the frames of `range` at `size` and hands each over with its time from `origin`. These are the file's own frames at their own times; a video composition
    /// output would resample them onto its own timeline, adding and dropping frames.
    private static func read(_ asset: AVAsset, _ track: AVAssetTrack, size: CGSize,
                             range: CMTimeRange, origin: CMTime, frame: (CVPixelBuffer, CMTime) async throws -> Void) async throws {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw failure("can't read this video") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? failure("can't read this video") }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            try await frame(buffer, CMSampleBufferGetPresentationTimeStamp(sample) - origin)
        }
        if reader.status == .failed { throw reader.error ?? failure("reading stopped") }
    }

    /// HEVC where the Mac can encode it (all Apple silicon), otherwise H.264.
    private static func writerInput(for writer: AVAssetWriter, size: CGSize, fps: Double,
                                    sourceBits: Double) throws -> AVAssetWriterInput {
        let pixels = size.width * size.height * fps
        for (codec, bitsPerPixel) in [(AVVideoCodecType.hevc, 0.1), (.h264, 0.16)] {
            let bits = max(1_000_000, min(pixels * bitsPerPixel, sourceBits))
            let settings: [String: Any] = [
                AVVideoCodecKey: codec, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(bits)],
            ]
            guard writer.canApply(outputSettings: settings, forMediaType: .video) else { continue }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) { return input }
        }
        throw failure("no video encoder")
    }

    private static func failure(_ text: String) -> NSError {
        NSError(domain: "MotionWall", code: 20, userInfo: [NSLocalizedDescriptionKey: "Forward and back: \(text)"])
    }
}
