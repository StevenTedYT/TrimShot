import AppKit

/// Borderless full-screen window used by the selection overlays.
final class OverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Draws a label in a dark rounded pill (used for hints and dimensions).
enum OverlayLabel {
    static func draw(_ text: String, at point: CGPoint, centered: Bool = false, in bounds: CGRect, fontSize: CGFloat = 12) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: text, attributes: attrs)
        let size = string.size()
        let padH: CGFloat = 8, padV: CGFloat = 4
        var rect = CGRect(x: point.x, y: point.y, width: size.width + padH * 2, height: size.height + padV * 2)
        if centered { rect.origin.x -= rect.width / 2 }
        rect.origin.x = min(max(bounds.minX + 4, rect.origin.x), bounds.maxX - rect.width - 4)
        rect.origin.y = min(max(bounds.minY + 4, rect.origin.y), bounds.maxY - rect.height - 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        string.draw(at: CGPoint(x: rect.minX + padH, y: rect.minY + padV))
    }
}
