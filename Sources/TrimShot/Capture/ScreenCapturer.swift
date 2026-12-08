import AppKit
import ScreenCaptureKit

/// Thin wrapper around ScreenCaptureKit's screenshot API (macOS 14+).
enum ScreenCapturer {
    static func content() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    static func display(for screen: NSScreen, in content: SCShareableContent) -> SCDisplay? {
        content.displays.first { $0.displayID == screen.displayID }
    }

    /// Captures a display (or a part of it), always hiding TrimShot's own windows.
    /// - Parameter sourceRect: display-local rect in points, top-left origin.
    static func captureDisplay(_ display: SCDisplay,
                               content: SCShareableContent,
                               sourceRect: CGRect? = nil,
                               scale: CGFloat) async throws -> CGImage {
        let ownApps = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let rect = sourceRect ?? CGRect(origin: .zero, size: display.frame.size)
        if let sourceRect { config.sourceRect = sourceRect }
        config.width = max(1, Int((rect.width * scale).rounded()))
        config.height = max(1, Int((rect.height * scale).rounded()))
        config.showsCursor = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Captures a single window (even if partially covered), with transparent rounded corners.
    static func captureWindow(_ window: SCWindow) async throws -> CapturedImage {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((filter.contentRect.width * scale).rounded()))
        config.height = max(1, Int((filter.contentRect.height * scale).rounded()))
        config.showsCursor = false
        config.captureResolution = .best
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        config.colorSpaceName = CGColorSpace.sRGB
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return CapturedImage(cgImage: image, scale: scale)
    }
}
