import AppKit
import GooCore

/// The hands for `InstantCommand`: a scroll, a key chord, an app brought
/// forward. Every decision about whether to do one of these is made in
/// `GooCore` and tested there; this file only posts the events.
///
/// Posting to the HID tap needs the Accessibility grant Goo already holds for
/// reading controls, the same as `Dictation` pressing ⌘V.
enum InstantActions {
    /// Scrolls whatever is under the pointer, without moving it.
    ///
    /// Down is positive here and negative to Quartz, whose wheel counts up.
    /// Synthetic wheel events are not flipped by natural scrolling, so this is
    /// the same on every Mac. It is sent in steps of a notch, because some
    /// views ignore one enormous delta and scroll a line.
    @discardableResult
    static func scroll(points: Int) -> Bool {
        guard points != 0 else { return true }
        let location = CGEvent(source: nil)?.location
        let step = ScrollAmount.notchPoints
        var left = abs(points)
        var posted = false
        while left > 0 {
            let size = min(step, left)
            left -= size
            let wheel = Int32(points > 0 ? -size : size)
            guard let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel,
                wheelCount: 1, wheel1: wheel, wheel2: 0, wheel3: 0)
            else { return posted }
            if let location { event.location = location }
            event.post(tap: .cghidEventTap)
            posted = true
        }
        return posted
    }

    /// Presses a chord, down and up.
    @discardableResult
    static func press(_ chord: KeyChord) -> Bool {
        guard let code = chord.keyCode,
              let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
        else { return false }
        var flags = CGEventFlags()
        for modifier in chord.modifiers {
            switch modifier {
            case .command: flags.insert(.maskCommand)
            case .shift: flags.insert(.maskShift)
            case .option: flags.insert(.maskAlternate)
            case .control: flags.insert(.maskControl)
            case .function: flags.insert(.maskSecondaryFn)
            }
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    /// How tall a page is: the window in front, or the screen under the
    /// pointer when no window can be read.
    static func viewportHeight() -> Double {
        if let frame = AXScanner.focusedWindowFrame(), frame.height > 100 {
            // The title bar and toolbar do not scroll. A rough allowance is
            // better than none: a page that overshoots loses lines.
            return Double(frame.height) - 80
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        return Double(screen?.visibleFrame.height ?? 800)
    }

    /// The installed or running app a spoken name means, or nil when none
    /// does — in which case the sentence was not a command after all.
    static func application(named spoken: String) -> URL? {
        var byName: [String: URL] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let name = app.localizedName, let url = app.bundleURL { byName[name] = url }
        }
        let fm = FileManager.default
        let folders = [
            "/Applications", "/Applications/Utilities", "/System/Applications",
            "/System/Applications/Utilities", NSHomeDirectory() + "/Applications",
        ]
        for folder in folders {
            for item in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where item.hasSuffix(".app") {
                let name = String(item.dropLast(4))
                if byName[name] == nil {
                    byName[name] = URL(fileURLWithPath: folder).appendingPathComponent(item)
                }
            }
        }
        if byName["Finder"] == nil {
            byName["Finder"] = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        }
        // Goo opening itself is the Goo window, which has its own way in.
        byName[Bundle.main.bundleURL.deletingPathExtension().lastPathComponent] = nil
        guard let name = AppNameMatch.best(spoken, among: Array(byName.keys)) else { return nil }
        return byName[name]
    }

    /// Opens an app, or brings it forward if it is already running.
    static func open(_ url: URL, completion: @escaping (Bool) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            DispatchQueue.main.async { completion(app != nil && error == nil) }
        }
    }
}
