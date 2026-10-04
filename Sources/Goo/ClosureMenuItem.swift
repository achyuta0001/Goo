import AppKit

/// A menu item that runs a closure, for menus built on the spot — an agent
/// orb's right-click menu names the conversation it acts on, which a
/// selector on `AppDelegate` would have to find again from the sender.
final class ClosureMenuItem: NSMenuItem {
    private let action_: () -> Void

    init(title: String, action: @escaping () -> Void) {
        action_ = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used from a nib") }

    @objc private func run() { action_() }
}
