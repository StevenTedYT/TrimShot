import AVFoundation
import AppKit

final class WebcamRecorder: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    static let fileName = "webcam.mov"

    let session = AVCaptureSession()
    private let output = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "com.trimshot.webcam")
    private var onStart: (() -> Void)?
    private var finished: CheckedContinuation<Void, Never>?

    init?(onStart: @escaping () -> Void) {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        self.onStart = onStart
        super.init()
        session.beginConfiguration()
        session.sessionPreset = .high
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
    }

    func start(to url: URL) {
        queue.async {
            self.session.startRunning()
            self.output.startRecording(to: url, recordingDelegate: self)
        }
    }

    func pause() { queue.async { self.output.pauseRecording() } }
    func resume() { queue.async { self.output.resumeRecording() } }

    func stop() async {
        guard output.isRecording else {
            session.stopRunning()
            return
        }
        await withCheckedContinuation { continuation in
            queue.async {
                self.finished = continuation
                self.output.stopRecording()
            }
        }
        session.stopRunning()
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        onStart?()
        onStart = nil
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            self.finished?.resume()
            self.finished = nil
        }
    }
}

@MainActor
final class WebcamBubble {
    private var panel: NSPanel?

    func show(session: AVCaptureSession, on screen: NSScreen) {
        let height: CGFloat = 160
        let rectangle = AppSettings.shared.webcamShape == .rectangle
        let width = rectangle ? height * 16 / 9 : height
        let view = NSView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        view.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        preview.cornerRadius = rectangle ? 18 : height / 2
        preview.masksToBounds = true
        preview.borderWidth = 3
        preview.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        view.layer?.addSublayer(preview)
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel(String(localized: "Camera preview"))

        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
        let area = screen.visibleFrame
        panel.setFrameOrigin(CGPoint(x: area.maxX - width - 24, y: area.minY + 96))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}
