import Foundation

/// Turns the macOS screenshot shortcuts (⌘⇧3, ⌃⌘⇧3, ⌘⇧4, ⌃⌘⇧4, ⌘⇧5) on or off, exactly like
/// System Settings → Keyboard → Keyboard Shortcuts → Screenshots does, so TrimShot can use them.
enum SystemScreenshotShortcuts {
    private static let domain = "com.apple.symbolichotkeys" as CFString
    private static let key = "AppleSymbolicHotKeys" as CFString

    /// Symbolic hotkey id → default (character, key code, modifier mask).
    private static let entries: [Int: [Int]] = [
        28: [51, 20, 1_179_648],  // ⌘⇧3  save screen
        29: [51, 20, 1_441_792],  // ⌃⌘⇧3 copy screen
        30: [52, 21, 1_179_648],  // ⌘⇧4  save area
        31: [52, 21, 1_441_792],  // ⌃⌘⇧4 copy area
        184: [53, 23, 1_179_648], // ⌘⇧5  screenshot & recording options
    ]

    private static func read() -> [String: Any] {
        CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] ?? [:]
    }

    /// True if any of the macOS screenshot shortcuts is still active (missing entries default to on).
    static var areEnabled: Bool {
        let all = read()
        return entries.keys.contains { id in
            guard let entry = all[String(id)] as? [String: Any] else { return true }
            return (entry["enabled"] as? Bool) ?? true
        }
    }

    /// Writes the change and asks the system to apply it right away. Returns false if it couldn't be saved.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        var all = read()
        for (id, parameters) in entries {
            var entry = all[String(id)] as? [String: Any]
                ?? ["value": ["parameters": parameters, "type": "standard"] as [String: Any]]
            entry["enabled"] = enabled
            all[String(id)] = entry
        }
        CFPreferencesSetValue(key, all as CFDictionary, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return false }
        applyNow()
        return areEnabled == enabled
    }

    /// Makes the WindowServer reload keyboard shortcuts without logging out.
    private static func applyNow() {
        let tool = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
        guard FileManager.default.isExecutableFile(atPath: tool) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-u"]
        try? process.run()
        process.waitUntilExit()
    }
}
