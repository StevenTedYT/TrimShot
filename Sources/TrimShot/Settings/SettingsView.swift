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
        AppActivation.bringToFront(window)
    }

    func windowWillClose(_ notification: Notification) {
        AppActivation.windowClosed()
    }
}

enum SettingsPane: Int, CaseIterable {
    case general, screenshot, recording, shortcuts, permissions

    var title: String {
        switch self {
        case .general: return String(localized: "General")
        case .screenshot: return String(localized: "Screenshot")
        case .shortcuts: return String(localized: "Shortcuts")
        case .recording: return String(localized: "Recording")
        case .permissions: return String(localized: "Permissions")
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .screenshot: return "camera.viewfinder"
        case .shortcuts: return "keyboard"
        case .recording: return "record.circle"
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
        case .screenshot: return AnyView(ScreenshotSettingsView())
        case .shortcuts: return AnyView(ShortcutsSettingsView())
        case .recording: return AnyView(RecordingSettingsView())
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

    func scrollingSettingsPane(height: CGFloat = 520) -> some View {
        formStyle(.grouped)
            .frame(width: 500, height: height)
    }
}

struct GeneralSettingsView: View {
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

            UpdateSection(version: Self.version)

            Section {
                LabeledContent("Made by") {
                    HStack(spacing: 4) {
                        Link("StevenTed", destination: URL(string: "https://github.com/StevenTedYT")!)
                        Text("and")
                            .foregroundStyle(.secondary)
                        Link("tanukii", destination: URL(string: "https://untanukii.tech")!)
                    }
                }
            }
        }
        .settingsPane()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLaunchAtLogin()
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }

    private func refreshLaunchAtLogin() {
        launchAtLogin = LaunchAtLogin.isEnabled
        launchNeedsApproval = LaunchAtLogin.needsApproval
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let ok = LaunchAtLogin.setEnabled(enabled)
        refreshLaunchAtLogin()
        if !ok {
            ErrorAlert.show(String(localized: "TrimShot couldn’t change its login item."),
                            detail: String(localized: "Change it in System Settings › General › Login Items."))
        }
    }
}

struct ScreenshotSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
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
                FileNameField(template: $settings.screenshotNameFormat, fallback: FileNameTemplate.screenshotDefault)
                Toggle(isOn: $settings.compressScreenshots) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Compress screenshots")
                        Text("Saves PNGs with an 8-bit palette: lossless up to 256 colors, often 65 to 75 % smaller.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(settings.imageFormat != .png)
                Toggle("Show in Finder after saving", isOn: $settings.showScreenshotsInFinder)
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
    }

    private func chooseFolder() {
        if let url = pickFolder(from: settings.saveDirectory) { settings.saveDirectory = url }
    }
}

@MainActor
private func pickFolder(from directory: URL) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.directoryURL = directory
    panel.prompt = String(localized: "Choose")
    return panel.runModal() == .OK ? panel.url : nil
}

struct RecordingSettingsView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            Section("Saving") {
                LabeledContent("Save to") {
                    HStack {
                        Text(settings.recordingDirectory.path(percentEncoded: false))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") {
                            if let url = pickFolder(from: settings.recordingDirectory) { settings.recordingDirectory = url }
                        }
                    }
                }
                Picker("Export format", selection: $settings.videoFormat) {
                    ForEach(VideoFormat.allCases) { Text($0.label).tag($0) }
                }
                Picker(selection: $settings.videoCompression) {
                    ForEach(VideoCompression.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Compression")
                    Text(settings.videoCompression.summary)
                }
                FileNameField(template: $settings.recordingNameFormat, fallback: FileNameTemplate.recordingDefault)
                Toggle("Show in Finder after exporting", isOn: $settings.showRecordingsInFinder)
                Button("Reset to Downloads") { settings.recordingDirectory = AppSettings.defaultDirectory }
            }

            Section("Audio") {
                Toggle("Record system audio", isOn: $settings.recordSystemAudio)
                PermissionToggle("Record microphone", permission: .microphone, isOn: $settings.recordMicrophone)
            }

            Section {
                PermissionToggle("Record camera", permission: .camera, isOn: $settings.recordCamera)
                Picker("Shape", selection: $settings.webcamShape) {
                    Text("Bubble").tag(WebcamShape.circle)
                    Text("Rectangle").tag(WebcamShape.rectangle)
                }
                .disabled(!settings.recordCamera)
            } header: {
                Text("Camera")
            } footer: {
                Text("Shows your camera while you record. Its shape, position and size can be changed in the editor.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                PermissionToggle("Record keystrokes", permission: .inputMonitoring, isOn: $settings.recordKeystrokes)
                Picker("Keys to record", selection: $settings.keystrokeMode) {
                    Text("All keys").tag(KeystrokeMode.all)
                    Text("Shortcuts only").tag(KeystrokeMode.shortcuts)
                }
                .disabled(!settings.recordKeystrokes)
            } header: {
                Text("Keyboard")
            } footer: {
                Text("Lets the editor show the keys you press and zoom where you type. Shortcuts only keeps keys pressed with ⌘, ⌃ or ⌥, so typed text is never stored. Passwords are never recorded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section {
                Picker("Countdown", selection: $settings.countdownSeconds) {
                    Text("Off").tag(0)
                    ForEach(AppSettings.countdownChoices.filter { $0 > 0 }, id: \.self) { seconds in
                        Text("\(seconds) seconds").tag(seconds)
                    }
                }
            } footer: {
                Text("Press \(CaptureAction.recordScreen.hotKey?.display ?? "the Record Screen shortcut") again or click the menu bar icon to stop.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .scrollingSettingsPane()
    }
}

struct UpdateSection: View {
    let version: String
    @ObservedObject private var updates = UpdateChecker.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Section("Updates") {
            LabeledContent("Version") {
                Text(version)
                    .monospacedDigit()
                    .textSelection(.enabled)
            }
            status
            Toggle("Check for updates automatically", isOn: $settings.checkForUpdates)
            HStack {
                if let lastCheck = updates.lastCheck {
                    Text("Last checked \(lastCheck.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check for Updates") { Task { await updates.check() } }
                    .disabled(updates.state == .checking)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch updates.state {
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…")
            }
        case .upToDate:
            Label {
                Text("TrimShot is up to date")
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .available(let latest):
            LabeledContent {
                Button("Update") { updates.openUpdate() }
                    .buttonStyle(.borderedProminent)
                    .help(Text("Open TrimShot on GitHub"))
            } label: {
                Label {
                    Text("Version \(latest) is available")
                } icon: {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                }
            }
        case .failed:
            Label {
                Text("Couldn’t check for updates. Check your connection and try again.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        case .idle:
            Text("Not checked yet").foregroundStyle(.secondary)
        }
    }
}

struct FileNameField: View {
    @Binding var template: String
    let fallback: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("File name", text: $template, prompt: Text(fallback))
            Text("Example: \(FileNameTemplate.render(template, date: Date(), fallback: fallback))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("Use {date}, {time}, {year}, {month}, {day}, {hour}, {minute} and {second}.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if template != fallback {
                Button("Restore Default Name") { template = fallback }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }
}

struct PermissionToggle: View {
    let title: LocalizedStringKey
    let permission: OptionalPermission
    @Binding var isOn: Bool
    @State private var denied: Bool

    init(_ title: LocalizedStringKey, permission: OptionalPermission, isOn: Binding<Bool>) {
        self.title = title
        self.permission = permission
        _isOn = isOn
        _denied = State(initialValue: permission.isDenied)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: Binding(get: { isOn && !denied }, set: setOn))
                .disabled(denied)
            if denied {
                HStack(spacing: 4) {
                    Text("Access is turned off.")
                    Button("Open System Settings…") { permission.openSettings() }
                        .buttonStyle(.link)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            denied = permission.isDenied
        }
    }

    private func setOn(_ value: Bool) {
        guard value, !permission.isGranted else {
            isOn = value
            return
        }
        Task { @MainActor in
            let granted = await permission.request()
            isOn = granted
            denied = permission.isDenied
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
                ForEach(CaptureAction.allCases) { action in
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
            return String(localized: "macOS uses this shortcut — turn on the switch below")
        }
        if hotKeys.failed.contains(action) { return String(localized: "Already used by another app — pick another one") }
        return nil
    }

    private func setReplaceMacShortcuts(_ replace: Bool) {
        guard SystemScreenshotShortcuts.setEnabled(!replace) else {
            macShortcutsEnabled = SystemScreenshotShortcuts.areEnabled
            ErrorAlert.show(String(localized: "TrimShot couldn’t change the macOS screenshot shortcuts."),
                            detail: String(localized: "Turn them off in System Settings › Keyboard › Keyboard Shortcuts › Screenshots."))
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
    @State private var microphone = OptionalPermission.microphone.isGranted
    @State private var inputMonitoring = OptionalPermission.inputMonitoring.isGranted
    @State private var camera = OptionalPermission.camera.isGranted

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
                optionalRow("Microphone", permission: .microphone, granted: $microphone,
                            note: "Only to record your voice with the screen")
                optionalRow("Camera", permission: .camera, granted: $camera,
                            note: "Only to show you in a bubble in recordings")
                optionalRow("Input Monitoring", permission: .inputMonitoring, granted: $inputMonitoring,
                            note: "Only to show the keys you press in recordings")
            }
        }
        .settingsPane()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            screenRecording = Permissions.hasScreenRecording
            accessibility = Permissions.hasAccessibility
            microphone = OptionalPermission.microphone.isGranted
            inputMonitoring = OptionalPermission.inputMonitoring.isGranted
            camera = OptionalPermission.camera.isGranted
        }
    }

    private func optionalRow(_ title: LocalizedStringKey, permission: OptionalPermission, granted: Binding<Bool>,
                             note: LocalizedStringKey) -> some View {
        permissionRow(title, granted: granted.wrappedValue, note: note) {
            Task { @MainActor in
                let allowed = permission.isDenied ? false : await permission.request()
                if !allowed { permission.openSettings() }
                granted.wrappedValue = permission.isGranted
            }
        }
    }

    private func permissionRow(_ title: LocalizedStringKey, granted: Bool, note: LocalizedStringKey, action: @escaping () -> Void) -> some View {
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
