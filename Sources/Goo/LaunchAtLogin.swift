import ServiceManagement

/// Registers Goo to start with the Mac.
///
/// A background assistant that has to be started by hand after every reboot is
/// one the user will eventually stop starting.
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// - Returns: a message when macOS refused, for showing to the user.
    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            // Registration fails for an app that is not where macOS expects it,
            // which for a hand-built bundle is worth saying out loud.
            return "\(error.localizedDescription) — Goo must be in /Applications for this."
        }
    }
}
