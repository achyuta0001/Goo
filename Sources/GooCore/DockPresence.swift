import Foundation

/// Whether Goo should have a Dock icon, from which of its windows are open.
///
/// Decided 2026-09-26, with the owner: Goo lives in the notch and has no Dock
/// icon at rest, but while one of its real windows is open — the dashboard,
/// the setup window — it is an application somebody is using, and should be
/// in the Dock and in Command-Tab like one. When the last one closes it goes
/// back to being a helper. Panels, orbs and overlays never count.
public struct DockPresence {
    private var open: Set<String> = []

    public init() {}

    /// A window came up. Returns whether the Dock icon should now show.
    public mutating func opened(_ window: String) -> Bool {
        open.insert(window)
        return true
    }

    /// A window went away. Returns whether the Dock icon should still show.
    public mutating func closed(_ window: String) -> Bool {
        open.remove(window)
        return !open.isEmpty
    }

    public var showsInDock: Bool { !open.isEmpty }
}
