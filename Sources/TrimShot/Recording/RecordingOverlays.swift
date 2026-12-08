import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor
private func makeFloatingPanel(_ view: some View, movable: Bool) -> NSPanel {
    let hosting = FirstMouseHostingView(rootView: view)
    let panel = NSPanel(contentRect: CGRect(origin: .zero, size: hosting.fittingSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .statusBar
    panel.hidesOnDeactivate = false
    panel.isMovableByWindowBackground = movable
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.contentView = hosting
    return panel
}

@MainActor
enum Countdown {
    static func run(on screen: NSScreen, seconds: Int = 3) async -> Bool {
        let model = CountdownModel(value: seconds)
        let panel = makeFloatingPanel(CountdownView(model: model), movable: false)
        panel.ignoresMouseEvents = true
        let size = panel.frame.size
        panel.setFrameOrigin(CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2))
        panel.orderFrontRegardless()

        var cancelled = false
        let escape = EscapeKeyGrab { cancelled = true }
        defer {
            escape.release()
            panel.orderOut(nil)
        }
        for value in stride(from: seconds, through: 1, by: -1) {
            model.value = value
            #if DEBUG
            if value == 2, let path = ProcessInfo.processInfo.environment["TRIMSHOT_COUNTDOWN_SNAPSHOT"] {
                try? await Task.sleep(for: .milliseconds(400))
                await snapshotPanel(panel, to: path)
            }
            #endif
            Announcer.announce(String(localized: "Recording in \(value)"))
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(100))
                if cancelled { return false }
            }
        }
        return true
    }
}

@MainActor
private final class CountdownModel: ObservableObject {
    @Published var value: Int
    init(value: Int) { self.value = value }
}

private struct CountdownView: View {
    @ObservedObject var model: CountdownModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            Text(model.value, format: .number)
                .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                .animation(reduceMotion ? nil : .snappy, value: model.value)
            Text("Esc to cancel")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(width: 160, height: 160)
        .glassEffect(.regular, in: .circle)
        .padding(16)
        .accessibilityElement(children: .combine)
    }
}

@MainActor
final class RecordingControlBar {
    static let shared = RecordingControlBar()
    private var panel: NSPanel?

    func show(on screen: NSScreen) {
        guard panel == nil else { return }
        let panel = makeFloatingPanel(RecordingControlView(controller: .shared), movable: true)
        let size = panel.frame.size
        let area = screen.visibleFrame
        panel.setFrameOrigin(CGPoint(x: area.midX - size.width / 2, y: area.minY + 24))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    #if DEBUG
    func snapshot(to path: String) async {
        if let panel { await snapshotPanel(panel, to: path) }
    }
    #endif

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct RecordingControlView: View {
    @ObservedObject var controller: RecordingController

    private var paused: Bool { controller.state == .paused }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: paused ? "pause.circle.fill" : "record.circle.fill")
                .font(.title2)
                .foregroundStyle(paused ? Color.secondary : Color.red)
                .accessibilityHidden(true)
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                Text(Duration.seconds(controller.elapsed).formatted(.time(pattern: .minuteSecond)))
                    .font(.body.monospacedDigit().weight(.medium))
                    .frame(minWidth: 40, alignment: .leading)
            }
            .accessibilityLabel(paused ? Text("Recording paused") : Text("Recording"))
            Button {
                controller.togglePause()
            } label: {
                Label(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
                    .labelStyle(.iconOnly)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.glass)
            .help(paused ? Text("Resume") : Text("Pause"))
            Button {
                controller.stop()
            } label: {
                Label("Stop Recording", systemImage: "stop.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.red)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.glass)
            .help(Text("Stop Recording"))
        }
        .controlSize(.large)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .padding(10)
    }
}

#if DEBUG
@MainActor
func snapshotPanel(_ panel: NSPanel, to path: String) async {
        guard let screen = panel.screen,
              let content = try? await ScreenCapturer.content(),
              let display = ScreenCapturer.display(for: screen, in: content) else { return }
        let frame = panel.frame.insetBy(dx: -40, dy: -30)
        let rect = CGRect(x: frame.minX - screen.frame.minX, y: screen.frame.maxY - frame.maxY,
                          width: frame.width, height: frame.height)
        let config = SCStreamConfiguration()
        config.sourceRect = rect
        config.width = Int(rect.width * screen.backingScaleFactor)
        config.height = Int(rect.height * screen.backingScaleFactor)
        config.showsCursor = false
        let filter = SCContentFilter(display: display, excludingWindows: [])
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
#endif
