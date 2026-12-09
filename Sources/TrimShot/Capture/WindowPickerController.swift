import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit

/// Highlights the window under the mouse; a click captures it.
@MainActor
final class WindowPickerController {
    struct Candidate {
        let window: SCWindow
        /// Frame in CG global coordinates (top-left origin).
        let frame: CGRect
        let title: String
    }

    private var candidates: [Candidate] = []
    private var overlays: [(OverlayWindow, WindowPickerView)] = []
    private var completion: ((SCWindow?) -> Void)?
    private var keyMonitor: Any?
    private var escape: KeyGrab?
    private var keys: [KeyGrab] = []
    private(set) var hovered: Candidate?
    let hint: String

    init(content: SCShareableContent, hint: String = WindowPickerController.captureHint) {
        self.hint = hint
        let pid = getpid()
        let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
        // CGWindowList is ordered front to back, which SCShareableContent is not.
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        for dict in info {
            guard let number = dict[kCGWindowNumber as String] as? NSNumber,
                  (dict[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 else { continue }
            if (dict[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid { continue }
            if let alpha = (dict[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha < 0.05 { continue }
            guard let window = byID[CGWindowID(number.uint32Value)],
                  window.frame.width > 40, window.frame.height > 40 else { continue }
            let app = window.owningApplication?.applicationName ?? ""
            let title = [app, window.title ?? ""].filter { !$0.isEmpty }.joined(separator: " — ")
            candidates.append(Candidate(window: window, frame: window.frame, title: title))
        }
    }

    func begin(completion: @escaping (SCWindow?) -> Void) {
        self.completion = completion
        let mouseScreen = NSScreen.underMouse
        for screen in NSScreen.screens {
            let window = OverlayWindow(screen: screen)
            let view = WindowPickerView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.controller = self
            view.screen = screen
            window.contentView = view
            window.orderFrontRegardless()
            if screen == mouseScreen { window.makeKey() }
            overlays.append((window, view))
        }
        NSApp.activate()
        Announcer.announce(hint)
        escape = KeyGrab.escape { [weak self] in self?.finish(nil) }
        keys = [
            KeyGrab(kVK_Tab) { [weak self] in self?.cycle(backward: false) },
            KeyGrab(kVK_Tab, modifiers: UInt32(shiftKey)) { [weak self] in self?.cycle(backward: true) },
            KeyGrab(kVK_Return) { [weak self] in self?.finish(self?.hovered?.window) },
            KeyGrab(kVK_Space) { [weak self] in self?.finish(self?.hovered?.window) },
        ]
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 {
                self?.finish(nil)
                return nil
            }
            return event
        }
        updateHover(cgPoint: ScreenGeometry.flip(NSEvent.mouseLocation))
    }

    nonisolated static let captureHint = String(localized: "Click a window to capture · Tab to choose, Return to capture · Esc to cancel")

    private func cycle(backward: Bool) {
        guard !candidates.isEmpty else { return }
        let current = hovered.flatMap { h in candidates.firstIndex { $0.window.windowID == h.window.windowID } }
        let next: Int
        if let current {
            next = (current + (backward ? candidates.count - 1 : 1)) % candidates.count
        } else {
            next = backward ? candidates.count - 1 : 0
        }
        hovered = candidates[next]
        overlays.forEach { $0.1.needsDisplay = true }
        Announcer.announce(candidates[next].title)
    }

    func updateHover(cgPoint: CGPoint) {
        let newHover = candidates.first { $0.frame.contains(cgPoint) }
        guard newHover?.window.windowID != hovered?.window.windowID else { return }
        hovered = newHover
        overlays.forEach { $0.1.needsDisplay = true }
    }

    func click() {
        guard let hovered else { return }
        finish(hovered.window)
    }

    private func finish(_ window: SCWindow?) {
        guard let completion else { return }
        self.completion = nil
        escape?.release()
        escape = nil
        keys.forEach { $0.release() }
        keys.removeAll()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        overlays.forEach { $0.0.orderOut(nil) }
        overlays.removeAll()
        completion(window)
    }
}

final class WindowPickerView: NSView {
    weak var controller: WindowPickerController?
    var screen: NSScreen?
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.pointingHand.set()
        controller?.updateHover(cgPoint: ScreenGeometry.flip(NSEvent.mouseLocation))
    }

    override func mouseDown(with event: NSEvent) {
        controller?.updateHover(cgPoint: ScreenGeometry.flip(NSEvent.mouseLocation))
        controller?.click()
    }

    override func draw(_ dirtyRect: NSRect) {
        OverlayLabel.draw(controller?.hint ?? "",
                          at: CGPoint(x: bounds.midX, y: 40), centered: true, in: bounds, fontSize: 13)
        guard let screen, let candidate = controller?.hovered,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let origin = screen.cgOrigin
        let rect = candidate.frame.offsetBy(dx: -origin.x, dy: -origin.y)
        guard rect.intersects(bounds) else { return }

        ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.22).cgColor)
        ctx.fill(rect)
        ctx.setStrokeColor(NSColor.systemBlue.cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(rect.insetBy(dx: 1.5, dy: 1.5))

        let label = "\(candidate.title)  \(Int(candidate.frame.width)) × \(Int(candidate.frame.height))"
        OverlayLabel.draw(label, at: CGPoint(x: rect.midX, y: rect.midY - 12), centered: true, in: bounds)
    }
}
