import AVFoundation
import VideoToolbox
import AppKit
import ImageIO
import UniformTypeIdentifiers

enum VideoFormat: String, CaseIterable, Identifiable {
    case mp4
    case mov
    case gif

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mp4: return String(localized: "MP4 (H.264)")
        case .mov: return String(localized: "MOV (HEVC)")
        case .gif: return String(localized: "GIF")
        }
    }

    var fileExtension: String { rawValue }

    var utType: UTType {
        switch self {
        case .mp4: return .mpeg4Movie
        case .mov: return .quickTimeMovie
        case .gif: return .gif
        }
    }
}

enum VideoCompression: String, CaseIterable, Identifiable {
    case off
    case balanced
    case strong

    var id: String { rawValue }

    var label: LocalizedStringResource {
        switch self {
        case .off: "None"
        case .balanced: "Balanced"
        case .strong: "Strong"
        }
    }

    var summary: LocalizedStringResource {
        switch self {
        case .off: "Highest quality, largest file."
        case .balanced: "Same size, 30 frames per second, a lighter bit rate."
        case .strong: "Up to 1920 pixels wide, 30 frames per second, smallest file."
        }
    }

    static let frameRate: Int32 = 30

    /// Encoded size: the source size, scaled down to fit `maxDimension` for strong compression. Always even.
    func outputSize(for source: CGSize) -> CGSize {
        let longest = max(source.width, source.height)
        let fit = self == .strong ? min(1, 1920 / longest) : 1
        return CGSize(width: max(2, Int(source.width * fit) & ~1), height: max(2, Int(source.height * fit) & ~1))
    }

    /// Average bit rate in bits per second. HEVC needs about 60 % of H.264 for the same quality.
    func bitRate(for size: CGSize, hevc: Bool) -> Int {
        let bitsPerPixel = (self == .strong ? 0.05 : 0.08) * (hevc ? 0.6 : 1)
        return Int(size.width * size.height * Double(Self.frameRate) * bitsPerPixel)
    }

    var gifFrameRate: Double {
        switch self {
        case .off: 15
        case .balanced: 12
        case .strong: 10
        }
    }

    var gifMaxWidth: CGFloat {
        switch self {
        case .off: 960
        case .balanced: 720
        case .strong: 480
        }
    }
}

enum VideoExporter {
    @MainActor
    static func export(_ doc: VideoEditorDocument, as format: VideoFormat, compression: VideoCompression, to url: URL,
                       progress: @escaping @MainActor (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        let range = CMTimeRange(start: CMTime(seconds: doc.edits.trimStart, preferredTimescale: 600),
                                end: CMTime(seconds: doc.trimEnd, preferredTimescale: 600))
        let transparent = format == .mov && !doc.edits.showsBackground
        switch format {
        case .mp4, .mov:
            if compression != .off {
                try await encode(doc, as: format, compression: compression, transparent: transparent, range: range,
                                 to: url, progress: progress)
                break
            }
            let preset = format == .mp4 ? AVAssetExportPresetHighestQuality
                : transparent ? AVAssetExportPresetHEVCHighestQualityWithAlpha : AVAssetExportPresetHEVCHighestQuality
            guard let session = AVAssetExportSession(asset: doc.asset, presetName: preset) else {
                throw RecordingError.writerFailed
            }
            session.videoComposition = doc.videoComposition(renderSize: doc.composer.sourceSize)
            session.timeRange = range
            let watcher = Task { @MainActor in
                for await state in session.states(updateInterval: 0.1) {
                    if case .exporting(let p) = state { progress(p.fractionCompleted) }
                }
            }
            defer { watcher.cancel() }
            try await session.export(to: url, as: format == .mov ? .mov : .mp4)
        case .gif:
            try await exportGIF(doc, compression: compression, range: range, to: url, progress: progress)
        }
        progress(1)
    }

    /// Re-encodes at a set bit rate and 30 fps, which AVAssetExportSession presets can't do.
    @MainActor
    private static func encode(_ doc: VideoEditorDocument, as format: VideoFormat, compression: VideoCompression,
                               transparent: Bool, range: CMTimeRange, to url: URL,
                               progress: @escaping @MainActor (Double) -> Void) async throws {
        let size = compression.outputSize(for: doc.composer.sourceSize)
        let reader = try AVAssetReader(asset: doc.asset)
        reader.timeRange = range
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: try await doc.asset.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        videoOutput.videoComposition = doc.videoComposition(renderSize: size, frameRate: VideoCompression.frameRate)
        reader.add(videoOutput)

        let writer = try AVAssetWriter(outputURL: url, fileType: format == .mov ? .mov : .mp4)
        let codec: AVVideoCodecType = format == .mp4 ? .h264 : transparent ? .hevcWithAlpha : .hevc
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: compression.bitRate(for: size, hevc: format == .mov),
                AVVideoExpectedSourceFrameRateKey: VideoCompression.frameRate,
                AVVideoMaxKeyFrameIntervalKey: VideoCompression.frameRate * 2,
            ].merging(transparent ? [kVTCompressionPropertyKey_TargetQualityForAlpha as String: 1.0] : [:]) { $1 },
        ])
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)

        var audio: (AVAssetReaderOutput, AVAssetWriterInput)?
        let audioTracks = try await doc.asset.loadTracks(withMediaType: .audio)
        if !audioTracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            input.expectsMediaDataInRealTime = false
            reader.add(output)
            writer.add(input)
            audio = (output, input)
        }

        guard reader.startReading() else { throw reader.error ?? RecordingError.writerFailed }
        guard writer.startWriting() else { throw writer.error ?? RecordingError.writerFailed }
        writer.startSession(atSourceTime: range.start)

        let start = range.start.seconds, duration = max(range.duration.seconds, 0.001)
        let reporter = ProgressThrottle { fraction in Task { @MainActor in progress(fraction) } }
        try await withTaskCancellationHandler {
            async let video: Void = pump(videoOutput, into: videoInput, label: "video") { time in
                reporter.report((time.seconds - start) / duration)
            }
            if let audio { await pump(audio.0, into: audio.1, label: "audio") { _ in } }
            await video
            try Task.checkCancellation()
        } onCancel: {
            reader.cancelReading()
        }
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? RecordingError.writerFailed }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? RecordingError.writerFailed }
    }

    /// AVFoundation reader outputs and writer inputs are used from one serial queue only.
    private struct Pipe: @unchecked Sendable {
        let output: AVAssetReaderOutput
        let input: AVAssetWriterInput
    }

    private static func pump(_ output: AVAssetReaderOutput, into input: AVAssetWriterInput, label: String,
                             onSample: @escaping @Sendable (CMTime) -> Void) async {
        let pipe = Pipe(output: output, input: input)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            pipe.input.requestMediaDataWhenReady(on: DispatchQueue(label: "TrimShot.export.\(label)")) {
                let input = pipe.input
                while input.isReadyForMoreMediaData {
                    guard let sample = pipe.output.copyNextSampleBuffer(), input.append(sample) else {
                        input.markAsFinished()
                        done.resume()
                        return
                    }
                    onSample(sample.presentationTimeStamp)
                }
            }
        }
    }

    @MainActor
    private static func exportGIF(_ doc: VideoEditorDocument, compression: VideoCompression, range: CMTimeRange,
                                  to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws {
        let gifFrameRate = compression.gifFrameRate
        let source = doc.composer.sourceSize
        let fit = min(1, compression.gifMaxWidth / source.width)
        let generator = AVAssetImageGenerator(asset: doc.asset)
        generator.videoComposition = doc.videoComposition(
            renderSize: CGSize(width: source.width * fit, height: source.height * fit))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let start = range.start.seconds
        let times = Array(stride(from: start, to: range.end.seconds, by: 1 / gifFrameRate))
        guard !times.isEmpty,
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString,
                                                                times.count, nil) else {
            throw RecordingError.writerFailed
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / gifFrameRate],
        ] as CFDictionary
        for (index, time) in times.enumerated() {
            try Task.checkCancellation()
            let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            CGImageDestinationAddImage(destination, image, frameProperties)
            progress(Double(index + 1) / Double(times.count))
        }
        guard CGImageDestinationFinalize(destination) else { throw RecordingError.writerFailed }
    }

    /// Reports progress from export queues at most once per percent.
    private final class ProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var last = -1
        private let send: (Double) -> Void

        init(_ send: @escaping (Double) -> Void) { self.send = send }

        func report(_ fraction: Double) {
            let percent = Int(min(max(fraction, 0), 1) * 100)
            lock.lock()
            defer { lock.unlock() }
            guard percent > last else { return }
            last = percent
            send(Double(percent) / 100)
        }
    }

    static func uniqueURL(named name: String, format: VideoFormat, in folder: URL) -> URL {
        var url = folder.appendingPathComponent("\(name).\(format.fileExtension)")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) (\(counter)).\(format.fileExtension)")
            counter += 1
        }
        return url
    }
}
