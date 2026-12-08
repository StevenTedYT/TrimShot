import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Settings window with a fixed toolbar of panes (General, Shortcuts, Permissions), as on every Mac app:
/// the title follows the pane, the last pane reopens, minimize and zoom stay dimmed.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?

    var isVisible: Bool { window?.isVisible ?? false }

    func show(pane: SettingsPane? = nil) {
        if window == nil {
            let tabs = SettingsTabViewController()
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            w.delegate = self
            window = w
        }
        guard let window else { return }
        if let pane, let tabs = window.contentViewController as? NSTabViewController {
            tabs.selectedTabViewItemIndex = pane.rawValue
        }
        if !window.isVisible {
            AppActivation.windowOpened()
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        AppActivation.windowClosed()
    }
}

enum SettingsPane: Int, CaseIterable {
    case general, shortcuts, permissions

    var title: String {
        switch self {
        case .general: return "General"
        case .shortcuts: return "Shortcuts"
        case .permissions: return "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .permissions: return "hand.raised"
        }
    }
}

private final class SettingsTabViewController: NSTabViewController {
    private static let lastPaneKey = "settingsLastPane"

    override func viewDidLoad() {
        super.viewDidLoad()
        tabStyle = .toolbar
        for pane in SettingsPane.allCases {
            let hosting = NSHostingController(rootView: Self.view(for: pane))
            hosting.sizingOptions = .preferredContentSize
            hosting.title = pane.title
            let item = NSTabViewItem(viewController: hosting)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil)
            addTabViewItem(item)
        }
        let last = UserDefaults.standard.integer(forKey: Self.lastPaneKey)
        selectedTabViewItemIndex = SettingsPane(rawValue: last)?.rawValue ?? 0
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        UserDefaults.standard.set(selectedTabViewItemIndex, forKey: Self.lastPaneKey)
    }

    private static func view(for pane: SettingsPane) -> AnyView {
        switch pane {
        case .general: return AnyView(GeneralSettingsView())
        case .shortcuts: return AnyView(ShortcutsSettingsView())
        case .permissions: return AnyView(PermissionsSettingsView())
        }
    }
}

private extension View {
    /// Fixed-width grouped form that sizes the window to its content.
    func settingsPane() -> some View {
        formStyle(.grouped)
            .frame(width: 500)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct GeneralSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchNeedsApproval = LaunchAtLogin.needsApproval

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open at login")
                        if launchNeedsApproval {
                            Label {
                                Text("Allow TrimShot in Login Items to finish")
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                            .font(.caption)
                            .foregroundStyle(.primary)
                        }
                    }
                }
                if launchNeedsApproval {
                    Button("Open Login Items Settings…") { LaunchAtLogin.openLoginItemsSettings() }
                }
            }

            Section("Saving") {
                LabeledContent("Save to") {
                    HStack {
                        Text(settings.saveDirectory.path(percentEncoded: false))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseFolder)
                    }
                }
                Picker("Format", selection: $settings.imageFormat) {
                    ForEach(ImageFormat.allCases) { Text($0.label).tag($0) }
                }
                Button("Reset to Downloads") { settings.saveDirectory = AppSettings.defaultDirectory }
            }

            Section {
                Toggle("Play capture sound", isOn: $settings.playSound)
                Picker("Close overlay automatically", selection: $settings.autoCloseSeconds) {
                    Text("Never").tag(0)
                    Text("After 5 seconds").tag(5)
                    Text("After 10 seconds").tag(10)
                    Text("After 30 seconds").tag(30)
                }
            } header: {
                Text("After capture")
            } footer: {
                Text("A screenshot you haven’t copied or saved is saved to your folder before its overlay closes on its own, or when more than five are open.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .settingsPane()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLaunchAtLogin()
        }
    }

    private func refreshLaunchAtLogin() {
        launchAtLogin = LaunchAtLogin.isEnabled
        launchNeedsApproval = LaunchAtLogin.needsApproval
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let ok = LaunchAtLogin.setEnabled(enabled)
        refreshLaunchAtLogin()
        if !ok {
            ErrorAlert.show("TrimShot couldn’t change its login item.",
                            detail: "Change it in System Settings › General › Login Items.")
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveDirectory
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            settings.saveDirectory = url
        }
    }
}

struct ShortcutsSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var hotKeys = CaptureHotKeys.shared
    @State private var macShortcutsEnabled = SystemScreenshotShortcuts.areEnabled

    var body: some View {
        Form {
            Section {
                ForEach(CaptureAction.allCases.filter(\.isAvailable)) { action in
                    LabeledContent {
                        ShortcutRecorder(action: action)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title)
                            if let note = shortcutNote(for: action) {
                                // Text stays in a label colour (orange text is ~2.2:1); the icon carries the warning tint.
                                Label {
                                    Text(note)
                                } icon: {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                }
                                .font(.caption)
                                .foregroundStyle(.primary)
                            }
                        }
                    }
                }
                Toggle(isOn: Binding(get: { !macShortcutsEnabled }, set: setReplaceMacShortcuts)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use ⌘⇧3 / ⌘⇧4 / ⌘⇧5 for TrimShot")
                        Text("Turns off the macOS screenshot shortcuts (⌘⇧3, ⌘⇧4, ⌘⇧5 and their ⌃ variants) and gives them to TrimShot: fullscreen, area, window. Turn off to give them back to macOS.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Button("Restore Default Shortcuts") { settings.hotKeys = AppSettings.defaultHotKeys }
                    Spacer()
                    Button("Open Keyboard Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
                    }
                }
            } footer: {
                Text("Click a shortcut, then press the new keys. Esc cancels, Delete removes it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .settingsPane()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            macShortcutsEnabled = SystemScreenshotShortcuts.areEnabled
        }
    }

    /// ⌘⇧3/4/5 combinations as macOS uses them (key codes 20, 21, 23).
    private static let macCombos: Set<UInt32> = [20, 21, 23]

    private func isMacScreenshotCombo(_ hotKey: HotKey) -> Bool {
        let mods = hotKey.modifierFlags
        return Self.macCombos.contains(hotKey.keyCode) && mods.contains([.command, .shift]) && !mods.contains(.option)
    }

    private func shortcutNote(for action: CaptureAction) -> String? {
        guard let hotKey = action.hotKey else { return nil }
        if macShortcutsEnabled, isMacScreenshotCombo(hotKey) {
            return "macOS uses this shortcut — turn on the switch below"
        }
        if hotKeys.failed.contains(action) { return "Already used by another app — pick another one" }
        return nil
    }

    private func setReplaceMacShortcuts(_ replace: Bool) {
        guard SystemScreenshotShortcuts.setEnabled(!replace) else {
            macShortcutsEnabled = SystemScreenshotShortcuts.areEnabled
            ErrorAlert.show("TrimShot couldn’t change the macOS screenshot shortcuts.",
                            detail: "Turn them off in System Settings › Keyboard › Keyboard Shortcuts › Screenshots.")
            return
        }
        macShortcutsEnabled = !replace
        if replace {
            settings.setHotKey(.commandShift(kVK_ANSI_3, "3"), for: .fullscreen)
            settings.setHotKey(.commandShift(kVK_ANSI_4, "4"), for: .area)
            settings.setHotKey(.commandShift(kVK_ANSI_5, "5"), for: .window)
        } else {
            // Hand ⌘⇧3/4/5 back: actions using them return to their defaults.
            for action in CaptureAction.allCases {
                if let hotKey = action.hotKey, isMacScreenshotCombo(hotKey) {
                    settings.setHotKey(action.defaultHotKey, for: action)
                }
            }
        }
        // Re-register so the keys macOS just released are grabbed now.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { CaptureHotKeys.shared.reload() }
    }
}

struct PermissionsSettingsView: View {
    @State private var screenRecording = Permissions.hasScreenRecording
    @State private var accessibility = Permissions.hasAccessibility

    var body: some View {
        Form {
            Section {
                permissionRow("Screen Recording", granted: screenRecording, note: "Required for every capture") {
                    Permissions.requestScreenRecordingIfNeeded()
                    Permissions.openScreenRecordingSettings()
                }
                permissionRow("Accessibility", granted: accessibility, note: "Only for auto-scroll in scrolling capture") {
                    Permissions.requestAccessibility()
                    Permissions.openAccessibilitySettings()
                }
            }
        }
        .settingsPane()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            screenRecording = Permissions.hasScreenRecording
            accessibility = Permissions.hasAccessibility
        }
    }

    private func permissionRow(_ title: String, granted: Bool, note: String, action: @escaping () -> Void) -> some View {
        LabeledContent {
            if granted {
                Label {
                    Text("Granted")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            } else {
                Button("Open Settings…", action: action)
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Click, then press a key combination to assign a capture shortcut.
struct ShortcutRecorder: View {
    let action: CaptureAction
    @ObservedObject private var settings = AppSettings.shared
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Press keys…" : (action.hotKey?.display ?? "Record Shortcut"))
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(recording || action.hotKey == nil ? .secondary : .primary)
                    .frame(minWidth: 110)
            }
            .buttonStyle(.bordered)
            .tint(recording ? .accentColor : nil)
            .accessibilityLabel("\(action.title) Shortcut")
            .accessibilityValue(recording ? "Press keys" : (action.hotKey?.display ?? "None"))

            Button {
                settings.setHotKey(nil, for: action)
            } label: {
                Label("Remove Shortcut", systemImage: "xmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .opacity(action.hotKey == nil || recording ? 0 : 1)
            .disabled(action.hotKey == nil || recording)
            .accessibilityHidden(action.hotKey == nil || recording)
            .help("Remove shortcut")
        }
        .onDisappear { stop() }
    }

    private func start() {
        CaptureHotKeys.shared.pause()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection(HotKey.relevantModifiers)
            if mods.isEmpty, event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if mods.isEmpty, event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
                settings.setHotKey(nil, for: action)
                stop()
            } else if let hotKey = HotKey.from(event) {
                settings.setHotKey(hotKey, for: action)
                stop()
            } else {
                NSSound.beep() // needs ⌘, ⌥ or ⌃ (or a function key)
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            CaptureHotKeys.shared.resume()
        }
    }
}
