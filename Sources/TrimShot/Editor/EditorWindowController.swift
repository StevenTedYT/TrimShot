import AppKit
import Combine
import SwiftUI

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private static var openControllers: [EditorWindowController] = []

    static var hasOpenEditors: Bool { !openControllers.isEmpty }
    static var editedControllers: [EditorWindowController] { openControllers.filter { $0.doc.hasUnsavedChanges } }

    let doc: EditorDocument
    let canvas: CanvasView
    private var observers: Set<AnyCancellable> = []
    /// Shown in the title bar's place (Window menu, Mission Control) until the image is saved.
    private let untitledName: String

    static func open(_ capture: CapturedImage, fileURL: URL? = nil) {
        let controller = EditorWindowController(capture: capture, fileURL: fileURL)
        openControllers.append(controller)
        AppActivation.windowOpened()
        controller.showWindow(nil)
        NSApp.activate()
        controller.window?.makeKeyAndOrderFront(nil)
        controller.window?.makeFirstResponder(controller.canvas)
        #if DEBUG
        controller.writeDebugSnapshotIfRequested()
        #endif
    }

    #if DEBUG
    /// Dev aid: `TRIMSHOT_SNAPSHOT=/path.png` renders the editor window to a PNG (no screen permission needed).
    private func writeDebugSnapshotIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["TRIMSHOT_SNAPSHOT"] else { return }
        if let tool = ProcessInfo.processInfo.environment["TRIMSHOT_TOOL"],
           let editorTool = EditorTool(rawValue: tool) { doc.selectTool(editorTool) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let view = self?.window?.contentView?.superview, // theme frame: includes the toolbar
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
    #endif

    private init(capture: CapturedImage, fileURL: URL?) {
        doc = EditorDocument(capture: capture, fileURL: fileURL)
        canvas = CanvasView(doc: doc)
        untitledName = (ImageExporter.defaultFilename(format: AppSettings.shared.imageFormat) as NSString).deletingPathExtension

        let vf = (NSScreen.main ?? NSScreen.underMouse).visibleFrame
        let pointSize = capture.pointSize
        let chrome = CGSize(width: 64 + EditorView.inspectorWidth, height: 160) // inspector + toolbar + bottom bar
        let size = CGSize(
            width: min(vf.width * 0.9, max(1100, pointSize.width + chrome.width)),
            height: min(vf.height * 0.9, max(560, pointSize.height + chrome.height))
        )

        // The SwiftUI `.toolbar` is bridged into a native NSToolbar → Liquid Glass toolbar groups.
        let hosting = NSHostingController(rootView: EditorView(doc: doc, canvas: canvas))
        hosting.sceneBridgingOptions = [.toolbars]
        hosting.sizingOptions = []

        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.minSize = EditorView.minimumSize
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.contentViewController = hosting
        window.setContentSize(size)
        window.center()

        super.init(window: window)
        window.delegate = self
        doc.closeHandler = { [weak window] in window?.performClose(nil) }

        // Close button dot + title follow the document.
        doc.$hasUnsavedChanges
            .sink { [weak window] edited in window?.isDocumentEdited = edited }
            .store(in: &observers)
        doc.$fileURL
            .sink { [weak self] url in
                guard let self, let window = self.window else { return }
                window.title = url.map { $0.deletingPathExtension().lastPathComponent } ?? self.untitledName
                window.representedURL = url
            }
            .store(in: &observers)
    }

    // MARK: - Closing with unsaved changes

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard doc.hasUnsavedChanges else { return true }
        askToSave(then: { [weak sender] in sender?.close() })
        return false
    }

    /// Standard "Save / Cancel / Don't Save" sheet; `proceed` runs once the changes are saved or discarded.
    func askToSave(then proceed: @escaping () -> Void, cancelled: (() -> Void)? = nil) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the changes made to “\(window.title)”?")
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let dontSave = alert.addButton(withTitle: String(localized: "Don’t Save"))
        dontSave.keyEquivalent = "d"
        dontSave.keyEquivalentModifierMask = [.command]
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn:
                if self?.doc.save() == true { proceed() } else { cancelled?() }
            case .alertThirdButtonReturn:
                proceed()
            default:
                cancelled?()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func windowWillClose(_ notification: Notification) {
        Self.openControllers.removeAll { $0 === self }
        AppActivation.windowClosed()
    }
}

/// An editor that can ask to save before its window closes or the app quits.
@MainActor
protocol SaveReviewing: AnyObject {
    func askToSave(then proceed: @escaping () -> Void, cancelled: (() -> Void)?)
}

extension EditorWindowController: SaveReviewing {}
extension VideoEditorWindowController: SaveReviewing {}
