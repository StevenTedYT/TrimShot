import AVFoundation
import AppKit
import ApplicationServices

enum OptionalPermission {
    case microphone

    var isGranted: Bool { AVCaptureDevice.authorizationStatus(for: mediaType) == .authorized }
    var isDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: mediaType)
        return status == .denied || status == .restricted
    }

    private var mediaType: AVMediaType { .audio }

    func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: mediaType)
    }

    @MainActor
    func openSettings() {
        Permissions.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }
}

@MainActor
enum Permissions {
    static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestScreenRecordingIfNeeded() {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
    }

    /// Accessibility is only needed for auto-scroll (posting scroll events).
    @discardableResult
    static func requestAccessibility() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func showScreenRecordingAlert() {
        let alert = NSAlert()
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = """
        TrimShot needs Screen Recording access to capture your screen.
        Enable TrimShot in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch the app.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            openScreenRecordingSettings()
        }
    }

    static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
