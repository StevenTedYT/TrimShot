import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut (Carbon key code + modifiers), user-configurable.
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    /// Device-independent `NSEvent.ModifierFlags` raw value.
    var modifiers: UInt
    /// Key label shown in menus and settings ("4", "F5", "Space"…).
    var key: String

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var m = 0
        if modifierFlags.contains(.command) { m |= cmdKey }
        if modifierFlags.contains(.option) { m |= optionKey }
        if modifierFlags.contains(.control) { m |= controlKey }
        if modifierFlags.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }

    /// Menu key equivalent (empty for special keys, which menus can't show reliably).
    var keyEquivalent: String { key.count == 1 ? key.lowercased() : "" }

    var display: String {
        var s = ""
        if modifierFlags.contains(.control) { s += "⌃" }
        if modifierFlags.contains(.option) { s += "⌥" }
        if modifierFlags.contains(.shift) { s += "⇧" }
        if modifierFlags.contains(.command) { s += "⌘" }
        return s + key
    }

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = modifiers.intersection(Self.relevantModifiers).rawValue
        self.key = key
    }

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    static func optionShift(_ keyCode: Int, _ key: String) -> HotKey {
        HotKey(keyCode: keyCode, modifiers: [.option, .shift], key: key)
    }

    static func commandShift(_ keyCode: Int, _ key: String) -> HotKey {
        HotKey(keyCode: keyCode, modifiers: [.command, .shift], key: key)
    }

    /// Builds a shortcut from a key press, or nil if it isn't usable as a global shortcut
    /// (needs ⌘, ⌥ or ⌃ — or a function key on its own).
    static func from(_ event: NSEvent) -> HotKey? {
        let mods = event.modifierFlags.intersection(relevantModifiers)
        let code = Int(event.keyCode)
        let special = specialKeys[code]
        let isFunctionKey = special?.hasPrefix("F") == true
        guard !mods.subtracting(.shift).isEmpty || isFunctionKey else { return nil }
        return HotKey(keyCode: code, modifiers: mods, key: special ?? label(for: event))
    }

    /// Unmodified key label; on layouts where digits need Shift (AZERTY) the shifted digit is used.
    private static func label(for event: NSEvent) -> String {
        let plain = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        if let c = plain.first, c.isLetter || c.isNumber { return plain }
        let shifted = event.characters(byApplyingModifiers: .shift)?.uppercased() ?? ""
        if let c = shifted.first, c.isNumber { return shifted }
        return plain.isEmpty ? "#\(event.keyCode)" : plain
    }

    private static let specialKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
}

enum CaptureAction: String, CaseIterable, Identifiable {
    case area
    case window
    case fullscreen
    case scrolling
    case captureText
    case recordScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .area: return String(localized: "Capture Area")
        case .window: return String(localized: "Capture Window")
        case .fullscreen: return String(localized: "Capture Fullscreen")
        case .scrolling: return String(localized: "Scrolling Capture")
        case .captureText: return String(localized: "Capture Text")
        case .recordScreen: return String(localized: "Record Screen")
        }
    }

    var menuTitle: String {
        switch self {
        case .area: return String(localized: "Area")
        case .window: return String(localized: "Window")
        case .fullscreen: return String(localized: "Full Screen")
        case .scrolling: return String(localized: "Scrolling")
        case .captureText: return String(localized: "Text")
        case .recordScreen: return String(localized: "Record Screen")
        }
    }

    var symbol: String {
        switch self {
        case .area: return "viewfinder"
        case .window: return "macwindow"
        case .fullscreen: return "display"
        case .scrolling: return "arrow.up.and.down.text.horizontal"
        case .captureText: return "text.viewfinder"
        case .recordScreen: return "record.circle"
        }
    }

    /// Factory shortcut (Settings can change or clear it).
    var defaultHotKey: HotKey? {
        switch self {
        case .area: return .optionShift(kVK_ANSI_4, "4")
        case .window: return .optionShift(kVK_ANSI_5, "5")
        case .fullscreen: return .optionShift(kVK_ANSI_3, "3")
        case .scrolling: return .optionShift(kVK_ANSI_6, "6")
        case .captureText: return .optionShift(kVK_ANSI_2, "2")
        case .recordScreen: return .optionShift(kVK_ANSI_7, "7")
        }
    }

    /// Shortcut currently assigned in Settings.
    var hotKey: HotKey? { AppSettings.shared.hotKeys[rawValue] }
}
