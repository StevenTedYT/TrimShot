import AVFoundation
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

enum VideoExporter {
    static let gifFrameRate = 15.0
    static let gifMaxWidth: CGFloat = 960

    @MainActor
    static func export(_ doc: VideoEditorDocument, as format: VideoFormat, to url: URL,
                       progress: @escaping @MainActor (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        let range = CMTimeRange(start: CMTime(seconds: doc.edits.trimStart, preferredTimescale: 600),
                                end: CMTime(seconds: doc.trimEnd, preferredTimescale: 600))
        switch format {
        case .mp4, .mov:
            let preset = format == .mov ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
            guard let session = AVAssetExportSession(asset: doc.asset, presetName: preset) else {
                throw RecordingError.writerFailed
            }
            session.videoComposition = doc.composer.videoComposition(trackID: doc.trackID, duration: doc.assetDuration,
                                                                     renderSize: doc.composer.sourceSize)
            session.timeRange = range
            let watcher = Task { @MainActor in
                for await state in session.states(updateInterval: 0.1) {
                    if case .exporting(let p) = state { progress(p.fractionCompleted) }
                }
            }
            defer { watcher.cancel() }
            try await session.export(to: url, as: format == .mov ? .mov : .mp4)
        case .gif:
            try await exportGIF(doc, range: range, to: url, progress: progress)
        }
        progress(1)
    }

    @MainActor
    private static func exportGIF(_ doc: VideoEditorDocument, range: CMTimeRange, to url: URL,
                                  progress: @escaping @MainActor (Double) -> Void) async throws {
        let source = doc.composer.sourceSize
        let fit = min(1, gifMaxWidth / source.width)
        let generator = AVAssetImageGenerator(asset: doc.asset)
        generator.videoComposition = doc.composer.videoComposition(
            trackID: doc.trackID, duration: doc.assetDuration,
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
