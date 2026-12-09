import AppKit
import Carbon.HIToolbox

struct AreaSelection {
    let screen: NSScreen
    /// Selected rect in screen-local points, top-left origin.
    let rect: CGRect
    /// Frozen screenshot of the whole screen taken before the overlay appeared.
    let frozen: CGImage?
}

enum RecordingPick {
    case area(AreaSelection)
    case screen(NSScreen)
    case window
}

/// Shows a frozen copy of every screen and lets the user drag a rectangle.
@MainActor
final class AreaSelectionController {
    private var windows: [OverlayWindow] = []
    private var completion: ((RecordingPick?) -> Void)?
    private var keyMonitor: Any?
    private var escape: KeyGrab?
    private var space: KeyGrab?

    func begin(frozen: [CGDirectDisplayID: CGImage], hint: String, completion: @escaping (AreaSelection?) -> Void) {
        start(frozen: frozen, hint: hint, picksSources: false) { pick in
            if case .area(let selection) = pick { completion(selection) } else { completion(nil) }
        }
    }

    func beginRecordingPick(hint: String, completion: @escaping (RecordingPick?) -> Void) {
        start(frozen: [:], hint: hint, picksSources: true, completion: completion)
    }

    private func start(frozen: [CGDirectDisplayID: CGImage], hint: String, picksSources: Bool,
                       completion: @escaping (RecordingPick?) -> Void) {
        self.completion = completion
        let mouseScreen = NSScreen.underMouse

        for screen in NSScreen.screens {
            let window = OverlayWindow(screen: screen)
            let view = AreaSelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.frozenImage = frozen[screen.displayID]
            view.hint = hint
            view.onSelect = { [weak self] rect in
                self?.finish(.area(AreaSelection(screen: screen, rect: rect, frozen: frozen[screen.displayID])))
            }
            if picksSources {
                view.onClick = { [weak self] in self?.finish(.screen(screen)) }
            }
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
            if screen == mouseScreen {
                window.makeKey()
                window.makeFirstResponder(view)
            }
        }
        NSApp.activate()
        Announcer.announce(hint)
        escape = KeyGrab.escape { [weak self] in self?.finish(nil) }
        if picksSources {
            space = KeyGrab(kVK_Space) { [weak self] in self?.finish(.window) }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                self?.finish(nil)
                return nil
            }
            return event
        }
    }

    private func finish(_ selection: RecordingPick?) {
        guard let completion else { return }
        self.completion = nil
        escape?.release()
        escape = nil
        space?.release()
        space = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        completion(selection)
    }
}

final class AreaSelectionView: NSView {
    var frozenImage: CGImage?
    var hint: String = ""
    var onSelect: ((CGRect) -> Void)?
    var onClick: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var mousePoint: CGPoint?
    private var trackingArea: NSTrackingArea?
    /// Selection made with the arrow keys (no mouse needed).
    private var keyboardRect: CGRect?

    private static let keyboardHint = String(localized: "Arrows move · ⌥ Arrows resize · ⇧ ×10 · Return to capture · Esc to cancel")

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
                                  owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseEntered(with event: NSEvent) {
        mousePoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        mousePoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        mousePoint = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        keyboardRect = nil
        startPoint = p
        currentPoint = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        currentPoint = p
        mousePoint = p
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            startPoint = nil
            currentPoint = nil
            needsDisplay = true
        }
        guard let rect = selectionRect, rect.width >= 4, rect.height >= 4 else {
            onClick?()
            return
        }
        onSelect?(rect)
    }

    private var selectionRect: CGRect? {
        if let s = startPoint, let c = currentPoint { return CGRect(corner: s, c).intersection(bounds).integral }
        return keyboardRect
    }

    // MARK: - Keyboard selection

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 123, 124, 125, 126: // ← → ↓ ↑
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            var dx: CGFloat = 0, dy: CGFloat = 0
            switch event.keyCode {
            case 123: dx = -step
            case 124: dx = step
            case 125: dy = step
            default: dy = -step
            }
            if var rect = keyboardRect {
                if flags.contains(.option) {
                    rect.size.width = max(4, rect.width + dx)
                    rect.size.height = max(4, rect.height + dy)
                } else {
                    rect = rect.offsetBy(dx: dx, dy: dy)
                }
                keyboardRect = clamped(rect)
            } else {
                // First arrow press: start with a default selection around the pointer.
                let center = mousePoint ?? CGPoint(x: bounds.midX, y: bounds.midY)
                keyboardRect = clamped(CGRect(x: center.x - 200, y: center.y - 150, width: 400, height: 300))
                Announcer.announce(Self.keyboardHint)
            }
            needsDisplay = true
            NSAccessibility.post(element: self, notification: .valueChanged)
        case 36, 76: // Return / Enter
            if let rect = keyboardRect?.integral, rect.width >= 4, rect.height >= 4 { onSelect?(rect) }
        default:
            super.keyDown(with: event)
        }
    }

    private func clamped(_ rect: CGRect) -> CGRect {
        var r = rect
        r.size.width = min(r.width, bounds.width)
        r.size.height = min(r.height, bounds.height)
        r.origin.x = min(max(bounds.minX, r.minX), bounds.maxX - r.width)
        r.origin.y = min(max(bounds.minY, r.minY), bounds.maxY - r.height)
        return r
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { hint }
    override func accessibilityValue() -> Any? {
        selectionRect.map { "\(Int($0.width)) by \(Int($0.height)) points" }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        if let frozenImage {
            ctx.interpolationQuality = .high
            ctx.drawFlipped(frozenImage, in: bounds)
        }

        let dim = NSColor.black.withAlphaComponent(0.35).cgColor
        ctx.setFillColor(dim)

        if let rect = selectionRect, rect.width > 0, rect.height > 0 {
            let path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(rect)
            ctx.addPath(path)
            ctx.fillPath(using: .evenOdd)

            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(1)
            ctx.stroke(rect.insetBy(dx: -0.5, dy: -0.5))

            let label = "\(Int(rect.width)) × \(Int(rect.height))"
            OverlayLabel.draw(label, at: CGPoint(x: rect.maxX - 4, y: rect.maxY + 6), in: bounds)
        } else {
            ctx.fill(bounds)
            if let p = mousePoint { drawCrosshair(at: p, in: ctx) }
        }

        let shownHint = keyboardRect != nil ? Self.keyboardHint : hint
        if !shownHint.isEmpty {
            OverlayLabel.draw(shownHint, at: CGPoint(x: bounds.midX, y: 40), centered: true, in: bounds, fontSize: 13)
        }
    }

    private func drawCrosshair(at p: CGPoint, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setLineWidth(1)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.5).cgColor)
        ctx.strokeLineSegments(between: [CGPoint(x: 0, y: p.y + 1), CGPoint(x: bounds.maxX, y: p.y + 1),
                                         CGPoint(x: p.x + 1, y: 0), CGPoint(x: p.x + 1, y: bounds.maxY)])
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        ctx.strokeLineSegments(between: [CGPoint(x: 0, y: p.y + 0.5), CGPoint(x: bounds.maxX, y: p.y + 0.5),
                                         CGPoint(x: p.x + 0.5, y: 0), CGPoint(x: p.x + 0.5, y: bounds.maxY)])
        ctx.restoreGState()
        OverlayLabel.draw("\(Int(p.x)), \(Int(p.y))", at: CGPoint(x: p.x + 12, y: p.y + 12), in: bounds, fontSize: 11)
    }
}
