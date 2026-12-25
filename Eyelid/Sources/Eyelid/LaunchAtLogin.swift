import Foundation
import ServiceManagement

/// User choice, not silently defaulted (see SPEC.md Architecture) — surfaced
/// as a menu toggle rather than a first-run onboarding step for this MVP.
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Whether macOS did as asked. It refuses, for example, when it remembers
    /// the app under another signature, or the user turned it off in System
    /// Settings.
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if !isEnabled { try SMAppService.mainApp.register() }
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("[Eyelid] launch at login toggle failed: \(error)")
        }
        return isEnabled == enabled
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
