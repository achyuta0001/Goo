import AppKit
import ApplicationServices
import GooCore

/// Reads the buttons, fields, and menu items of the app the user is in.
///
/// A screenshot tells the model what things look like; this tells it where they
/// actually are, which is what makes pointing land on the right pixel instead of
/// an estimate.
enum AXScanner {
    /// How long to wait for another application to answer a question about its
    /// own interface.
    ///
    /// Every accessibility call is a synchronous round trip into the target
    /// process, and the default timeout is around six seconds. So an
    /// application that has stopped responding — a beachballing editor, a web
    /// view stuck on something — takes Goo's main thread down with it: the
    /// notch stops animating, the orb freezes mid-wave, and the hotkey does
    /// nothing, all because somebody else's app is busy.
    ///
    /// A second is far longer than a healthy application needs and short enough
    /// that a sick one costs a noticeable pause rather than a hang. A timed-out
    /// read returns nothing, which Goo already handles: it is the same as a
    /// window with nothing readable in it.
    private static let messagingTimeout: Float = 1.0

    /// An application element that will not wait forever.
    private static func application(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        return element
    }

    /// Elements of the focused window, in screen coordinates with the origin at
    /// the top left of the primary display.
    static func focusedWindowElements(limit: Int = 60) -> [UIElement] {
        scanFocusedWindow(limit: limit).visible
    }

    /// Controls that are real but scrolled out of sight, named so Goo can say
    /// where to scroll. They come back with no size, so nothing will try to put
    /// a marker on one.
    static func offscreenElements(limit: Int = 40) -> [UIElement] {
        scanFocusedWindow(limit: limit).offscreen
    }

    /// Walks the focused window once and splits what it finds.
    ///
    /// Both halves come from the same tree, and walking it twice doubled the
    /// most expensive thing Goo does before it can ask anything — around fifty
    /// milliseconds of round trips into another process, on every single turn,
    /// for a second copy of an answer already in hand.
    static func scanFocusedWindow(
        limit: Int = 60
    ) -> (visible: [UIElement], offscreen: [UIElement]) {
        guard AXIsProcessTrusted(), !frontmostIsPrivate else { return ([], []) }
        guard let app = NSWorkspace.shared.frontmostApplication else { return ([], []) }
        let appElement = application(app.processIdentifier)

        guard let window = copy(appElement, kAXFocusedWindowAttribute) ?? mainWindow(appElement)
        else { return ([], []) }

        var collected: [UIElement] = []
        let startedWalk = CFAbsoluteTimeGetCurrent()
        walk(window, depth: 0, into: &collected, budget: limit * 12)
        let walkTook = CFAbsoluteTimeGetCurrent() - startedWalk
        // Whether the walk finished or ran out of time. A tree of round trips
        // into another process is the most expensive thing Goo does before it
        // can ask anything, and a walk that stops early stops depth-first —
        // it does not sample the window, it keeps the first branch and drops
        // the rest. Which of those happened was never written down.
        Log.ui.notice("""
            ax walked found=\(collected.count, privacy: .public) \
            in=\(Int(walkTook * 1000), privacy: .public)ms \
            ranOut=\(walkTook >= walkBudget, privacy: .public)
            """)

        let bounds = frame(of: window).map {
            Bounds(x: $0.origin.x, y: $0.origin.y, width: $0.width, height: $0.height)
        }
        let visible = UIElementList.prune(collected, limit: limit, window: bounds)
        guard let bounds else { return (visible, []) }
        return (visible, Array(UIElementList.outOfView(collected, window: bounds).prefix(40)))
    }


    /// Presses a control the user has already been shown.
    ///
    /// Deliberately narrow. It takes the element Goo last pointed at, which
    /// means the user has seen the marker sitting on it and heard it named, and
    /// it only runs when they have asked in so many words. Nothing here decides
    /// on its own that something ought to be clicked.
    ///
    /// - Returns: whether the press was accepted. Plenty of controls will not
    ///   take one — a great many things are only clickable by their pixels —
    ///   and saying so is better than pretending it worked.
    @discardableResult
    static func press(labelled label: String) -> Bool {
        guard AXIsProcessTrusted(), !frontmostIsPrivate, let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return false }
        let appElement = application(app.processIdentifier)
        guard let window = copy(appElement, kAXFocusedWindowAttribute) ?? mainWindow(appElement)
        else { return false }
        guard let target = find(labelled: label, from: window, depth: 0) else { return false }
        return AXUIElementPerformAction(target, kAXPressAction as CFString) == .success
    }

    private static func find(
        labelled label: String, from element: AXUIElement, depth: Int,
        deadline: CFAbsoluteTime = CFAbsoluteTimeGetCurrent() + walkBudget
    ) -> AXUIElement? {
        guard depth < maxDepth, CFAbsoluteTimeGetCurrent() < deadline else { return nil }
        if let snapshot = snapshot(of: element) {
            let name = snapshot.title ?? snapshot.description
                ?? snapshot.specificRoleDescription ?? snapshot.help
            if let name, name.caseInsensitiveCompare(label) == .orderedSame {
                return element
            }
        }
        for child in copyArray(element, kAXChildrenAttribute) ?? [] {
            if let found = find(
                labelled: label, from: child, depth: depth + 1, deadline: deadline) {
                return found
            }
        }
        return nil
    }

    /// The menu bar of the frontmost application, and whatever menu is open.
    ///
    /// Nothing in the window tree reaches these, so until now Goo could not
    /// point at a menu at all — and "File, then Export" is the most ordinary
    /// instruction there is on this system. Walking two levels is enough: the
    /// titles along the bar, and the items of a menu once it has been pulled
    /// down. Goo tells the user to open the menu, the screen changes, the next
    /// look finds the items, and the walkthrough carries on into it.
    ///
    /// Menus live above and outside the focused window, so their positions are
    /// not inside the picture the model is shown. That is fine: the model is
    /// asked for the label, and the label is what puts the marker in the right
    /// place.
    /// - Parameters:
    ///   - perMenu: how many items to take from each menu. A flat overall cap
    ///     is spent entirely on the application menu — thirty entries of About,
    ///     Services and Hide Others — and never reaches File or Edit, which are
    ///     the ones anybody is ever walked towards.
    static func menuElements(limit: Int = 90, perMenu: Int = 10) -> [UIElement] {
        guard AXIsProcessTrusted(), !frontmostIsPrivate,
              let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return [] }
        let appElement = application(app.processIdentifier)
        guard let bar = copy(appElement, kAXMenuBarAttribute),
              let titles = copyArray(bar, kAXChildrenAttribute) else { return [] }

        // Menus are shallow, but they are still another process answering, and
        // the same clock keeps a slow one from holding the turn up.
        let deadline = CFAbsoluteTimeGetCurrent() + walkBudget
        var found: [UIElement] = []
        for title in titles {
            guard found.count < limit, CFAbsoluteTimeGetCurrent() < deadline else { break }
            guard let name = string(title, kAXTitleAttribute), !name.isEmpty,
                  let rect = frame(of: title) else { continue }
            // The Apple menu is never what someone is being walked towards, and
            // it is the first line of every list if left in.
            guard name != "Apple" else { continue }
            found.append(UIElement(
                role: "AXMenuBarItem", label: name,
                x: rect.origin.x, y: rect.origin.y,
                width: rect.width, height: rect.height))

            // An open menu is the only one whose items have real positions; a
            // closed one reports everything at zero.
            guard let menus = copyArray(title, kAXChildrenAttribute) else { continue }
            var taken = 0
            for menu in menus {
                guard let items = copyArray(menu, kAXChildrenAttribute) else { continue }
                for item in items where found.count < limit && taken < perMenu {
                    guard let label = string(item, kAXTitleAttribute), !label.isEmpty
                    else { continue }
                    // A closed menu reports its items at zero size. The zero
                    // frame is what stops a marker being placed on one.
                    // The shortcut, when it has one. Saying it is often better
                    // than pointing: it works with the menu closed, it is
                    // faster to act on, and the user still has it tomorrow.
                    let shortcut = KeyEquivalent.describe(
                        character: string(item, "AXMenuItemCmdChar"),
                        modifiers: integer(item, "AXMenuItemCmdModifiers"))
                    // An item in a closed menu cannot be pointed at, so a
                    // shortcut is the only thing it has to offer. Without one
                    // it is a line of prompt on every single turn that can
                    // never be acted on.
                    let itemRect = frame(of: item) ?? .zero
                    guard shortcut != nil || itemRect.width > 4 else { continue }
                    let named = shortcut.map { "\(label)  \($0)" } ?? label
                    taken += 1
                    found.append(UIElement(
                        role: "AXMenuItem", label: "\(name) > \(named)",
                        x: itemRect.origin.x, y: itemRect.origin.y,
                        width: itemRect.width, height: itemRect.height))
                }
            }
        }
        return found
    }

    /// The application's other windows, by title.
    ///
    /// Goo sees one window: the focused one, which is what the picture shows
    /// and what the element list describes. So a user asking "where did my
    /// other document go" was asking something Goo had no way to answer, and a
    /// model looking at one window will cheerfully invent a reason it cannot
    /// find a thing that is simply somewhere else.
    ///
    /// Titles alone, because that is all that can be said about a window Goo is
    /// not looking at — and it is enough to say "that is in your other window"
    /// and point at the Window menu.
    static func otherWindowTitles(limit: Int = 6) -> [String] {
        guard AXIsProcessTrusted(), !frontmostIsPrivate,
              let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return [] }
        let appElement = application(app.processIdentifier)
        guard let windows = copyArray(appElement, kAXWindowsAttribute) else { return [] }

        let focused = copy(appElement, kAXFocusedWindowAttribute).flatMap {
            string($0, kAXTitleAttribute)
        }
        var titles: [String] = []
        for window in windows where titles.count < limit {
            guard let title = string(window, kAXTitleAttribute), !title.isEmpty,
                  title != focused, !titles.contains(title) else { continue }
            titles.append(title)
        }
        return titles
    }

    /// The focused window's area in square points, or zero when there is none.
    /// Used to tell a window Goo can read from one it mostly cannot.
    static func focusedWindowArea() -> Double {
        guard AXIsProcessTrusted(), !frontmostIsPrivate, let app = NSWorkspace.shared.frontmostApplication
        else { return 0 }
        let appElement = application(app.processIdentifier)
        guard let window = copy(appElement, kAXFocusedWindowAttribute) ?? mainWindow(appElement),
              let rect = frame(of: window) else { return 0 }
        return rect.width * rect.height
    }

    /// The focused window's frame in screen points, top-left origin, or nil
    /// when there is none or it cannot be read. How tall "a page" is.
    static func focusedWindowFrame() -> CGRect? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication
        else { return nil }
        let appElement = application(app.processIdentifier)
        guard let window = copy(appElement, kAXFocusedWindowAttribute) ?? mainWindow(appElement)
        else { return nil }
        return frame(of: window)
    }

    /// True when Goo's own windows are in front, which is not the user making
    /// progress on their task.
    static var frontmostIsGoo: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// The name of the frontmost app, for grounding the model's answer.
    static var frontmostAppName: String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown app"
    }

    /// Whether the app in front is one the user marked private. Its controls,
    /// menus and window titles are not read — the title is often the very
    /// thing being protected. See `PrivateApps`.
    static var frontmostIsPrivate: Bool {
        PrivateApps.contains(
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            in: Settings.shared.privateApps)
    }

    /// The title of the focused window, when it has one. Nil for a private app.
    static var focusedWindowTitle: String? {
        guard AXIsProcessTrusted(), !frontmostIsPrivate,
              let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let appElement = application(app.processIdentifier)
        guard let window = copy(appElement, kAXFocusedWindowAttribute) else { return nil }
        return string(window, kAXTitleAttribute)
    }

    // MARK: - Tree walk

    /// Depth-first, with a hard budget: a document-heavy window can hold tens of
    /// thousands of elements and the walk is on the path to answering.
    /// How long the walk may spend before giving up on the rest of the tree.
    ///
    /// The element budget bounds the wrong thing. Cost here is round trips into
    /// another process, not elements — a window of four hundred shallow nodes
    /// is quick and one of forty slow ones is not, and Finder's tree already
    /// takes ninety milliseconds where Obsidian's takes fifty. A clock is the
    /// only honest bound, and a partial list is a fair answer: it is ordered
    /// roughly by reading order, so what survives is the top of the window,
    /// which is where the controls people are sent to mostly live.
    private static let walkBudget: TimeInterval = 0.15

    /// How deep the walk goes.
    ///
    /// Twelve, until 2026-09-21, and it was ample for everything it had ever
    /// been measured against: a native window puts its controls three to six
    /// levels down. A window built out of web technology does not. Measured
    /// against the Claude desktop app, whose focused window holds 303 nodes:
    ///
    ///     depth < 12 reaches 23 of 303 nodes, 4 of 38 named
    ///     AXButton "New"        depth 15
    ///     AXButton "Artifacts"  depth 16
    ///     AXButton "Projects"   depth 17
    ///     AXButton "Idle …"     depth 19
    ///
    /// So every control a person can press was below the floor, and the four
    /// that were not are the traffic lights. Goo reported `0 controls Goo can
    /// point at` in VS Code and three in Claude, the model was handed no list,
    /// and its marks — written off the picture alone, with no extents to copy
    /// from a list that never arrived — had nothing to snap to. Every one of
    /// them degraded to a point, so bars and boxes never appeared in an
    /// Electron application at all. That is what this number cost.
    ///
    /// The limit that matters is `walkBudget`, which is a real one: each level
    /// is a round trip into another process. Depth was a second guard doing a
    /// job the clock already does, and doing it by excluding an entire class
    /// of application.
    private static let maxDepth = 24

    private static func walk(
        _ element: AXUIElement, depth: Int, into result: inout [UIElement], budget: Int,
        deadline: CFAbsoluteTime = CFAbsoluteTimeGetCurrent() + walkBudget
    ) {
        // CFAbsoluteTimeGetCurrent rather than Date: this runs once per element
        // of a tree that can hold hundreds, and a Double comparison is the
        // cheapest way to ask what time it is.
        guard depth < maxDepth, result.count < budget,
              CFAbsoluteTimeGetCurrent() < deadline else { return }

        if let snapshot = snapshot(of: element), let frame = snapshot.frame {
            let role = snapshot.role
            // The accessible name, in the order the platform means it to be
            // read. AXHelp is the tooltip, which is where an icon button with
            // no visible text usually keeps the only words it has.
            let name = snapshot.title
                ?? snapshot.description
                ?? snapshot.specificRoleDescription
                ?? snapshot.help
            result.append(
                UIElement(
                    role: role,
                    label: name ?? snapshot.value ?? "",
                    x: frame.origin.x, y: frame.origin.y,
                    width: frame.width, height: frame.height,
                    isNamed: name != nil))
        }

        guard let children = copyArray(element, kAXChildrenAttribute) else { return }
        for child in children {
            walk(child, depth: depth + 1, into: &result, budget: budget, deadline: deadline)
        }
    }

    /// Everything the walk needs about one element, in a single round trip.
    ///
    /// Each accessibility read is an IPC call into the owning application, and
    /// the walk was making eight of them per element — role, title, description,
    /// help, role description, value, position, size — which is where nearly
    /// all of its fifty milliseconds went. Asking for them together turns eight
    /// crossings into one.
    private struct Snapshot {
        let role: String
        let title: String?
        let description: String?
        let help: String?
        let roleDescription: String?
        let value: String?
        let frame: CGRect?

        /// The role description, when it says more than the role already did.
        /// "Full screen button" is worth having; "group" is not.
        var specificRoleDescription: String? {
            guard let roleDescription else { return nil }
            let generic: Set<String> = [
                "group", "image", "web area", "button", "unknown", "text", "static text",
            ]
            return generic.contains(roleDescription.lowercased()) ? nil : roleDescription
        }
    }

    private static let snapshotAttributes = [
        kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
        kAXHelpAttribute, kAXRoleDescriptionAttribute, kAXValueAttribute,
        kAXPositionAttribute, kAXSizeAttribute,
    ] as CFArray

    private static func snapshot(of element: AXUIElement) -> Snapshot? {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(
            element, snapshotAttributes,
            AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
            let values = raw as? [CFTypeRef], values.count == 8
        else { return nil }

        // An attribute the element does not have comes back as an AXValue
        // wrapping an error rather than as a gap, so every read has to be
        // checked before it is believed.
        func text(_ index: Int) -> String? {
            guard let string = values[index] as? String, !string.isEmpty else { return nil }
            return string
        }
        func axValue(_ index: Int) -> AXValue? {
            let value = values[index]
            guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
            let candidate = value as! AXValue
            return AXValueGetType(candidate) == .axError ? nil : candidate
        }

        guard let role = text(0) else { return nil }

        var frame: CGRect?
        if let position = axValue(6), let size = axValue(7) {
            var point = CGPoint.zero
            var extent = CGSize.zero
            if AXValueGetValue(position, .cgPoint, &point),
               AXValueGetValue(size, .cgSize, &extent) {
                frame = CGRect(origin: point, size: extent)
            }
        }

        return Snapshot(
            role: role, title: text(1), description: text(2), help: text(3),
            roleDescription: text(4), value: text(5), frame: frame)
    }

    private static func integer(_ element: AXUIElement, _ attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.intValue
    }

    private static func mainWindow(_ app: AXUIElement) -> AXUIElement? {
        copy(app, kAXMainWindowAttribute) ?? copyArray(app, kAXWindowsAttribute)?.first
    }

    // MARK: - Attribute helpers

    private static func copy(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private static func copyArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let array = value as? [AXUIElement]
        else { return nil }
        return array
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Long values are document text, not a control's name.
            return trimmed.isEmpty || trimmed.count > 80 ? nil : trimmed
        }
        // A checkbox or slider reports a number, not a string. Ticking one is a
        // real change and used to be invisible here.
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    /// A description of what currently has keyboard focus, and what is in it.
    ///
    /// Typing into a field the user is already inside changes nothing about the
    /// window's structure, so this is the only signal that catches it.
    static func focusedElementState() -> String {
        guard AXIsProcessTrusted(), !frontmostIsPrivate else { return "" }
        let system = AXUIElementCreateSystemWide()
        guard let focused = copy(system, kAXFocusedUIElementAttribute) else { return "" }

        let role = string(focused, kAXRoleAttribute) ?? "?"
        let value = rawValue(focused, kAXValueAttribute) ?? ""
        let selection = rawValue(focused, kAXSelectedTextAttribute) ?? ""
        let insertion = rawValue(focused, kAXInsertionPointLineNumberAttribute) ?? ""
        // The text itself is not wanted, only whether it changed.
        return "\(role)/\(value.hashValue)/\(selection.hashValue)/\(insertion)"
    }

    /// Any attribute as a string, without the length limit used for labels.
    private static func rawValue(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
        else { return nil }
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXPositionAttribute as CFString, &positionValue) == .success,
            AXUIElementCopyAttributeValue(
                element, kAXSizeAttribute as CFString, &sizeValue) == .success
        else { return nil }

        var point = CGPoint.zero
        var size = CGSize.zero
        guard let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID(),
              AXValueGetValue(positionValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        else { return nil }

        return CGRect(origin: point, size: size)
    }
}
