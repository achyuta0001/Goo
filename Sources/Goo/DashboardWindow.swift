import AppKit
import SwiftUI

/// Holds the dashboard window so it survives being closed and reopened.
final class DashboardWindowController {
    private var window: NSWindow?
    private let model: DashboardModel
    private let startingSection: DashboardView.Section

    init(model: DashboardModel,
         startingAt startingSection: DashboardView.Section = .conversation) {
        self.model = model
        self.startingSection = startingSection
    }

    /// What the window is drawing, for a harness that wants a picture of it
    /// without asking for Screen Recording.
    var view: NSView? { window?.contentView }

    private var resignObserver: NSObjectProtocol?

    /// Puts the window behind every other app's windows the moment Goo stops
    /// being the active app.
    ///
    /// `level = .normal` alone wasn't enough. Switching apps only covers this
    /// window if the other app raises its own windows over it, and that
    /// doesn't reliably happen: with Stage Manager on, a window opened from
    /// the notch while the editor was in front joined the editor's stage and
    /// stayed on top of it, grey traffic lights and all, while the owner kept
    /// typing into the editor underneath (2026-09-28). Coming back to Goo by
    /// Dock, ⌘-Tab or the notch raises it again as usual.
    private func sendBehindOnSwitch(_ window: NSWindow) {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak window] _ in
            // Checked again here: `queue: .main` delivers later, and a quick
            // switch away and back must not bury the window just returned to.
            // Left alone while a folder picker, a confirmation or any sheet
            // is up, so the window it belongs to isn't stranded behind others.
            guard let window, !NSApp.isActive, window.isVisible, !window.isMiniaturized,
                  !window.styleMask.contains(.fullScreen),
                  window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            window.orderBack(nil)
            Log.ui.notice("dashboard sent behind: Goo no longer active")
        }
    }

    func show() {
        if let window {
            DockIcon.opened("dashboard", window: window)
            window.makeKeyAndOrderFront(nil)
            Log.ui.notice("dashboard raised frame=\(Log.frame(window.frame), privacy: .public)")
            return
        }

        let hosting = NSHostingController(
            rootView: DashboardView(model: model, startingAt: startingSection))
        // Lets the view's `.toolbar`, `.searchable` and `.navigationTitle`
        // reach the window, which is what gives it a real unified toolbar
        // (and the sidebar its full-height glass on macOS 26).
        hosting.sceneBridgingOptions = [.toolbars, .title]
        // The window, not SwiftUI, owns its size. Left to the hosting
        // controller the window resized itself to fit each section as it was
        // picked, which no ordinary Mac window does.
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = "Goo"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        // Small enough to sit beside the app being asked about. The sidebar
        // collapses and rows drop their thumbnails as it narrows.
        window.contentMinSize = NSSize(width: 480, height: 360)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        // An ordinary window stays where it was put when another app is
        // clicked. It used to hide on deactivate, which read as the window
        // vanishing whenever the user looked away (owner, 2026-09-27).
        window.hidesOnDeactivate = false
        // And never above other apps' windows: switching away puts it behind
        // them. Only the agent panel floats (owner, 2026-09-27).
        window.level = .normal
        // Where the user left it, the next time it opens — even after a quit.
        window.setContentSize(NSSize(width: 960, height: 600))
        window.center()
        window.setFrameAutosaveName("GooDashboard")
        self.window = window
        sendBehindOnSwitch(window)

        DockIcon.opened("dashboard", window: window)
        window.makeKeyAndOrderFront(nil)
        Log.ui.notice("dashboard opened frame=\(Log.frame(window.frame), privacy: .public)")
    }
}
