import AVFoundation
import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@MainActor
final class VideoEditorWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private static var openControllers: [VideoEditorWindowController] = []

    static var hasOpenEditors: Bool { !openControllers.isEmpty }
    /// Editors whose recording would be lost on quit: never saved as a project, and not exported since the last edit.
    static var undecidedControllers: [VideoEditorWindowController] { openControllers.filter { $0.doc.needsSaveDecision } }

    static func closeAllDocuments() {
        for controller in openControllers { controller.doc.close() }
    }

    let doc: VideoEditorDocument
    private var deleteMonitor: Any?
    private var observers: Set<AnyCancellable> = []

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
        window.toolbarStyle = .unified
        window.minSize = CGSize(width: 760, height: 500)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()
        super.init(window: window)
        window.delegate = self
        // The proxy icon only appears once the project is saved: a working copy lives in Application Support.
        doc.$folder
            .sink { [weak self, weak window] folder in
                guard let self, let window else { return }
                window.title = RecordingProject.name(of: folder)
                window.representedURL = self.doc.isSavedProject ? folder : nil
            }
            .store(in: &observers)
        deleteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window,
                  event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete),
                  !(self.window?.firstResponder is NSText),
                  self.doc.deleteSelection() else { return event }
            return nil
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc func saveDocument(_ sender: Any?) { doc.saveProject() }
    @objc func saveDocumentAs(_ sender: Any?) { doc.exportWithPanel() }
    @objc func copy(_ sender: Any?) { doc.export(to: .clipboard) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(saveDocument(_:)):
            menuItem.title = doc.isSavedProject ? String(localized: "Save Project") : String(localized: "Save Project…")
        case #selector(saveDocumentAs(_:)):
            menuItem.title = String(localized: "Export Video…")
        default:
            break
        }
        return doc.exportProgress == nil
    }

    // MARK: - Closing an unsaved recording

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard doc.needsSaveDecision else { return true }
        askToSave(then: { [weak sender] in sender?.close() })
        return false
    }

    /// "Save Project… / Cancel / Don’t Save" sheet, shown only when closing would delete a recording
    /// that was neither saved nor exported. `proceed` runs once it is saved or discarded.
    func askToSave(then proceed: @escaping () -> Void, cancelled: (() -> Void)? = nil) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the project “\(doc.projectName)”?")
        alert.informativeText = String(localized: "The recording and your edits will be deleted if you don’t save the project or export the video.")
        alert.addButton(withTitle: String(localized: "Save Project…"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let dontSave = alert.addButton(withTitle: String(localized: "Don’t Save"))
        dontSave.hasDestructiveAction = true
        dontSave.keyEquivalent = "d"
        dontSave.keyEquivalentModifierMask = [.command]
        AppActivation.bringToFront(window)
        alert.beginSheetModal(for: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn:
                // Wait for an export the panel may have started, so closing doesn't cancel it.
                guard let self, self.doc.saveProject() else { cancelled?(); return }
                Task { @MainActor in
                    while self.doc.exportProgress != nil { try? await Task.sleep(for: .milliseconds(200)) }
                    proceed()
                }
            case .alertThirdButtonReturn:
                proceed()
            default:
                cancelled?()
            }
        }
    }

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
            if ProcessInfo.processInfo.environment["TRIMSHOT_VIDEO_NO_BACKGROUND"] != nil { doc.edits.showsBackground = false }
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
            let environment = ProcessInfo.processInfo.environment
            let compressions = (environment["TRIMSHOT_VIDEO_COMPRESSION"] ?? "off").split(separator: ",")
                .compactMap { VideoCompression(rawValue: String($0)) }
            for format in (environment["TRIMSHOT_VIDEO_EXPORT"] ?? "").split(separator: ",") {
                guard let format = VideoFormat(rawValue: String(format)) else { continue }
                AppSettings.shared.videoFormat = format
                for compression in compressions {
                    AppSettings.shared.videoCompression = compression
                    let started = Date()
                    doc.export(to: .folder)
                    while doc.exportProgress != nil { try? await Task.sleep(for: .milliseconds(200)) }
                    NSLog("TrimShot debug: exported \(format.rawValue) \(compression.rawValue) in \(Date().timeIntervalSince(started))s")
                }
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
