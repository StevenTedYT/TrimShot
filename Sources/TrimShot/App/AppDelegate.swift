import AppKit
import Combine

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var hotKeyObserver: AnyCancellable?
    private var recordingObserver: AnyCancellable?
    private var recordingTimer: Timer?
    private var updateTimer: Timer?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenuBuilder.install(appTarget: self)
        setupStatusItem()
        CaptureHotKeys.shared.start()
        // Keep the status menu's shortcut labels in sync with Settings.
        hotKeyObserver = AppSettings.shared.$hotKeys
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                statusItem?.menu = buildStatusMenu()
                MainMenuBuilder.refreshCaptureMenu(target: self)
            }
        recordingObserver = RecordingController.shared.$state
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.recordingStateChanged() }
        Permissions.requestScreenRecordingIfNeeded()
        LaunchAtLogin.enableOnFirstLaunch()
        UpdateChecker.shared.checkInBackgroundIfDue()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { _ in
            MainActor.assumeIsolated { UpdateChecker.shared.checkInBackgroundIfDue() }
        }
        #if DEBUG
        if let look = ProcessInfo.processInfo.environment["TRIMSHOT_APPEARANCE"] { NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua) }
        writeSettingsSnapshotIfRequested()
        recordTestClipIfRequested()
        #endif
    }

    #if DEBUG
    private func recordTestClipIfRequested() {
        guard let seconds = ProcessInfo.processInfo.environment["TRIMSHOT_RECORD_TEST"].flatMap(Double.init) else { return }
        _ = Task { @MainActor in
            let screen = NSScreen.main ?? NSScreen.screens[0]
            guard await Countdown.run(on: screen) else { return }
            try await RecordingController.shared.start(.display(screen, rect: nil))
            try await Task.sleep(for: .seconds(seconds / 2))
            if let path = ProcessInfo.processInfo.environment["TRIMSHOT_BAR_SNAPSHOT"] {
                await RecordingControlBar.shared.snapshot(to: path)
            }
            RecordingController.shared.togglePause()
            try await Task.sleep(for: .seconds(1))
            RecordingController.shared.togglePause()
            try await Task.sleep(for: .seconds(seconds / 2))
            RecordingController.shared.stop()
        }
    }

    /// Dev aid: `TRIMSHOT_SETTINGS_SNAPSHOT=/path.png` renders the Settings window to a PNG.
    private func writeSettingsSnapshotIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["TRIMSHOT_SETTINGS_SNAPSHOT"] else { return }
        let pane = ProcessInfo.processInfo.environment["TRIMSHOT_SETTINGS_PANE"].flatMap(Int.init).flatMap(SettingsPane.init)
        SettingsWindowController.shared.show(pane: pane)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard let view = SettingsWindowController.shared.window?.contentView?.superview,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
    #endif

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening TrimShot again (Finder, Spotlight, Launchpad) while it runs shows Settings, so the app
    /// stays reachable even when macOS hides its menu bar item.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { SettingsWindowController.shared.show() }
        return true
    }

    /// Quitting goes through each editor with unsaved changes, one sheet at a time: images with unsaved
    /// edits, then recordings that were neither saved as a project nor exported.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let edited: [SaveReviewing] = EditorWindowController.editedControllers
            + VideoEditorWindowController.undecidedControllers
        guard !edited.isEmpty else { return .terminateNow }
        reviewBeforeQuitting(edited)
        return .terminateLater
    }

    /// Quitting doesn't close windows: save each recording's edits and delete the unsaved working copies.
    func applicationWillTerminate(_ notification: Notification) {
        VideoEditorWindowController.closeAllDocuments()
    }

    private func reviewBeforeQuitting(_ controllers: [SaveReviewing]) {
        guard let first = controllers.first else {
            NSApp.reply(toApplicationShouldTerminate: true)
            return
        }
        first.askToSave(then: { [weak self] in
            self?.reviewBeforeQuitting(Array(controllers.dropFirst()))
        }, cancelled: {
            NSApp.reply(toApplicationShouldTerminate: false)
        })
    }

    /// `open -a TrimShot image.png` (or "Open With") opens the image in the editor.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { openInEditor(url) }
    }

    private func openInEditor(_ url: URL) {
        if RecordingProject.isProject(url) {
            Task { await VideoEditorWindowController.open(folder: url) }
            return
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        EditorWindowController.open(CapturedImage(cgImage: image, scale: scale), fileURL: url)
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "TrimShot")
            image?.isTemplate = true
            button.image = image
        }
        item.menu = buildStatusMenu()
        statusItem = item
    }

    private func recordingStateChanged() {
        guard let item = statusItem, let button = item.button else { return }
        statusItem?.menu = buildStatusMenu()
        MainMenuBuilder.refreshCaptureMenu(target: self)
        recordingTimer?.invalidate()
        recordingTimer = nil
        if RecordingController.shared.isActive {
            item.menu = nil
            button.image = NSImage(systemSymbolName: "stop.circle.fill",
                                   accessibilityDescription: String(localized: "Stop Recording"))
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(stopRecording(_:))
            updateRecordingTitle()
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateRecordingTitle() }
            }
        } else {
            button.title = ""
            button.action = nil
            button.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "TrimShot")
        }
        button.image?.isTemplate = true
    }

    private func updateRecordingTitle() {
        statusItem?.button?.attributedTitle = NSAttributedString(
            string: " " + Duration.seconds(RecordingController.shared.elapsed).formatted(.time(pattern: .minuteSecond)),
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)])
    }

    @objc func stopRecording(_ sender: Any?) {
        RecordingController.shared.stop()
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        MainMenuBuilder.populateCaptureMenu(menu, target: self)

        menu.addItem(.separator())
        let open = NSMenuItem(title: String(localized: "Open Image…"), action: #selector(openImage(_:)), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        let openRecording = NSMenuItem(title: String(localized: "Open Recording…"), action: #selector(openRecording(_:)),
                                       keyEquivalent: "")
        openRecording.target = self
        menu.addItem(openRecording)

        menu.addItem(.separator())
        let settings = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings(_:)), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "Quit TrimShot"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    // MARK: - Actions

    @objc func performCaptureAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = CaptureAction(rawValue: raw) else { return }
        // Let the menu close before the overlay shows up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            CaptureCoordinator.shared.perform(action)
        }
    }

    @objc func openRecording(_ sender: Any?) {
        let panel = NSOpenPanel()
        // Folders stay choosable for recordings made before projects became .trimshot files.
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [RecordingProject.utType, .folder]
        panel.allowsMultipleSelection = false
        panel.directoryURL = AppSettings.shared.recordingDirectory
        panel.message = String(localized: "Choose a TrimShot project.")
        panel.prompt = String(localized: "Open")
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard RecordingProject.isProject(url) else {
            ErrorAlert.show(String(localized: "This isn’t a TrimShot project."),
                            detail: String(localized: "Choose a .trimshot file saved from the video editor."))
            return
        }
        Task { await VideoEditorWindowController.open(folder: url) }
    }

    @objc func openImage(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openInEditor(url)
    }

    @objc func openSettings(_ sender: Any?) {
        SettingsWindowController.shared.show()
    }

    @objc func checkForUpdates(_ sender: Any?) {
        SettingsWindowController.shared.show(pane: .general)
        Task { await UpdateChecker.shared.check() }
    }

    @objc func openShortcutSettings(_ sender: Any?) {
        SettingsWindowController.shared.show(pane: .shortcuts)
    }
}
