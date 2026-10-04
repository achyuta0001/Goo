import AppKit
import GooCore
import IOKit.pwr_mgt

/// What is in front of the pointer orb: whether the frontmost app is private,
/// and whether it is showing something full-screen. The inputs to
/// `OrbPresence`, which decides what to do with them.
///
/// Cached. Both answers are read when the frontmost app or the space changes,
/// and again at most every half second while somebody asks — never per frame,
/// because the full-screen check is a walk of the window list. The list is read
/// for owner, layer and bounds only, which the window server gives without
/// Screen Recording permission; no window title is ever looked at.
final class FrontmostWatcher {
    private(set) var privateFrontmost = false
    private(set) var fullScreenFrontmost = false
    /// Slides or a meeting in front. See `PresentingApps`.
    private(set) var presentingFrontmost = false

    /// Called when either answer changes.
    var onChange: (() -> Void)?

    private var readAt: TimeInterval = 0
    private static let maxAge: TimeInterval = 0.5

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(self, selector: #selector(changed), name: name, object: nil)
        }
        refresh()
    }

    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }

    @objc private func changed() { refresh() }

    /// Reads again unless the last read is under half a second old.
    func refreshIfStale() {
        if ProcessInfo.processInfo.systemUptime - readAt >= Self.maxAge { refresh() }
    }

    func refresh() {
        readAt = ProcessInfo.processInfo.systemUptime
        let front = NSWorkspace.shared.frontmostApplication
        let isPrivate = PrivateApps.contains(front?.bundleIdentifier,
                                             in: Settings.shared.privateApps)
        // Full screen and keeping the display awake: a video or a slideshow.
        // Full screen alone is also somebody coding.
        let isFullScreen = front.map {
            Self.showsFullScreen(pid: $0.processIdentifier)
                && Self.keepsDisplayAwake(pid: $0.processIdentifier)
        } ?? false
        let isPresenting = PresentingApps.contains(front?.bundleIdentifier,
                                                   in: Settings.shared.presentingApps)
        guard isPrivate != privateFrontmost || isFullScreen != fullScreenFrontmost
                || isPresenting != presentingFrontmost else { return }
        privateFrontmost = isPrivate
        fullScreenFrontmost = isFullScreen
        presentingFrontmost = isPresenting
        onChange?()
    }

    /// Whether `pid`, or a helper working for it, holds a power assertion
    /// that keeps the screen on. Read from the power manager, which needs no
    /// permission.
    private static func keepsDisplayAwake(pid: pid_t) -> Bool {
        var list: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess,
              let byProcess = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return false }
        let assertions = byProcess.flatMap { holder, entries in
            entries.filter {
                DisplayAwake.displayTypes.contains($0["AssertType"] as? String ?? "")
            }.map { entry in
                DisplayAwake.Assertion(
                    holderPID: holder.int32Value,
                    onBehalfOfPID: (entry["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value,
                    parentPID: parent(of: holder.int32Value),
                    type: entry["AssertType"] as? String ?? "")
            }
        }
        return DisplayAwake.held(by: pid, in: assertions)
    }

    private static func parent(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// Whether `pid` is showing something full-screen: its focused window is
    /// in a native full-screen space, or it has a borderless window the size
    /// of the display the pointer is on, as video players and slideshows use.
    private static func showsFullScreen(pid: pid_t) -> Bool {
        nativeFullScreen(pid: pid) || coversScreen(pid: pid)
    }

    /// The focused window's own answer, through Accessibility, which Goo
    /// already holds. Bounds cannot say this on a notched display: a native
    /// full-screen window is laid out below the notch, 32 points down, and a
    /// maximised window below the menu bar is 33 — too close to tell apart.
    private static func nativeFullScreen(pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString,
                                            &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID()
        else { return false }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, "AXFullScreen" as CFString,
                                            &value) == .success
        else { return false }
        return (value as? Bool) ?? false
    }

    /// A window the size of the whole screen, notch and menu bar included:
    /// the borderless kind, which is not a full-screen space and so has no
    /// `AXFullScreen` to read.
    private static func coversScreen(pid: pid_t) -> Bool {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
                ?? NSScreen.main,
              let primary = NSScreen.screens.first,
              let info = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                  as? [[String: Any]]
        else { return false }

        let samples: [FullScreenWindows.Sample] = info.compactMap { entry in
            guard let owner = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let dictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary)
            else { return nil }
            return .init(ownerPID: owner, layer: layer, bounds: bounds)
        }
        // Cocoa frames have their origin at the bottom left of the primary
        // display; the window list's at the top left.
        let frame = screen.frame
        let flipped = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY,
                             width: frame.width, height: frame.height)
        return FullScreenWindows.covers(flipped, by: pid, in: samples)
    }
}
