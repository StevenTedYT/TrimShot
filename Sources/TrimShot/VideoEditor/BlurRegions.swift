import AVFoundation
import CoreGraphics
import Vision

struct TrackKey: Codable, Equatable {
    var time: Double
    var rect: CGRect
}

enum BlurStyle: String, Codable, CaseIterable, Identifiable {
    case blur
    case pixelate

    var id: String { rawValue }
}

struct BlurRegion: Codable, Equatable, TimelineSegment {
    static let allowsOverlap = true

    var id = UUID()
    var start: Double
    var end: Double
    var rect = CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
    var style = BlurStyle.blur
    var intensity = 0.6
    var track: [TrackKey] = []

    var isTracked: Bool { !track.isEmpty }

    func rect(at time: Double) -> CGRect {
        guard let first = track.first, let last = track.last else { return rect }
        if time <= first.time { return first.rect }
        if time >= last.time { return last.rect }
        let upper = track.firstIndex { $0.time >= time } ?? track.count - 1
        let a = track[upper - 1], b = track[upper]
        let f = CGFloat((time - a.time) / max(b.time - a.time, 1e-6))
        return CGRect(x: a.rect.minX + (b.rect.minX - a.rect.minX) * f,
                      y: a.rect.minY + (b.rect.minY - a.rect.minY) * f,
                      width: a.rect.width + (b.rect.width - a.rect.width) * f,
                      height: a.rect.height + (b.rect.height - a.rect.height) * f)
    }
}

enum ContentTracker {
    static let minimumConfidence: Float = 0.3

    static func track(_ rect: CGRect, in url: URL, from start: Double, to end: Double,
                      progress: @escaping @Sendable (Double) -> Void) async throws -> [TrackKey] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       end: CMTime(seconds: end, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? RecordingError.writerFailed }

        let handler = VNSequenceRequestHandler()
        var observation = VNDetectedObjectObservation(boundingBox: visionRect(rect))
        var keys = [TrackKey(time: start, rect: rect)]
        var frameIndex = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            frameIndex += 1
            guard frameIndex % 2 == 0, let pixels = sample.imageBuffer else { continue }
            let time = sample.presentationTimeStamp.seconds
            let request = VNTrackObjectRequest(detectedObjectObservation: observation)
            request.trackingLevel = .accurate
            try handler.perform([request], on: pixels)
            guard let result = request.results?.first as? VNDetectedObjectObservation,
                  result.confidence >= minimumConfidence else { continue }
            observation = result
            keys.append(TrackKey(time: time, rect: recentred(rect, on: normalizedRect(result.boundingBox))))
            progress(min(1, (time - start) / max(end - start, 0.001)))
        }
        reader.cancelReading()
        return keys
    }

    static func recentred(_ rect: CGRect, on box: CGRect) -> CGRect {
        CGRect(x: box.midX - rect.width / 2, y: box.midY - rect.height / 2, width: rect.width, height: rect.height)
    }

    static func visionRect(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
    }

    static func normalizedRect(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}
