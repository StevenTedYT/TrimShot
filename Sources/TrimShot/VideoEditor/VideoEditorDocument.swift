import AVFoundation
import Combine
import Foundation

@MainActor
final class VideoEditorDocument: ObservableObject {
    let folder: URL
    let player = AVPlayer()
    let asset: AVURLAsset
    let duration: Double
    let composer: FrameComposer
    let events: RecordingEvents
    let trackID: CMPersistentTrackID
    let assetDuration: CMTime
    private let previewSize: CGSize

    @Published var edits: RecordingEdits {
        didSet {
            guard edits != oldValue else { return }
            composer.update(edits)
            if !isPlaying { refreshPreview() }
            scheduleSave()
        }
    }
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false

    private var timeObserver: Any?
    private var saveWork: DispatchWorkItem?

    var trimEnd: Double { edits.end(duration: duration) }
    var videoURL: URL { asset.url }

    static func load(folder: URL) async throws -> VideoEditorDocument {
        let asset = AVURLAsset(url: folder.appendingPathComponent("raw.mov"))
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.noFrames }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration)
        let events = (try? RecordingEvents.load(from: folder))
            ?? RecordingEvents(captureRect: CGRect(x: 0, y: 0, width: size.width / 2, height: size.height / 2))
        return VideoEditorDocument(folder: folder, asset: asset, trackID: track.trackID, sourceSize: size,
                                   duration: duration, events: events)
    }

    private init(folder: URL, asset: AVURLAsset, trackID: CMPersistentTrackID, sourceSize: CGSize,
                 duration: CMTime, events: RecordingEvents) {
        self.folder = folder
        self.asset = asset
        self.trackID = trackID
        self.events = events
        assetDuration = duration
        self.duration = duration.seconds
        let edits = RecordingEdits.load(from: folder)
        self.edits = edits
        composer = FrameComposer(sourceSize: sourceSize, captureRect: events.captureRect, events: events.events,
                                 duration: duration.seconds, edits: edits)
        let fit = min(1, 1600 / sourceSize.width, 1000 / sourceSize.height)
        previewSize = CGSize(width: sourceSize.width * fit, height: sourceSize.height * fit)

        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composer.videoComposition(trackID: trackID, duration: duration, renderSize: previewSize)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        seek(to: edits.trimStart)
    }

    func close() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        saveNow()
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if currentTime >= trimEnd - 0.05 || currentTime < edits.trimStart { seek(to: edits.trimStart) }
            player.play()
            isPlaying = true
        }
    }

    func seek(to time: Double) {
        let clamped = min(max(0, time), duration)
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func step(by seconds: Double) {
        if isPlaying { togglePlay() }
        seek(to: currentTime + seconds)
    }

    func setTrimStart(_ time: Double) {
        edits.setTrimStart(time, duration: duration)
        seek(to: edits.trimStart)
    }

    func setTrimEnd(_ time: Double) {
        edits.setTrimEnd(time, duration: duration)
        seek(to: trimEnd)
    }

    private func tick(_ time: Double) {
        guard time.isFinite else { return }
        currentTime = time
        if isPlaying && (time >= trimEnd || player.rate == 0) {
            player.pause()
            isPlaying = false
            if time >= trimEnd { seek(to: trimEnd) }
        }
    }

    private func refreshPreview() {
        player.currentItem?.videoComposition = composer.videoComposition(trackID: trackID, duration: assetDuration,
                                                                         renderSize: previewSize)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do {
            try edits.save(in: folder)
        } catch {
            ErrorAlert.show(String(localized: "Your edits couldn’t be saved."), detail: error.localizedDescription)
        }
    }
}
