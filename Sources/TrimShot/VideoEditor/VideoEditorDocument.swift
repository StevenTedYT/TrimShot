import AVFoundation
import AppKit
import SwiftUI
import Combine
import Foundation

@MainActor
final class VideoEditorDocument: ObservableObject {
    /// The `.trimshot` package edits are saved into: a working copy until people save the project.
    @Published private(set) var folder: URL
    /// The unsaved copy made by Record Screen, deleted when the editor closes.
    private let workingCopy: URL?
    /// Whether the current edits reached a video file or the clipboard, so closing without saving loses nothing asked for.
    @Published private(set) var exportedCurrentEdits = false
    let player = AVPlayer()
    let asset: AVAsset
    let duration: Double
    let composer: FrameComposer
    let events: RecordingEvents
    let trackID: CMPersistentTrackID
    let webcamTrackID: CMPersistentTrackID?
    let assetDuration: CMTime
    private let previewSize: CGSize

    @Published var edits: RecordingEdits {
        didSet {
            guard edits != oldValue else { return }
            composer.update(edits)
            if !isPlaying { refreshPreview() }
            exportedCurrentEdits = false
            scheduleSave()
        }
    }
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published var selectedZoom: ZoomSegment.ID? {
        didSet { if selectedZoom != nil { selectedBlur = nil } }
    }
    @Published var selectedBlur: BlurRegion.ID? {
        didSet { if selectedBlur != nil { selectedZoom = nil } }
    }
    @Published var editingBlurArea = false
    @Published var editingZoomCenter = false
    @Published private(set) var trackingProgress: Double?
    private var trackingTask: Task<Void, Never>?
    @Published private(set) var exportProgress: Double?
    private var exportTask: Task<Void, Never>?

    enum ExportDestination {
        case folder
        case clipboard
        case file(URL)
    }

    private var timeObserver: Any?
    private var saveWork: DispatchWorkItem?

    var projectName: String { RecordingProject.name(of: folder) }
    var isSavedProject: Bool { workingCopy == nil || folder != workingCopy }
    /// Closing now would delete a recording people neither saved nor exported.
    var needsSaveDecision: Bool { !isSavedProject && !exportedCurrentEdits }

    var trimEnd: Double { edits.end(duration: duration) }
    var hasWebcam: Bool { webcamTrackID != nil }
    var hasKeystrokes: Bool { events.events.contains { $0.kind == .key } }

    static func load(folder: URL) async throws -> VideoEditorDocument {
        let raw = AVURLAsset(url: folder.appendingPathComponent("raw.mov"))
        guard let track = try await raw.loadTracks(withMediaType: .video).first else { throw RecordingError.noFrames }
        let size = try await track.load(.naturalSize)
        let duration = try await raw.load(.duration)
        let events = (try? RecordingEvents.load(from: folder))
            ?? RecordingEvents(captureRect: CGRect(x: 0, y: 0, width: size.width / 2, height: size.height / 2))

        let composition = AVMutableComposition()
        let whole = CMTimeRange(start: .zero, duration: duration)
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw RecordingError.noFrames }
        try video.insertTimeRange(whole, of: track, at: .zero)
        for audio in try await raw.loadTracks(withMediaType: .audio) {
            let range = try await audio.load(.timeRange)
            try composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)?
                .insertTimeRange(range, of: audio, at: range.start)
        }
        var webcamTrackID: CMPersistentTrackID?
        let webcamURL = folder.appendingPathComponent(WebcamRecorder.fileName)
        if let start = events.webcamStart, FileManager.default.fileExists(atPath: webcamURL.path) {
            let webcam = AVURLAsset(url: webcamURL)
            if let webcamTrack = try? await webcam.loadTracks(withMediaType: .video).first,
               let webcamDuration = try? await webcam.load(.duration) {
                let at = CMTime(seconds: start, preferredTimescale: 600)
                let length = CMTimeMinimum(webcamDuration, CMTimeSubtract(duration, at))
                if length > .zero, let target = composition.addMutableTrack(withMediaType: .video,
                                                                          preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try? target.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: webcamTrack, at: at)
                    webcamTrackID = target.trackID
                }
            }
        }
        return VideoEditorDocument(folder: folder, asset: composition, trackID: video.trackID, webcamTrackID: webcamTrackID,
                                   sourceSize: size, duration: duration, events: events)
    }

    func videoComposition(renderSize: CGSize, frameRate: Int32 = 60) -> AVVideoComposition {
        composer.videoComposition(trackID: trackID, webcamTrackID: webcamTrackID, duration: assetDuration,
                                  renderSize: renderSize, frameRate: frameRate)
    }

    private init(folder: URL, asset: AVAsset, trackID: CMPersistentTrackID, webcamTrackID: CMPersistentTrackID?,
                 sourceSize: CGSize, duration: CMTime, events: RecordingEvents) {
        self.folder = folder
        workingCopy = RecordingProject.isWorkingCopy(folder) ? folder : nil
        self.asset = asset
        self.trackID = trackID
        self.webcamTrackID = webcamTrackID
        self.events = events
        assetDuration = duration
        self.duration = duration.seconds
        var edits = RecordingEdits.load(from: folder)
        let needsAutoZoom = !edits.autoZoomApplied
        if needsAutoZoom {
            edits.keystrokeMode = AppSettings.shared.keystrokeMode
            edits.webcamShape = AppSettings.shared.webcamShape
            edits.zooms = SmartZoom.segments(from: events.events, duration: duration.seconds)
            edits.autoZoomApplied = true
        }
        self.edits = edits
        composer = FrameComposer(sourceSize: sourceSize, captureRect: events.captureRect, events: events.events,
                                 duration: duration.seconds, edits: edits)
        let fit = min(1, 1600 / sourceSize.width, 1000 / sourceSize.height)
        previewSize = CGSize(width: sourceSize.width * fit, height: sourceSize.height * fit)

        let item = AVPlayerItem(asset: asset)
        item.videoComposition = composer.videoComposition(trackID: trackID, webcamTrackID: webcamTrackID,
                                                          duration: duration, renderSize: previewSize)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        seek(to: edits.trimStart)
        if needsAutoZoom { scheduleSave() }
    }

    func close() {
        exportTask?.cancel()
        trackingTask?.cancel()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        saveNow()
        if let workingCopy {
            player.replaceCurrentItem(with: nil)
            try? FileManager.default.removeItem(at: workingCopy)
        }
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

    func export(to destination: ExportDestination) {
        guard exportTask == nil else { return }
        if isPlaying { togglePlay() }
        let format = AppSettings.shared.videoFormat, compression = AppSettings.shared.videoCompression
        let url: URL
        switch destination {
        case .folder:
            url = VideoExporter.uniqueURL(named: projectName, format: format,
                                          in: AppSettings.shared.recordingDirectory)
        case .clipboard:
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("TrimShot", isDirectory: true)
            try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            url = temp.appendingPathComponent("\(projectName).\(format.fileExtension)")
        case .file(let chosen):
            url = chosen
        }
        exportProgress = 0
        exportTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                exportProgress = nil
                exportTask = nil
            }
            do {
                try await VideoExporter.export(self, as: format, compression: compression, to: url) { [weak self] in self?.exportProgress = $0 }
                finishExport(url, destination: destination)
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: url)
            } catch {
                try? FileManager.default.removeItem(at: url)
                ErrorAlert.show(String(localized: "The video couldn’t be exported."), detail: error.localizedDescription)
            }
        }
    }

    func exportWithPanel() {
        let panel = NSSavePanel()
        let format = AppSettings.shared.videoFormat
        panel.allowedContentTypes = [format.utType]
        panel.nameFieldStringValue = "\(projectName).\(format.fileExtension)"
        panel.directoryURL = AppSettings.shared.recordingDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        export(to: .file(url))
    }

    /// ⌘S and the Save Project button. A saved project already keeps every edit, so this only confirms it.
    @discardableResult
    func saveProject() -> Bool {
        if isPlaying { togglePlay() }
        guard !isSavedProject else {
            saveNow()
            HUD.show(String(localized: "Project Saved"), detail: folder.lastPathComponent, symbol: "checkmark.circle.fill")
            return true
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [RecordingProject.utType]
        panel.nameFieldStringValue = projectName
        panel.directoryURL = AppSettings.shared.recordingDirectory
        panel.title = String(localized: "Save Project")
        panel.message = String(localized: "Open the project later in TrimShot to change your edits.")
        panel.prompt = String(localized: "Save")
        let alsoExport = NSButton(checkboxWithTitle: String(localized: "Also export the video"), target: nil, action: nil)
        alsoExport.state = RecordingProject.exportsWithSave ? .on : .off
        let accessory = NSView(frame: CGRect(x: 0, y: 0, width: alsoExport.fittingSize.width + 40, height: 36))
        alsoExport.frame.origin = CGPoint(x: 20, y: (36 - alsoExport.fittingSize.height) / 2)
        alsoExport.frame.size = alsoExport.fittingSize
        accessory.addSubview(alsoExport)
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        let exportToo = alsoExport.state == .on
        RecordingProject.exportsWithSave = exportToo

        saveNow()
        do {
            try RecordingProject.copy(folder, to: url)
        } catch {
            ErrorAlert.show(String(localized: "The project couldn’t be saved."), detail: error.localizedDescription)
            return false
        }
        folder = url
        if exportToo {
            export(to: .file(VideoExporter.uniqueURL(named: projectName, format: AppSettings.shared.videoFormat,
                                                     in: url.deletingLastPathComponent())))
        } else {
            HUD.show(String(localized: "Project Saved"), detail: url.lastPathComponent, symbol: "checkmark.circle.fill")
        }
        return true
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    private func finishExport(_ url: URL, destination: ExportDestination) {
        exportedCurrentEdits = true
        switch destination {
        case .clipboard:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
            HUD.show(String(localized: "Copied"), detail: url.lastPathComponent, symbol: "doc.on.doc.fill")
        case .folder, .file:
            HUD.show(String(localized: "Saved to \(url.deletingLastPathComponent().lastPathComponent)"),
                     detail: url.lastPathComponent, symbol: "square.and.arrow.down.fill")
            if AppSettings.shared.showRecordingsInFinder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }

    func zoomBinding<Value>(_ id: UUID, _ keyPath: WritableKeyPath<ZoomSegment, Value>, fallback: Value) -> Binding<Value> {
        Binding {
            self.edits.zooms.first { $0.id == id }?[keyPath: keyPath] ?? fallback
        } set: { value in
            guard let i = self.edits.zooms.firstIndex(where: { $0.id == id }) else { return }
            self.edits.zooms[i][keyPath: keyPath] = value
        }
    }

    func blurBinding<Value>(_ id: UUID, _ keyPath: WritableKeyPath<BlurRegion, Value>, fallback: Value) -> Binding<Value> {
        Binding {
            self.edits.blurs.first { $0.id == id }?[keyPath: keyPath] ?? fallback
        } set: { value in
            guard let i = self.edits.blurs.firstIndex(where: { $0.id == id }) else { return }
            self.edits.blurs[i][keyPath: keyPath] = value
        }
    }

    @discardableResult
    func deleteSelection() -> Bool {
        if selectedZoom != nil {
            deleteSelectedZoom()
        } else if selectedBlur != nil {
            deleteSelectedBlur()
        } else {
            return false
        }
        return true
    }

    func setSelectedZoomCenter(_ center: CGPoint?) {
        guard let i = selectedZoomIndex else { return }
        edits.zooms[i].center = center
    }

    var selectedBlurIndex: Int? {
        selectedBlur.flatMap { id in edits.blurs.firstIndex { $0.id == id } }
    }

    func addBlur() {
        let id = edits.blurs.insertSegment(at: currentTime, duration: duration, length: 3) { BlurRegion(start: $0, end: $1) }
        guard let id else { return }
        selectedBlur = id
        editingBlurArea = true
    }

    func deleteSelectedBlur() {
        guard let selectedBlur else { return }
        trackingTask?.cancel()
        edits.blurs.removeAll { $0.id == selectedBlur }
        self.selectedBlur = nil
    }

    func setSelectedBlurRect(_ rect: CGRect) {
        guard let index = selectedBlurIndex else { return }
        edits.blurs[index].rect = rect
        let wasTracked = edits.blurs[index].isTracked
        edits.blurs[index].track = []
        if wasTracked { setTracking(true) }
    }

    func setTracking(_ on: Bool) {
        guard let index = selectedBlurIndex else { return }
        trackingTask?.cancel()
        guard on else {
            edits.blurs[index].track = []
            trackingProgress = nil
            return
        }
        let region = edits.blurs[index]
        let url = folder.appendingPathComponent("raw.mov")
        trackingProgress = 0
        trackingTask = Task { @MainActor [weak self] in
            do {
                let keys = try await Task.detached {
                    try await ContentTracker.track(region.rect, in: url, from: region.start, to: region.end) { value in
                        Task { @MainActor in self?.trackingProgress = value }
                    }
                }.value
                if let self, let i = edits.blurs.firstIndex(where: { $0.id == region.id }) {
                    edits.blurs[i].track = keys
                }
            } catch is CancellationError {
            } catch {
                ErrorAlert.show(String(localized: "The area couldn’t be tracked."), detail: error.localizedDescription)
            }
            self?.trackingProgress = nil
        }
    }

    func rawFrame(at time: Double) async -> CGImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: folder.appendingPathComponent("raw.mov")))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }

    func addZoom() {
        selectedZoom = edits.zooms.insertZoom(at: currentTime, duration: duration)
    }

    func applySmartZooms() {
        edits.zooms = SmartZoom.segments(from: events.events, duration: duration)
        selectedZoom = nil
    }

    func deleteSelectedZoom() {
        guard let selectedZoom else { return }
        edits.zooms.removeAll { $0.id == selectedZoom }
        self.selectedZoom = nil
    }

    var selectedZoomIndex: Int? {
        selectedZoom.flatMap { id in edits.zooms.firstIndex { $0.id == id } }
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
        player.currentItem?.videoComposition = videoComposition(renderSize: previewSize)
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
