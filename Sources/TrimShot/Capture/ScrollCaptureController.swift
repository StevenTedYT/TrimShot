import AppKit
import ScreenCaptureKit
import SwiftUI

final class ScrollCaptureState: ObservableObject {
    @Published var axis: ImageStitcher.Axis = .vertical
    @Published var autoScroll = false
    @Published var isRunning = false
    @Published var frames = 0
    @Published var length = 0
    @Published var lostTrack = false
}

/// Repeatedly captures a region while the user (or auto-scroll) scrolls it, then stitches the frames.
@MainActor
final class ScrollCaptureController {
    private let screen: NSScreen
    private let rect: CGRect // screen-local points, top-left origin
    private let state = ScrollCaptureState()

    private var borderWindow: NSWindow?
    private var controlPanel: NSPanel?
    private var completion: ((CapturedImage?) -> Void)?
    private var loopTask: Task<Void, Never>?
    private var stitcher: ImageStitcher?
    private var escape: EscapeKeyGrab?

    init(screen: NSScreen, rect: CGRect) {
        self.screen = screen
        self.rect = rect
    }

    func begin(completion: @escaping (CapturedImage?) -> Void) {
        self.completion = completion
        showBorder()
        showControls()
        escape = EscapeKeyGrab { [weak self] in self?.finish(cancelled: true) }
    }

    // MARK: - UI

    private var cocoaRect: CGRect { ScreenGeometry.cocoaRect(rect, in: screen) }

    private func showBorder() {
        let frame = cocoaRect.insetBy(dx: -4, dy: -4)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = ScrollBorderView(frame: CGRect(origin: .zero, size: frame.size))
        window.orderFrontRegardless()
        borderWindow = window
    }

    private func showControls() {
        let view = ScrollCaptureControls(
            state: state,
            onStart: { [weak self] in self?.start() },
            onDone: { [weak self] in self?.finish(cancelled: false) },
            onCancel: { [weak self] in self?.finish(cancelled: true) }
        )
        let hosting = FirstMouseHostingView(rootView: view)
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting

        let vf = screen.visibleFrame
        let r = cocoaRect
        var origin = CGPoint(x: r.midX - size.width / 2, y: r.minY - size.height - 12)
        if origin.y < vf.minY { origin.y = r.maxY + 12 }
        if origin.y + size.height > vf.maxY { origin.y = r.minY + 12 }
        origin.x = min(max(vf.minX + 8, origin.x), vf.maxX - size.width - 8)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        controlPanel = panel
    }

    // MARK: - Capture loop

    private func start() {
        guard !state.isRunning else { return }
        if state.autoScroll && !Permissions.requestAccessibility() {
            state.autoScroll = false
            HUD.warn(String(localized: "Auto-scroll needs Accessibility access"),
                      detail: String(localized: "Enable TrimShot in Privacy & Security → Accessibility, or scroll manually."))
        }
        state.isRunning = true
        stitcher = ImageStitcher(axis: state.axis)

        if state.autoScroll {
            CGWarpMouseCursorPosition(regionCenterCG)
            CGAssociateMouseAndMouseCursorPosition(1)
        }

        loopTask = Task { @MainActor [weak self] in
            await self?.runLoop()
        }
    }

    private var regionCenterCG: CGPoint {
        CGPoint(x: screen.cgOrigin.x + rect.midX, y: screen.cgOrigin.y + rect.midY)
    }

    private func runLoop() async {
        guard let stitcher else { return }
        // Refresh the content so our own (new) windows are excluded from the frames.
        guard let content = try? await ScreenCapturer.content(),
              let display = ScreenCapturer.display(for: screen, in: content) else {
            ErrorAlert.show(String(localized: "The scrolling capture couldn’t start."),
                            detail: String(localized: "TrimShot couldn’t find the display you selected. Try the capture again."))
            finish(cancelled: true)
            return
        }
        let scale = screen.backingScaleFactor
        var idleFrames = 0

        while !Task.isCancelled && state.isRunning {
            if let frame = try? await ScreenCapturer.captureDisplay(display, content: content, sourceRect: rect, scale: scale) {
                let status = await Task.detached(priority: .userInitiated) { stitcher.add(frame) }.value
                guard state.isRunning else { break }
                state.frames = stitcher.frameCount
                state.length = stitcher.totalLength
                switch status {
                case .appended, .started:
                    idleFrames = 0
                    state.lostTrack = false
                case .noMovement:
                    idleFrames += 1
                case .lostTrack:
                    idleFrames += 1
                    state.lostTrack = true
                case .tooLong:
                    finish(cancelled: false)
                    return
                }
            }

            if state.autoScroll {
                if idleFrames >= 4 && stitcher.frameCount > 1 { // reached the end of the content
                    finish(cancelled: false)
                    return
                }
                postScroll()
                try? await Task.sleep(nanoseconds: 350_000_000)
            } else {
                try? await Task.sleep(nanoseconds: 90_000_000)
            }
        }
    }

    private func postScroll() {
        let distance = Int32(((state.axis == .vertical ? rect.height : rect.width) * 0.4).rounded())
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                            wheel1: state.axis == .vertical ? -distance : 0,
                            wheel2: state.axis == .horizontal ? -distance : 0,
                            wheel3: 0)
        event?.location = regionCenterCG
        event?.post(tap: .cghidEventTap)
    }

    private func finish(cancelled: Bool) {
        guard let completion else { return }
        self.completion = nil
        escape?.release()
        escape = nil
        state.isRunning = false
        borderWindow?.orderOut(nil)
        controlPanel?.orderOut(nil)

        let task = loopTask
        let stitcher = self.stitcher
        task?.cancel()
        Task { @MainActor in
            await task?.value // let an in-flight frame finish before reading the stitcher
            if cancelled {
                completion(nil)
                return
            }
            let image = await Task.detached(priority: .userInitiated) { stitcher?.makeImage() }.value
            if let image {
                completion(CapturedImage(cgImage: image, scale: self.screen.backingScaleFactor))
            } else {
                HUD.warn(String(localized: "Nothing captured"), detail: String(localized: "Press Start, then scroll the selected area."))
                completion(nil)
            }
        }
    }
}

private final class ScrollBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 4, yRadius: 4)
        path.lineWidth = 2
        path.setLineDash([8, 5], count: 2, phase: 0)
        NSColor.systemBlue.setStroke()
        path.stroke()
    }
}

private struct ScrollCaptureControls: View {
    @ObservedObject var state: ScrollCaptureState
    let onStart: () -> Void
    let onDone: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if state.isRunning {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.autoScroll ? "Auto-scrolling…" : "Scroll the selected area slowly")
                        .font(.system(size: 12, weight: .semibold))
                    if state.lostTrack {
                        // Orange text on glass is ~2.2:1; keep the text primary and tint only the icon.
                        Label {
                            Text("Lost track — scroll back a little")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .font(.system(size: 11))
                    } else {
                        Text("\(state.frames) frames · \(state.length) px")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: state.lostTrack) { _, lost in
                    if lost { Announcer.announce(String(localized: "Lost track. Scroll back a little.")) }
                }
                Spacer(minLength: 8)
                Button("Done", action: onDone)
                    .buttonStyle(.glassProminent)
            } else {
                Picker("", selection: $state.axis) {
                    Label("Vertical", systemImage: "arrow.up.and.down").tag(ImageStitcher.Axis.vertical)
                    Label("Horizontal", systemImage: "arrow.left.and.right").tag(ImageStitcher.Axis.horizontal)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
                Toggle("Auto-scroll", isOn: $state.autoScroll)
                    .toggleStyle(.checkbox)
                Spacer(minLength: 8)
                Button("Start", action: onStart)
                    .buttonStyle(.glassProminent)
            }
            Button("Cancel", action: onCancel)
                .buttonStyle(.glass)
        }
        .controlSize(.large)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(width: 540)
        .glassEffect(.regular, in: .capsule)
        .padding(10)
    }
}
