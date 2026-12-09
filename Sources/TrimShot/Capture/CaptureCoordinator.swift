import AppKit
import ScreenCaptureKit

/// Runs each capture flow from start to finish and hands the result to the Quick Access overlay.
@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()

    private var isBusy = false
    private var previousApp: NSRunningApplication?

    // Controllers are retained here while their overlay is on screen.
    private var areaController: AreaSelectionController?
    private var windowPicker: WindowPickerController?
    private var scrollController: ScrollCaptureController?

    func perform(_ action: CaptureAction) {
        if action == .recordScreen && RecordingController.shared.isActive {
            RecordingController.shared.stop()
            return
        }
        guard !isBusy else { return }
        guard Permissions.hasScreenRecording else {
            Permissions.requestScreenRecordingIfNeeded()
            Permissions.showScreenRecordingAlert()
            return
        }
        isBusy = true
        Task { @MainActor in
            defer { isBusy = false }
            do {
                switch action {
                case .area: try await captureArea()
                case .window: try await captureWindow()
                case .fullscreen: try await captureFullscreen()
                case .scrolling: try await captureScrolling()
                case .captureText: try await captureText()
                case .recordScreen: try await recordScreen()
                }
            } catch {
                handle(error)
            }
        }
    }

    // MARK: - Flows

    private func captureArea() async throws {
        guard let selection = try await selectArea(hint: String(localized: "Drag to capture an area · Arrow keys to use the keyboard · Esc to cancel")) else { return }
        deliver(try await image(for: selection))
    }

    private func captureText() async throws {
        guard let selection = try await selectArea(hint: String(localized: "Select text or a QR code to copy · Arrow keys to use the keyboard · Esc to cancel")) else { return }
        let capture = try await image(for: selection)
        await SmartCopy.perform(on: capture.cgImage)
    }

    private func captureFullscreen() async throws {
        let screen = NSScreen.underMouse
        let content = try await ScreenCapturer.content()
        guard let display = ScreenCapturer.display(for: screen, in: content) else { return }
        let image = try await ScreenCapturer.captureDisplay(display, content: content, scale: screen.backingScaleFactor)
        deliver(CapturedImage(cgImage: image, scale: screen.backingScaleFactor))
    }

    private func captureWindow() async throws {
        let content = try await ScreenCapturer.content()
        let picker = WindowPickerController(content: content)
        windowPicker = picker
        rememberFrontApp()
        let window: SCWindow? = await withCheckedContinuation { continuation in
            picker.begin { continuation.resume(returning: $0) }
        }
        windowPicker = nil
        restoreFrontApp()
        guard let window else { return }
        deliver(try await ScreenCapturer.captureWindow(window))
    }

    private func captureScrolling() async throws {
        guard let selection = try await selectArea(hint: String(localized: "Select the area to scroll-capture · Arrow keys to use the keyboard · Esc to cancel")) else { return }
        let controller = ScrollCaptureController(screen: selection.screen, rect: selection.rect)
        scrollController = controller
        let result: CapturedImage? = await withCheckedContinuation { continuation in
            controller.begin { continuation.resume(returning: $0) }
        }
        scrollController = nil
        if let result { deliver(result) }
    }

    private func recordScreen() async throws {
        let hint = String(localized: "Drag to record an area · Click to record the whole screen · Space to pick a window · Esc to cancel")
        let controller = AreaSelectionController()
        areaController = controller
        rememberFrontApp()
        let pick: RecordingPick? = await withCheckedContinuation { continuation in
            controller.beginRecordingPick(hint: hint) { continuation.resume(returning: $0) }
        }
        areaController = nil

        let source: RecordingSource?
        switch pick {
        case .area(let selection):
            source = .display(selection.screen, rect: selection.rect)
        case .screen(let screen):
            source = .display(screen, rect: nil)
        case .window:
            let content = try await ScreenCapturer.content()
            let picker = WindowPickerController(content: content, hint: String(localized: "Click a window to record · Tab to choose, Return to record · Esc to cancel"))
            windowPicker = picker
            let window: SCWindow? = await withCheckedContinuation { continuation in
                picker.begin { continuation.resume(returning: $0) }
            }
            windowPicker = nil
            source = window.map { .window($0) }
        case nil:
            source = nil
        }
        restoreFrontApp()
        guard let source else { return }
        let countdown = AppSettings.shared.countdownSeconds
        if countdown > 0 {
            guard await Countdown.run(on: source.screen, seconds: countdown) else { return }
        }
        try await RecordingController.shared.start(source)
    }

    // MARK: - Helpers

    private func selectArea(hint: String) async throws -> AreaSelection? {
        let content = try await ScreenCapturer.content()
        var frozen: [CGDirectDisplayID: CGImage] = [:]
        for screen in NSScreen.screens {
            guard let display = ScreenCapturer.display(for: screen, in: content) else { continue }
            frozen[screen.displayID] = try? await ScreenCapturer.captureDisplay(
                display, content: content, scale: screen.backingScaleFactor)
        }

        let controller = AreaSelectionController()
        areaController = controller
        rememberFrontApp()
        let selection: AreaSelection? = await withCheckedContinuation { continuation in
            controller.begin(frozen: frozen, hint: hint) { continuation.resume(returning: $0) }
        }
        areaController = nil
        restoreFrontApp()
        return selection
    }

    /// Crops the frozen screenshot, or captures the region live if freezing failed.
    private func image(for selection: AreaSelection) async throws -> CapturedImage {
        let screen = selection.screen
        if let frozen = selection.frozen {
            let scale = CGFloat(frozen.width) / screen.frame.width
            let pixelRect = CGRect(x: selection.rect.minX * scale, y: selection.rect.minY * scale,
                                   width: selection.rect.width * scale, height: selection.rect.height * scale).integral
            if let cropped = frozen.cropping(to: pixelRect) {
                return CapturedImage(cgImage: cropped, scale: scale)
            }
        }
        let content = try await ScreenCapturer.content()
        guard let display = ScreenCapturer.display(for: screen, in: content) else {
            throw NSError(domain: "TrimShot", code: 2, userInfo: [NSLocalizedDescriptionKey: "Display not found"])
        }
        let image = try await ScreenCapturer.captureDisplay(display, content: content, sourceRect: selection.rect,
                                                            scale: screen.backingScaleFactor)
        return CapturedImage(cgImage: image, scale: screen.backingScaleFactor)
    }

    private func deliver(_ capture: CapturedImage) {
        if AppSettings.shared.playSound { SoundPlayer.playCapture() }
        QuickAccessManager.shared.present(capture)
    }

    private func rememberFrontApp() {
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == getpid() ? nil : front
    }

    private func restoreFrontApp() {
        // Give focus back to the app the user was in, unless one of our windows needs it.
        if EditorWindowController.hasOpenEditors || VideoEditorWindowController.hasOpenEditors
            || SettingsWindowController.shared.isVisible { return }
        previousApp?.activate()
        previousApp = nil
    }

    private func handle(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain && nsError.code == SCStreamError.userDeclined.rawValue {
            Permissions.showScreenRecordingAlert()
        } else {
            ErrorAlert.show(String(localized: "The capture couldn’t be completed."), detail: error.localizedDescription)
        }
    }
}

enum SoundPlayer {
    private static let captureSound: NSSound? = {
        let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
        return NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: "Pop")
    }()

    static func playCapture() {
        captureSound?.stop()
        captureSound?.play()
    }
}
