import AppKit
import Carbon.HIToolbox

/// Registers system-wide hotkeys through Carbon (no Accessibility permission needed).
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var eventHandler: EventHandlerRef?
    private var nextID: UInt32 = 1
    private let signature: OSType = 0x5452_534D // 'TRSM'

    /// Returns an id for `unregister`, or nil if the combination is taken by another app or the system.
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            NSLog("TrimShot: failed to register hotkey \(keyCode)/\(modifiers) (status \(status))")
            return nil
        }
        refs[id] = ref
        handlers[id] = handler
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers[id] = nil
    }

    fileprivate func handle(id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return status }
            let id = hotKeyID.id
            DispatchQueue.main.async { HotKeyManager.shared.handle(id: id) }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }
}

/// Grabs a key system-wide while a capture overlay is on screen.
/// A local key monitor isn't enough: macOS may refuse to activate a menu-bar app from a hotkey,
/// in which case the key would go to the app underneath instead of the overlay.
@MainActor
final class KeyGrab {
    private var id: UInt32?

    init(_ keyCode: Int, modifiers: UInt32 = 0, _ handler: @escaping @MainActor () -> Void) {
        id = HotKeyManager.shared.register(keyCode: UInt32(keyCode), modifiers: modifiers) {
            MainActor.assumeIsolated { handler() }
        }
    }

    static func escape(_ handler: @escaping @MainActor () -> Void) -> KeyGrab {
        KeyGrab(kVK_Escape, handler)
    }

    func release() {
        if let id { HotKeyManager.shared.unregister(id) }
        id = nil
    }
}
