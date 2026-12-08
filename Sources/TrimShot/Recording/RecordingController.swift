import AVFoundation
import AppKit
import ScreenCaptureKit

@MainActor
final class RecordingController: ObservableObject {
    static let shared = RecordingController()

    enum State: Equatable {
        case idle
        case recording
        case paused
    }

    @Published private(set) var state: State = .idle

    private var session: RecordingSession?
    private var inputRecorder: InputEventRecorder?
    private var webcam: WebcamRecorder?
    private let bubble = WebcamBubble()
    private var webcamStart: Double?
    private var accumulated: TimeInterval = 0
    private var segmentStart: Date?

    var isActive: Bool { state != .idle }

    var elapsed: TimeInterval {
        accumulated + (segmentStart.map { Date().timeIntervalSince($0) } ?? 0)
    }

    func start(_ source: RecordingSource) async throws {
        guard state == .idle else { return }
        RecordingControlBar.shared.show(on: source.screen)
        webcamStart = nil
        if AppSettings.shared.recordCamera && OptionalPermission.camera.isGranted {
            webcam = WebcamRecorder { [weak self] in
                let time = self?.session?.mediaTime(atHostTime: RecordingSession.now)?.seconds
                Task { @MainActor in self?.webcamStart = time ?? 0 }
            }
            if let webcam {
                await Task.detached { webcam.session.startRunning() }.value
                bubble.show(session: webcam.session, on: source.screen)
            }
        }
        do {
            try await begin(try await source.target(), captureRect: source.captureRect)
        } catch {
            RecordingControlBar.shared.hide()
            bubble.hide()
            webcam?.session.stopRunning()
            webcam = nil
            throw error
        }
    }

    private func begin(_ target: RecordingTarget, captureRect: CGRect) async throws {
        let settings = AppSettings.shared
        let folder = try Self.makeProjectFolder(in: settings.recordingDirectory)
        let microphone = settings.recordMicrophone && OptionalPermission.microphone.isGranted
        let session = try RecordingSession(target: target, systemAudio: settings.recordSystemAudio,
                                           microphone: microphone, url: folder.appendingPathComponent("raw.mov"))
        session.onStreamStopped = { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        try await session.start()
        self.session = session
        let recorder = InputEventRecorder(captureRect: captureRect) { [weak session] in
            session?.mediaTime(atHostTime: RecordingSession.now)?.seconds
        }
        recorder.start(recordKeys: settings.recordKeystrokes && OptionalPermission.inputMonitoring.isGranted,
                       keystrokeMode: settings.keystrokeMode)
        inputRecorder = recorder
        webcam?.start(to: folder.appendingPathComponent(WebcamRecorder.fileName))
        accumulated = 0
        segmentStart = Date()
        state = .recording
    }

    func togglePause() {
        guard let session else { return }
        switch state {
        case .recording:
            session.pause()
            webcam?.pause()
            accumulated = elapsed
            segmentStart = nil
            state = .paused
        case .paused:
            session.resume()
            webcam?.resume()
            segmentStart = Date()
            state = .recording
        case .idle:
            break
        }
    }

    func stop() {
        guard let session else { return }
        self.session = nil
        let recorder = inputRecorder
        inputRecorder = nil
        recorder?.stop()
        let webcam = webcam
        self.webcam = nil
        segmentStart = nil
        state = .idle
        RecordingControlBar.shared.hide()
        bubble.hide()
        Task {
            do {
                let url = try await session.stop()
                await webcam?.stop()
                if let recorder {
                    try RecordingEvents(captureRect: recorder.captureRect, events: recorder.events,
                                        webcamStart: webcam == nil ? nil : webcamStart ?? 0)
                        .save(in: url.deletingLastPathComponent())
                }
                if AppSettings.shared.showRecordingsInFinder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                await VideoEditorWindowController.open(folder: url.deletingLastPathComponent())
            } catch {
                ErrorAlert.show(String(localized: "The recording couldn’t be saved."), detail: error.localizedDescription)
            }
        }
    }

    private static func makeProjectFolder(in directory: URL) throws -> URL {
        let name = FileNameTemplate.render(AppSettings.shared.recordingNameFormat, date: Date(),
                                           fallback: FileNameTemplate.recordingDefault)
        var folder = directory.appendingPathComponent(name, isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = directory.appendingPathComponent("\(name) (\(counter))", isDirectory: true)
            counter += 1
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

enum RecordingSource {
    case display(NSScreen, rect: CGRect?)
    case window(SCWindow)

    var captureRect: CGRect {
        switch self {
        case .display(let screen, let rect):
            let full = CGRect(origin: screen.cgOrigin, size: screen.frame.size)
            return rect.map { $0.offsetBy(dx: full.minX, dy: full.minY) } ?? full
        case .window(let window):
            return window.frame
        }
    }

    var screen: NSScreen {
        switch self {
        case .display(let screen, _): return screen
        case .window(let window):
            let frame = ScreenGeometry.flip(window.frame)
            return NSScreen.screens.first { $0.frame.intersects(frame) } ?? .underMouse
        }
    }

    func target() async throws -> RecordingTarget {
        switch self {
        case .window(let window):
            return .window(window)
        case .display(let screen, let rect):
            let content = try await ScreenCapturer.content()
            guard let display = ScreenCapturer.display(for: screen, in: content) else { throw RecordingError.noDisplay }
            let ownApps = content.applications.filter { $0.processID == getpid() }
            return .display(display, screen: screen, excluding: ownApps, rect: rect)
        }
    }
}

extension RecordingTarget {
    static func display(_ display: SCDisplay, screen: NSScreen, excluding apps: [SCRunningApplication],
                        rect: CGRect? = nil) -> RecordingTarget {
        let filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        let size = (rect ?? CGRect(origin: .zero, size: display.frame.size)).size
        let scale = screen.backingScaleFactor
        return RecordingTarget(filter: filter, sourceRect: rect,
                               pixelSize: CGSize(width: size.width * scale, height: size.height * scale))
    }

    static func window(_ window: SCWindow) -> RecordingTarget {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        return RecordingTarget(filter: filter, sourceRect: nil,
                               pixelSize: CGSize(width: filter.contentRect.width * scale,
                                                 height: filter.contentRect.height * scale))
    }
}
