import AppKit
import SwiftUI

/// Small transient toast shown at the bottom of the screen.
@MainActor
enum HUD {
    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?

    static func show(_ title: String, detail: String? = nil, symbol: String = "checkmark.circle.fill",
                     duration: TimeInterval = 1.8) {
        hideWork?.cancel()
        panel?.orderOut(nil)
        Announcer.announce([title, detail].compactMap { $0 }.joined(separator: ", "))

        let hosting = NSHostingView(rootView: HUDView(title: title, detail: detail, symbol: symbol,
                                                      detailLines: duration > 2 ? 2 : 1))
        let size = hosting.fittingSize
        let p = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = hosting

        let vf = NSScreen.underMouse.visibleFrame
        p.setFrameOrigin(CGPoint(x: vf.midX - size.width / 2, y: vf.minY + 72))
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            p.animator().alphaValue = 1
        }
        panel = p

        let work = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                p.animator().alphaValue = 0
            }, completionHandler: {
                p.orderOut(nil)
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    /// An expected outcome worth noticing ("No text found"), not a failure: stays longer than a confirmation.
    /// Failures go through `ErrorAlert`, which stays until dismissed.
    static func warn(_ title: String, detail: String? = nil) {
        show(title, detail: detail, symbol: "exclamationmark.triangle.fill", duration: 4)
    }
}

/// Failures people must not miss (a file wasn't saved, a capture failed): an alert that stays until
/// dismissed, as a sheet on the editor when one is in front.
@MainActor
enum ErrorAlert {
    static func show(_ message: String, detail: String? = nil) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail ?? ""
        alert.addButton(withTitle: String(localized: "OK"))
        if let window = NSApp.keyWindow, window.isVisible, !(window is NSPanel), window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            NSApp.activate()
            alert.runModal()
        }
    }

    /// Saving failed: say why, and where to fix it.
    static func saveFailed(_ error: Error) {
        show("The screenshot couldn’t be saved.",
             detail: String(localized: "\(error.localizedDescription)\n\nCheck the folder chosen in Settings › Screenshot."))
    }
}

private struct HUDView: View {
    let title: String
    let detail: String?
    let symbol: String
    var detailLines = 1

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(detailLines)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .frame(maxWidth: 440)
        .glassEffect(.regular, in: .capsule)
        .padding(10)
    }
}
