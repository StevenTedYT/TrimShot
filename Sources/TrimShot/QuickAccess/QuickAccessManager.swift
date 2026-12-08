import AppKit
import SwiftUI

/// NSHostingView that reacts to the first click even when the window isn't key.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Stack of capture thumbnails in the bottom-left corner of the screen.
@MainActor
final class QuickAccessManager {
    static let shared = QuickAccessManager()

    private var items: [QuickAccessItem] = []
    private var screen: NSScreen = .underMouse
    private let margin: CGFloat = 4   // + the card's 10 pt shadow padding
    private let spacing: CGFloat = -12 // panels overlap their shadow padding: ~8 pt visible gap
    private let maxItems = 5

    func present(_ capture: CapturedImage) {
        screen = .underMouse
        let item = QuickAccessItem(capture: capture, manager: self)
        items.append(item)
        if items.count > maxItems, let oldest = items.first { dismissKeepingCapture(oldest) }
        layout(newItem: item)
        Announcer.announce(String(localized: "Screenshot ready in the bottom-left corner"))

        let seconds = AppSettings.shared.autoCloseSeconds
        if seconds > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self, weak item] in
                guard let self, let item, !item.isHovered else { return }
                self.dismissKeepingCapture(item)
            }
        }
    }

    /// Removal the user didn't ask for (auto-close, too many cards): a capture they haven't copied,
    /// saved, opened or dragged anywhere is saved to their folder first instead of being lost.
    private func dismissKeepingCapture(_ item: QuickAccessItem) {
        if !item.isHandled {
            do {
                let url = try ImageExporter.save(item.capture.cgImage, scale: item.capture.scale)
                HUD.show(String(localized: "Screenshot saved to \(url.deletingLastPathComponent().lastPathComponent)"),
                         detail: url.lastPathComponent, symbol: "square.and.arrow.down.fill")
            } catch {
                ErrorAlert.saveFailed(error)
            }
        }
        dismiss(item)
    }

    func dismiss(_ item: QuickAccessItem, animated: Bool = true) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        item.closePanel(animated: animated)
        layout(newItem: nil)
    }

    /// Newest capture sits at the bottom; older ones move up.
    private func layout(newItem: QuickAccessItem?) {
        let vf = screen.visibleFrame
        var y = vf.minY + margin
        for item in items.reversed() {
            let size = item.size
            let frame = CGRect(x: vf.minX + margin, y: y, width: size.width, height: size.height)
            if item === newItem {
                item.panel.setFrame(frame.offsetBy(dx: -(size.width + margin), dy: 0), display: false)
                item.panel.alphaValue = 0
                item.panel.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                item.panel.animator().setFrame(frame, display: true)
                item.panel.animator().alphaValue = 1
            }
            y += size.height + spacing
        }
    }
}

@MainActor
final class QuickAccessItem {
    let capture: CapturedImage
    let panel: NSPanel
    static let cardSize = CGSize(width: 196, height: 144)

    let size: CGSize
    let cardSize: CGSize
    var isHovered = false
    /// The capture went somewhere (copied, saved, edited, pinned or dragged out).
    private(set) var isHandled = false
    private weak var manager: QuickAccessManager?

    init(capture: CapturedImage, manager: QuickAccessManager) {
        self.capture = capture
        self.manager = manager

        // Always the same horizontal card, whatever the capture's shape.
        cardSize = QuickAccessItem.cardSize
        let pad = QuickAccessView.padding * 2
        size = CGSize(width: cardSize.width + pad, height: cardSize.height + pad) // + shadow room

        panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let thumbnail = capture.cgImage.thumbnail(maxSide: 1000)
        let view = QuickAccessView(
            thumbnail: NSImage(cgImage: thumbnail, size: .zero),
            imageAspect: CGFloat(capture.cgImage.width) / CGFloat(max(1, capture.cgImage.height)),
            size: cardSize,
            actions: QuickAccessActions(
                copy: { [weak self] in self?.copy() },
                save: { [weak self] in self?.save() },
                edit: { [weak self] in self?.edit() },
                pin: { [weak self] in self?.pin() },
                copyText: { [weak self] in self?.copyText() },
                close: { [weak self] in self?.close(animated: true) },
                hover: { [weak self] in self?.isHovered = $0 },
                dragURL: { [weak self] in
                    guard let self else { return nil }
                    self.isHandled = true
                    return ImageExporter.temporaryFile(for: self.capture.cgImage, scale: self.capture.scale)
                }
            )
        )
        panel.contentView = FirstMouseHostingView(rootView: view)
    }

    // MARK: - Actions

    private func copy() {
        isHandled = true
        ImageExporter.copy(capture.cgImage, scale: capture.scale)
        HUD.show(String(localized: "Copied to clipboard"))
        close(animated: true)
    }

    private func save() {
        do {
            let url = try ImageExporter.save(capture.cgImage, scale: capture.scale)
            ImageExporter.revealIfWanted(url)
            isHandled = true
            HUD.show(String(localized: "Saved to \(url.deletingLastPathComponent().lastPathComponent)"), detail: url.lastPathComponent,
                     symbol: "square.and.arrow.down.fill")
            close(animated: true)
        } catch {
            ErrorAlert.saveFailed(error)
        }
    }

    private func edit() {
        isHandled = true
        EditorWindowController.open(capture)
        close(animated: false)
    }

    private func pin() {
        isHandled = true
        PinnedImageWindow.show(capture)
        close(animated: false)
    }

    private func copyText() {
        let image = capture.cgImage
        Task { await SmartCopy.perform(on: image) }
    }

    /// Removes this item from the stack (and its panel from the screen).
    func close(animated: Bool) {
        if let manager {
            manager.dismiss(self, animated: animated)
        } else {
            panel.orderOut(nil)
        }
    }

    /// Called by the manager once the item has been removed from the stack.
    func closePanel(animated: Bool) {
        let panel = self.panel
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }
}
