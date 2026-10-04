import AppKit
import GooCore

/// Puts Goo in the Dock while one of its windows is open. See `DockPresence`.
///
/// Switching to `.regular` also gives Goo a menu bar of its own while it is
/// in front, so a minimal one is installed: an app in the Dock with no Quit
/// under its name, and no Copy and Paste for its text fields, is a broken app.
enum DockIcon {
    private static var presence = DockPresence()
    private static var observers: [String: NSObjectProtocol] = [:]

    /// Call when a window is shown. Watches it close, so callers need not.
    static func opened(_ name: String, window: NSWindow) {
        _ = presence.opened(name)
        installMenuIfNeeded()
        let wasAccessory = NSApp.activationPolicy() != .regular
        if wasAccessory {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)
        // Asked a second time once the policy change has landed. Asked in the
        // same instant, the request was dropped: the window came up with grey
        // traffic lights over the editor the owner was still typing into,
        // and since that app never lost focus nothing ever put it behind
        // (2026-09-27).
        //
        // Once, and only for a window still showing: a window closed in the
        // meantime is not brought back. No later retry either — by then a
        // switch away is the user's, not a race to undo.
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible, !NSApp.isActive else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if !NSApp.isActive {
                    Log.ui.notice("\(name, privacy: .public) shown but Goo not active")
                }
            }
        }
        if observers[name] == nil {
            observers[name] = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in closed(name) }
        }
    }

    /// Call when a window is put away without closing (`orderOut`).
    static func closed(_ name: String) {
        if !presence.closed(name), NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private static func installMenuIfNeeded() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Goo",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        // Every Mac app has it here. `openSettings` is the app delegate's.
        let settings = appMenu.addItem(
            withTitle: "Settings…", action: NSSelectorFromString("openSettings"),
            keyEquivalent: ",")
        settings.target = NSApp.delegate
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Goo", action: #selector(NSApplication.hide(_:)),
                        keyEquivalent: "h")
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All",
                        action: #selector(NSApplication.unhideAllApplications(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Goo", action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)),
                     keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let view = NSMenu(title: "View")
        let fullScreen = view.addItem(
            withTitle: "Enter Full Screen",
            action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewItem.submenu = view
        main.addItem(viewItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)),
                           keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize",
                           action: #selector(NSWindow.performMiniaturize(_:)),
                           keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)),
                           keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front",
                           action: #selector(NSApplication.arrangeInFront(_:)),
                           keyEquivalent: "")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }
}
