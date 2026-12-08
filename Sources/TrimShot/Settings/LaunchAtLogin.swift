import Foundation
import ServiceManagement

/// Opens TrimShot when the user logs in, through the system's Login Items (System Settings › General › Login Items).
/// The state lives in the system, not in UserDefaults, so a change made in System Settings shows up here too.
enum LaunchAtLogin {
    private static let initializedKey = "launchAtLoginInitialized"

    static var isEnabled: Bool {
        switch SMAppService.mainApp.status {
        case .enabled, .requiresApproval: return true
        default: return false
        }
    }

    /// True when macOS registered the login item but the user must still allow it in System Settings.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    /// On by default: registers the login item the first time the app runs, then leaves the choice to the user.
    static func enableOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: initializedKey) else { return }
        defaults.set(true, forKey: initializedKey)
        setEnabled(true)
    }

    /// Returns false if macOS refused the change.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status != .notRegistered { try SMAppService.mainApp.unregister() }
            }
            return true
        } catch {
            NSLog("TrimShot: launch at login change failed: \(error)")
            return false
        }
    }

    static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
