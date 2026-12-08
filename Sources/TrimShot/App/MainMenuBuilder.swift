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
        appMenu.addItem(withTitle: "About TrimShot", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(AppDelegate.openSettings(_:)), keyEquivalent: ",")
        settings.target = appTarget
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(services)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide TrimShot", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit TrimShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, to: main)

        // File menu
        let fileMenu = NSMenu(title: "File")
        let open = NSMenuItem(title: "Open Image…", action: #selector(AppDelegate.openImage(_:)), keyEquivalent: "o")
        open.target = appTarget
        fileMenu.addItem(open)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Save", action: #selector(CanvasView.saveDocument(_:)), keyEquivalent: "s")
        // "Export…" rather than "Save As…": the editor isn't tied to a file, it writes a copy (HIG › File menu).
        let saveAs = NSMenuItem(title: "Export…", action: #selector(CanvasView.saveDocumentAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(saveAs)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(fileMenu, to: main)

        // Edit menu (Undo/Redo titles are set by CanvasView.validateMenuItem, e.g. "Undo Arrow")
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        add(editMenu, to: main)

        // View menu
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Zoom In", action: #selector(CanvasView.zoomIn(_:)), keyEquivalent: "+")
        // ⌘= also zooms in (no Shift needed on most layouts); hidden but still active.
        let zoomInAlt = NSMenuItem(title: "Zoom In", action: #selector(CanvasView.zoomIn(_:)), keyEquivalent: "=")
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        viewMenu.addItem(zoomInAlt)
        viewMenu.addItem(withTitle: "Zoom Out", action: #selector(CanvasView.zoomOut(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: "Actual Size", action: #selector(CanvasView.zoomToActualSize(_:)), keyEquivalent: "0")
        viewMenu.addItem(withTitle: "Zoom to Fit", action: #selector(CanvasView.zoomToFit(_:)), keyEquivalent: "9")
        viewMenu.addItem(.separator())
        let inspector = NSMenuItem(title: "Hide Inspector", action: #selector(CanvasView.toggleInspector(_:)), keyEquivalent: "i")
        inspector.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(inspector)
        viewMenu.addItem(.separator())
        let fullScreen = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        add(viewMenu, to: main)

        // Capture menu
        let capture = NSMenu(title: "Capture")
        populateCaptureMenu(capture, target: appTarget)
        captureMenu = capture
        add(capture, to: main)

        // Image menu
        let imageMenu = NSMenu(title: "Image")
        imageMenu.addItem(withTitle: "Copy Text", action: #selector(CanvasView.copyRecognizedText(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Pin to Screen", action: #selector(CanvasView.pinToScreen(_:)), keyEquivalent: "")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Compress", action: #selector(CanvasView.toggleCompression(_:)), keyEquivalent: "")
        add(imageMenu, to: main)

        // Tools menu: single-letter shortcuts are shown here but handled by the canvas (see ShortcutDisplayMenu).
        let toolsMenu = ShortcutDisplayMenu(title: "Tools")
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
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(windowMenu, to: main)
        NSApp.windowsMenu = windowMenu

        // Help menu: macOS adds its menu search field at the top.
        let helpMenu = NSMenu(title: "Help")
        let shortcuts = NSMenuItem(title: "Keyboard Shortcuts…", action: #selector(AppDelegate.openShortcutSettings(_:)), keyEquivalent: "")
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

    /// Capture commands with their current global shortcuts (shared by the menu bar and the status item menu).
    static func populateCaptureMenu(_ menu: NSMenu, target: AppDelegate) {
        let recording = RecordingController.shared.isActive
        for action in CaptureAction.allCases {
            let stops = action == .recordScreen && recording
            let item = NSMenuItem(
                title: stops ? String(localized: "Stop Recording") : action.title,
                action: #selector(AppDelegate.performCaptureAction(_:)),
                keyEquivalent: action.hotKey?.keyEquivalent ?? ""
            )
            item.keyEquivalentModifierMask = action.hotKey?.modifierFlags ?? []
            item.image = NSImage(systemSymbolName: stops ? "stop.circle" : action.symbol, accessibilityDescription: nil)
            item.representedObject = action.rawValue
            item.target = target
            menu.addItem(item)
        }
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

    static func windowClosed() {
        openWindows = max(0, openWindows - 1)
        if openWindows == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}
