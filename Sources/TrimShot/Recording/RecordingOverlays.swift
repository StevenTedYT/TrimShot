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
        let escape = KeyGrab.escape { cancelled = true }
        defer {
            escape.release()
            panel.orderOut(nil)
        }
        for value in stride(from: seconds, through: 1, by: -1) {
            model.value = value
            #if DEBUG
            if value == 2, let path = ProcessInfo.processInfo.environment["TRIMSHOT_COUNTDOWN_SNAPSHOT"] {
                try? await Task.sleep(for: .milliseconds(400))
                await snapshotWindow(panel, to: path)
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
        panel.setFrameOrigin(CGPoint(x: area.midX - size.width / 2, y: area.maxY - size.height - 12))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    #if DEBUG
    func snapshot(to path: String) async {
        if let panel { await snapshotWindow(panel, to: path) }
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
            .accessibilityValue(Text(Duration.seconds(controller.elapsed).formatted(.units(allowed: [.minutes, .seconds], width: .wide))))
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
func snapshotWindow(_ window: NSWindow, to path: String) async {
    guard let content = try? await ScreenCapturer.content(),
          let scWindow = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return }
    let filter = SCContentFilter(desktopIndependentWindow: scWindow)
    let scale = CGFloat(filter.pointPixelScale)
    let config = SCStreamConfiguration()
    config.width = Int(filter.contentRect.width * scale)
    config.height = Int(filter.contentRect.height * scale)
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}
#endif
