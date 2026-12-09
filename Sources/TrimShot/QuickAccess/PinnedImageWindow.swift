import AppKit
import SwiftUI

/// A screenshot pinned above all windows. Drag to move; hovering shows a Close button; double-click opens it
/// in the editor; ⌘C, ⌘S, ⌘W and Esc work while it's focused; right-click lists the same commands.
@MainActor
final class PinnedImageWindow: NSPanel {
    private static var openWindows: [PinnedImageWindow] = []
    private let capture: CapturedImage
    private var closeButton: NSView?

    static func show(_ capture: CapturedImage) {
        let window = PinnedImageWindow(capture: capture)
        openWindows.append(window)
        window.orderFrontRegardless()
        Announcer.announce(String(localized: "Screenshot pinned. Press Escape to close it."))
    }

    private init(capture: CapturedImage) {
        self.capture = capture
        let screen = NSScreen.underMouse
        let vf = screen.visibleFrame
        var size = capture.pointSize
        let ratio = min(1, vf.width * 0.6 / size.width, vf.height * 0.6 / size.height)
        size = CGSize(width: size.width * ratio, height: size.height * ratio)
        let frame = CGRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2, width: size.width, height: size.height)

        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        level = .floating
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentAspectRatio = size
        minSize = CGSize(width: 60, height: 60)
        backgroundColor = .clear
        isOpaque = false

        let imageView = PinnedImageView(frame: CGRect(origin: .zero, size: size))
        imageView.image = capture.nsImage
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.autoresizingMask = [.width, .height]
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 12
        imageView.layer?.cornerCurve = .continuous
        imageView.layer?.masksToBounds = true
        imageView.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        imageView.layer?.borderWidth = 0.5
        imageView.owner = self
        contentView = imageView

        // Close button in the top-left corner, shown on hover (like Quick Access).
        let button = FirstMouseHostingView(rootView: PinCloseButton { [weak self] in self?.closePin() })
        let side: CGFloat = 40
        button.frame = CGRect(x: 4, y: size.height - side - 4, width: side, height: side)
        button.autoresizingMask = [.maxXMargin, .minYMargin]
        button.alphaValue = 0
        imageView.addSubview(button)
        closeButton = button
    }

    override var canBecomeKey: Bool { true }

    func setControlsVisible(_ visible: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            closeButton?.animator().alphaValue = visible ? 1 : 0
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { closePin() } else { super.keyDown(with: event) }
    }

    /// The app is usually inactive (non-activating panel), so the menu bar can't route these.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "w": closePin()
        case "c": copyImage()
        case "s": saveImage()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    @objc func closePin() {
        orderOut(nil)
        Self.openWindows.removeAll { $0 === self }
    }

    @objc func copyImage() {
        ImageExporter.copy(capture.cgImage, scale: capture.scale)
        HUD.show(String(localized: "Copied to clipboard"))
    }

    @objc func saveImage() {
        do {
            let url = try ImageExporter.save(capture.cgImage, scale: capture.scale)
            ImageExporter.revealIfWanted(url)
            HUD.show(String(localized: "Saved"), detail: url.lastPathComponent, symbol: "square.and.arrow.down.fill")
        } catch {
            ErrorAlert.saveFailed(error)
        }
    }

    @objc func editImage() {
        EditorWindowController.open(capture)
        closePin()
    }
}

private struct PinCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Close", systemImage: "xmark").labelStyle(.iconOnly)
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .help("Close (Esc)")
        .padding(4)
    }
}

private final class PinnedImageView: NSImageView {
    weak var owner: PinnedImageWindow?
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { owner?.setControlsVisible(true) }
    override func mouseExited(with event: NSEvent) { owner?.setControlsVisible(false) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            owner?.editImage()
        } else {
            window?.performDrag(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let items: [(String, Selector, String)] = [
            (String(localized: "Copy"), #selector(PinnedImageWindow.copyImage), "c"),
            (String(localized: "Save"), #selector(PinnedImageWindow.saveImage), "s"),
            (String(localized: "Annotate"), #selector(PinnedImageWindow.editImage), ""),
            (String(localized: "Close"), #selector(PinnedImageWindow.closePin), "w"),
        ]
        for (title, action, key) in items {
            if action == #selector(PinnedImageWindow.closePin) { menu.addItem(.separator()) }
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = owner
            menu.addItem(item)
        }
        return menu
    }

    // MARK: - Accessibility

    override func accessibilityLabel() -> String? { "Pinned Screenshot" }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let owner else { return nil }
        return [
            NSAccessibilityCustomAction(name: "Copy", target: owner, selector: #selector(PinnedImageWindow.copyImage)),
            NSAccessibilityCustomAction(name: "Save", target: owner, selector: #selector(PinnedImageWindow.saveImage)),
            NSAccessibilityCustomAction(name: "Annotate", target: owner, selector: #selector(PinnedImageWindow.editImage)),
            NSAccessibilityCustomAction(name: "Close", target: owner, selector: #selector(PinnedImageWindow.closePin)),
        ]
    }
}
