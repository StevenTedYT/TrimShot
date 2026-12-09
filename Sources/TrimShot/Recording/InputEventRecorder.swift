import AppKit
import Carbon.HIToolbox

@MainActor
final class InputEventRecorder {
    private(set) var events: [InputEvent] = []
    let captureRect: CGRect
    private let clock: () -> Double?
    private var monitors: [Any] = []
    private var keyTap: CFMachPort?
    private var keySource: CFRunLoopSource?

    init(captureRect: CGRect, clock: @escaping () -> Double?) {
        self.captureRect = captureRect
        self.clock = clock
    }

    private var keystrokeMode = KeystrokeMode.all

    func start(recordKeys: Bool, keystrokeMode: KeystrokeMode = .all) {
        self.keystrokeMode = keystrokeMode
        let mouse: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged,
                                            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.record(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mouse, handler: { [weak self] event in
            self?.record(event)
            return event
        }) { monitors.append(local) }
        record(.move, at: NSEvent.mouseLocation)
        if recordKeys { startKeyTap() }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let keyTap { CGEvent.tapEnable(tap: keyTap, enable: false) }
        if let keySource { CFRunLoopRemoveSource(CFRunLoopGetMain(), keySource, .commonModes) }
        keyTap = nil
        keySource = nil
    }

    private func record(_ event: NSEvent) {
        let kind: InputEvent.Kind
        switch event.type {
        case .leftMouseDown, .rightMouseDown: kind = .down
        case .leftMouseUp, .rightMouseUp: kind = .up
        default: kind = .move
        }
        record(kind, at: NSEvent.mouseLocation)
    }

    private func record(_ kind: InputEvent.Kind, at cocoaPoint: CGPoint, key: String? = nil) {
        guard let time = clock() else { return }
        let cg = CaptureMapping.cgPoint(fromCocoa: cocoaPoint, primaryHeight: ScreenGeometry.primaryHeight)
        let p = CaptureMapping.normalized(cg, in: captureRect)
        events.append(InputEvent(time: time, kind: kind, x: p.x, y: p.y, key: key))
    }

    fileprivate func recordKey(_ event: CGEvent) {
        guard !IsSecureEventInputEnabled(), let ns = NSEvent(cgEvent: event) else { return }
        let label = KeyLabel.make(for: ns)
        guard keystrokeMode.includes(label) else { return }
        record(.key, at: NSEvent.mouseLocation, key: label)
    }

    private func startKeyTap() {
        guard CGPreflightListenEventAccess() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, info in
                if type == .keyDown, let info {
                    let recorder = Unmanaged<InputEventRecorder>.fromOpaque(info).takeUnretainedValue()
                    MainActor.assumeIsolated { recorder.recordKey(event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        keyTap = tap
        keySource = source
    }
}

enum KeyLabel {
    private static let special: [Int: String] = [
        kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    static func make(for event: NSEvent) -> String {
        make(keyCode: Int(event.keyCode), characters: event.charactersIgnoringModifiers ?? "",
             modifiers: event.modifierFlags)
    }

    static func make(keyCode: Int, characters: String, modifiers: NSEvent.ModifierFlags) -> String {
        var label = ""
        if modifiers.contains(.control) { label += "⌃" }
        if modifiers.contains(.option) { label += "⌥" }
        if modifiers.contains(.shift) && (special[keyCode] != nil || !modifiers.isDisjoint(with: [.command, .control, .option])) {
            label += "⇧"
        }
        if modifiers.contains(.command) { label += "⌘" }
        let hasCommandKeys = !modifiers.isDisjoint(with: [.command, .control, .option])
        if keyCode == kVK_Space { return hasCommandKeys ? label + "Space" : " " }
        let key = special[keyCode] ?? characters
        let showsUppercase = label.isEmpty == false && special[keyCode] == nil
        return label + (showsUppercase ? key.uppercased() : key)
    }
}
