import AppKit

/// The menu bar shown while an editor or the settings window is open.
/// Menus follow the HIG order: App, File, Edit, View, app-specific (Capture, Image, Tools), Window, Help.
/// Editor commands target the first responder (the canvas), which enables and checks them.
@MainActor
enum MainMenuBuilder {
    /// The Capture menu of the menu bar, rebuilt when shortcuts change in Settings.
    private static var captureMenu: NSMenu?

    static func install(appTarget: AppDelegate) {
        let main = NSMenu()

        // App menu
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: String(localized: "About TrimShot"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updates = NSMenuItem(title: String(localized: "Check for Updates…"),
                                 action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        updates.target = appTarget
        appMenu.addItem(updates)
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: String(localized: "Settings…"), action: #selector(AppDelegate.openSettings(_:)), keyEquivalent: ",")
        settings.target = appTarget
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        let services = NSMenuItem(title: String(localized: "Services"), action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: String(localized: "Services"))
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(services)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Hide TrimShot"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: String(localized: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Quit TrimShot"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, to: main)

        // File menu
        let fileMenu = NSMenu(title: String(localized: "File"))
        let open = NSMenuItem(title: String(localized: "Open Image…"), action: #selector(AppDelegate.openImage(_:)), keyEquivalent: "o")
        open.target = appTarget
        fileMenu.addItem(open)
        let openRecording = NSMenuItem(title: String(localized: "Open Recording…"),
                                       action: #selector(AppDelegate.openRecording(_:)), keyEquivalent: "o")
        openRecording.keyEquivalentModifierMask = [.command, .option]
        openRecording.target = appTarget
        fileMenu.addItem(openRecording)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: String(localized: "Save"), action: #selector(CanvasView.saveDocument(_:)), keyEquivalent: "s")
        // "Export…" rather than "Save As…": the editor isn't tied to a file, it writes a copy (HIG › File menu).
        let saveAs = NSMenuItem(title: String(localized: "Export…"), action: #selector(CanvasView.saveDocumentAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(saveAs)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(fileMenu, to: main)

        // Edit menu (Undo/Redo titles are set by CanvasView.validateMenuItem, e.g. "Undo Arrow")
        let editMenu = NSMenu(title: String(localized: "Edit"))
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: String(localized: "Delete"), action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(editMenu, to: main)

        // View menu
        let viewMenu = NSMenu(title: String(localized: "View"))
        viewMenu.addItem(withTitle: String(localized: "Zoom In"), action: #selector(CanvasView.zoomIn(_:)), keyEquivalent: "+")
        // ⌘= also zooms in (no Shift needed on most layouts); hidden but still active.
        let zoomInAlt = NSMenuItem(title: String(localized: "Zoom In"), action: #selector(CanvasView.zoomIn(_:)), keyEquivalent: "=")
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        viewMenu.addItem(zoomInAlt)
        viewMenu.addItem(withTitle: String(localized: "Zoom Out"), action: #selector(CanvasView.zoomOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: String(localized: "Actual Size"), action: #selector(CanvasView.zoomToActualSize(_:)), keyEquivalent: "0")
        viewMenu.addItem(withTitle: String(localized: "Zoom to Fit"), action: #selector(CanvasView.zoomToFit(_:)), keyEquivalent: "9")
        viewMenu.addItem(.separator())
        let inspector = NSMenuItem(title: String(localized: "Hide Inspector"), action: #selector(CanvasView.toggleInspector(_:)), keyEquivalent: "i")
        inspector.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(inspector)
        viewMenu.addItem(.separator())
        let fullScreen = NSMenuItem(title: String(localized: "Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        add(viewMenu, to: main)

        // Capture menu
        let capture = NSMenu(title: String(localized: "Capture"))
        populateCaptureMenu(capture, target: appTarget)
        captureMenu = capture
        add(capture, to: main)

        // Image menu
        let imageMenu = NSMenu(title: String(localized: "Image"))
        imageMenu.addItem(withTitle: String(localized: "Copy Text"), action: #selector(CanvasView.copyRecognizedText(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: String(localized: "Pin to Screen"), action: #selector(CanvasView.pinToScreen(_:)), keyEquivalent: "")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: String(localized: "Compress"), action: #selector(CanvasView.toggleCompression(_:)), keyEquivalent: "")
        add(imageMenu, to: main)

        // Tools menu: single-letter shortcuts are shown here but handled by the canvas (see ShortcutDisplayMenu).
        let toolsMenu = ShortcutDisplayMenu(title: String(localized: "Tools"))
        for tool in [EditorTool.crop] + EditorTool.drawingTools {
            let item = NSMenuItem(title: tool.title, action: #selector(CanvasView.selectToolFromMenu(_:)),
                                  keyEquivalent: String(tool.shortcut))
            item.keyEquivalentModifierMask = []
            item.representedObject = tool.rawValue
            item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
            toolsMenu.addItem(item)
            if tool == .crop { toolsMenu.addItem(.separator()) }
        }
        add(toolsMenu, to: main)

        // Window menu
        let windowMenu = NSMenu(title: String(localized: "Window"))
        windowMenu.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(windowMenu, to: main)
        NSApp.windowsMenu = windowMenu

        // Help menu: macOS adds its menu search field at the top.
        let helpMenu = NSMenu(title: String(localized: "Help"))
        let shortcuts = NSMenuItem(title: String(localized: "Keyboard Shortcuts…"), action: #selector(AppDelegate.openShortcutSettings(_:)), keyEquivalent: "")
        shortcuts.target = appTarget
        helpMenu.addItem(shortcuts)
        add(helpMenu, to: main)
        NSApp.helpMenu = helpMenu

        NSApp.mainMenu = main
    }

    /// Rebuilds the menu bar's Capture menu so its shortcuts match Settings.
    static func refreshCaptureMenu(target: AppDelegate) {
        guard let captureMenu else { return }
        captureMenu.removeAllItems()
        populateCaptureMenu(captureMenu, target: target)
    }

    static func populateCaptureMenu(_ menu: NSMenu, target: AppDelegate) {
        let recording = RecordingController.shared.isActive
        menu.addItem(.sectionHeader(title: String(localized: "Screenshot")))
        for action in CaptureAction.allCases where action != .recordScreen {
            menu.addItem(captureItem(action, title: action.menuTitle, symbol: action.symbol, target: target))
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: String(localized: "Recording")))
        menu.addItem(captureItem(.recordScreen,
                                 title: recording ? String(localized: "Stop Recording") : CaptureAction.recordScreen.menuTitle,
                                 symbol: recording ? "stop.circle" : CaptureAction.recordScreen.symbol, target: target))
    }

    private static func captureItem(_ action: CaptureAction, title: String, symbol: String, target: AppDelegate) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(AppDelegate.performCaptureAction(_:)),
                              keyEquivalent: action.hotKey?.keyEquivalent ?? "")
        item.keyEquivalentModifierMask = action.hotKey?.modifierFlags ?? []
        item.allowsAutomaticKeyEquivalentLocalization = false
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.representedObject = action.rawValue
        item.target = target
        return item
    }

    private static func add(_ menu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}

/// Shows single-letter shortcuts (R, A, T…) without handling them: a bare letter must reach the canvas,
/// or a text field while an annotation is being typed. Menus otherwise swallow it, even when disabled.
final class ShortcutDisplayMenu: NSMenu {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        return super.performKeyEquivalent(with: event)
    }
}

/// Shows a Dock icon + menu bar only while TrimShot has real windows open.
@MainActor
enum AppActivation {
    private static var openWindows = 0

    static func windowOpened() {
        openWindows += 1
        if openWindows == 1 { NSApp.setActivationPolicy(.regular) }
    }

    static func bringToFront(_ window: NSWindow) {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        DispatchQueue.main.async {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
    }

    static func windowClosed() {
        openWindows = max(0, openWindows - 1)
        if openWindows == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}
