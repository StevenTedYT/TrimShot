import AVFoundation
import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class VideoEditorWindowController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [VideoEditorWindowController] = []

    static var hasOpenEditors: Bool { !openControllers.isEmpty }

    let doc: VideoEditorDocument
    private var deleteMonitor: Any?

    static func open(folder: URL) async {
        do {
            let doc = try await VideoEditorDocument.load(folder: folder)
            let controller = VideoEditorWindowController(doc: doc)
            openControllers.append(controller)
            AppActivation.windowOpened()
            controller.showWindow(nil)
            if let window = controller.window { AppActivation.bringToFront(window) }
            #if DEBUG
            controller.writeDebugSnapshotIfRequested()
            #endif
        } catch {
            ErrorAlert.show(String(localized: "The recording couldn’t be opened."), detail: error.localizedDescription)
        }
    }

    private init(doc: VideoEditorDocument) {
        self.doc = doc
        let hosting = NSHostingController(rootView: VideoEditorView(doc: doc))
        hosting.sceneBridgingOptions = [.toolbars]
        hosting.sizingOptions = []

        let visible = (NSScreen.main ?? NSScreen.underMouse).visibleFrame
        let size = CGSize(width: min(visible.width * 0.9, 1280), height: min(visible.height * 0.9, 820))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = doc.folder.lastPathComponent
        window.representedURL = doc.folder
        window.toolbarStyle = .unified
        window.minSize = CGSize(width: 760, height: 500)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()
        super.init(window: window)
        window.delegate = self
        deleteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window,
                  event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete),
                  !(self.window?.firstResponder is NSText),
                  self.doc.deleteSelection() else { return event }
            return nil
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc func saveDocument(_ sender: Any?) { doc.export(to: .folder) }
    @objc func saveDocumentAs(_ sender: Any?) { doc.exportWithPanel() }
    @objc func copy(_ sender: Any?) { doc.export(to: .clipboard) }

    func windowWillClose(_ notification: Notification) {
        if let deleteMonitor { NSEvent.removeMonitor(deleteMonitor) }
        deleteMonitor = nil
        doc.close()
        Self.openControllers.removeAll { $0 === self }
        AppActivation.windowClosed()
    }

    #if DEBUG
    private func writeDebugSnapshotIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["TRIMSHOT_VIDEO_SNAPSHOT"] else { return }
        if let seek = ProcessInfo.processInfo.environment["TRIMSHOT_VIDEO_SEEK"].flatMap(Double.init) { doc.seek(to: seek) }
        Task { @MainActor in
            if ProcessInfo.processInfo.environment["TRIMSHOT_VIDEO_TRACK"] != nil, let blur = doc.edits.blurs.first {
                doc.selectedBlur = blur.id
                doc.setTracking(true)
                while doc.trackingProgress != nil { try? await Task.sleep(for: .milliseconds(200)) }
                NSLog("TrimShot debug: tracked \(doc.edits.blurs.first?.track.count ?? 0) keys")
            }
            try? await Task.sleep(for: .seconds(2))
            guard let window else { return }
            for _ in 0..<20 where !(NSApp.isActive && window.isKeyWindow) {
                AppActivation.bringToFront(window)
                try? await Task.sleep(for: .milliseconds(500))
            }
            try? await Task.sleep(for: .seconds(1))
            NSLog("TrimShot debug: snapshot active=\(NSApp.isActive)")
            await snapshotWindow(window, to: path)
            for format in (ProcessInfo.processInfo.environment["TRIMSHOT_VIDEO_EXPORT"] ?? "").split(separator: ",") {
                guard let format = VideoFormat(rawValue: String(format)) else { continue }
                AppSettings.shared.videoFormat = format
                doc.export(to: .folder)
                while doc.exportProgress != nil { try? await Task.sleep(for: .milliseconds(200)) }
            }
        }
    }
    #endif
}

final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    init(player: AVPlayer) {
        super.init(frame: .zero)
        wantsLayer = true
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = .clear
        layer = playerLayer
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(String(localized: "Preview"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

struct PlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerView { PlayerLayerView(player: player) }

    func updateNSView(_ nsView: PlayerLayerView, context: Context) {}
}
