import AVFoundation
import AppKit
import ApplicationServices

enum OptionalPermission {
    case microphone
    case camera
    case inputMonitoring

    private static let askedInputMonitoringKey = "askedInputMonitoring"

    var isGranted: Bool {
        switch self {
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .camera: return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        case .inputMonitoring: return CGPreflightListenEventAccess()
        }
    }

    var isDenied: Bool {
        switch self {
        case .microphone, .camera:
            let status = AVCaptureDevice.authorizationStatus(for: self == .camera ? .video : .audio)
            return status == .denied || status == .restricted
        case .inputMonitoring:
            return UserDefaults.standard.bool(forKey: Self.askedInputMonitoringKey) && !isGranted
        }
    }

    func request() async -> Bool {
        switch self {
        case .microphone:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .camera:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .inputMonitoring:
            UserDefaults.standard.set(true, forKey: Self.askedInputMonitoringKey)
            return CGRequestListenEventAccess()
        }
    }

    @MainActor
    func openSettings() {
        switch self {
        case .microphone: Permissions.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .camera: Permissions.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        case .inputMonitoring: Permissions.open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
        }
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
        alert.messageText = String(localized: "Screen Recording Permission Required")
        alert.informativeText = String(localized: "TrimShot needs Screen Recording access to capture your screen. Enable TrimShot in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch the app.")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            openScreenRecordingSettings()
        }
    }

    static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
