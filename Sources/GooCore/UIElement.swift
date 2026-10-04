import Foundation

/// One actionable thing on screen, in global screen coordinates.
public struct UIElement: Equatable, Sendable {
    public let role: String
    public let label: String
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    /// Whether the label came from an accessible name — a title, a description,
    /// a tooltip — rather than from the element's own contents.
    ///
    /// The difference decides whether something outside the known control roles
    /// is worth listing. A group named "Open command palette" is a button by
    /// any useful definition; a paragraph whose label is the paragraph is not.
    public let isNamed: Bool

    public init(
        role: String, label: String, x: Double, y: Double,
        width: Double, height: Double, isNamed: Bool = true
    ) {
        self.role = role
        self.label = label
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.isNamed = isNamed
    }

    /// The point the overlay would indicate for this element.
    public var center: (x: Double, y: Double) {
        (x + width / 2, y + height / 2)
    }
}

/// A rectangle in screen points, top-left origin.
public struct Bounds: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var area: Double { width * height }

    public func intersects(_ other: Bounds) -> Bool {
        x < other.x + other.width && other.x < x + width
            && y < other.y + other.height && other.y < y + height
    }
}

public enum UIElementList {
    /// Roles worth showing the model. Static text and decoration are dropped so
    /// the list stays inside a sentence or two of tokens.
    public static let actionableRoles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXMenuItem", "AXMenuButton",
        "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox",
        "AXSlider", "AXTabGroup", "AXToolbar", "AXSearchField", "AXCell",
        "AXDisclosureTriangle", "AXIncrementor", "AXSegmentedControl",
    ]

    /// Roles that are worth listing but not worth crowding out anything else.
    ///
    /// A cell is a control in a sidebar and noise in a grid. Opening a GitHub
    /// profile puts a contribution graph on screen, and its three hundred and
    /// sixty-five squares are all AXCell with a label — "No contributions on
    /// May 3rd" — so a plain cap filled entirely with them and the navigation
    /// the user might actually be asked to click never made the list at all.
    ///
    /// Rather than exclude them, which would lose real table rows, they are
    /// filled in after everything else and capped separately.
    public static let secondaryRoles: Set<String> = ["AXCell", "AXStaticText"]

    /// Labels that name the kind of thing rather than the thing.
    public static let genericLabels: Set<String> = [
        "cell", "row", "group", "image", "button", "text", "item", "link",
        "list", "table", "column", "web area", "untitled", "unknown", "none",
    ]

    /// How many second-tier elements to carry. Enough for a short list; too few
    /// to bury a toolbar.
    public static let secondaryLimit = 12

    /// Roles that are only a control when something has given them a name.
    ///
    /// Anything built out of web technology — Electron, Chromium, an embedded
    /// view — presents its buttons as generic groups and images, because that
    /// is what a div is. Obsidian's entire sidebar arrives this way: the only
    /// AXButtons in the window are the three traffic lights, and every control
    /// the user can actually press is an AXGroup with its name in
    /// AXDescription. Judging those on their role alone leaves Goo with nothing
    /// to point at in a large share of the applications people use.
    ///
    /// The name is what makes them safe to admit. An unnamed group is layout —
    /// there are thirty of them in a single window — and a named one is
    /// something a person was meant to find.
    public static let namedRoles: Set<String> = ["AXGroup", "AXImage", "AXWebArea"]

    /// Drops unnamed, offscreen, and degenerate elements, then caps the count so
    /// a busy window cannot blow up the prompt.
    /// - Parameter window: the frame of the window these came from. Elements
    ///   scrolled out of it are dropped from this list — the accessibility tree
    ///   keeps reporting a position for a row that has scrolled above the top
    ///   of its list, and pointing at one puts the marker somewhere the user
    ///   cannot see. `outOfView` collects them instead, so Goo can still say
    ///   the thing exists and is further down.
    public static func prune(
        _ elements: [UIElement], limit: Int = 60, window: Bounds? = nil
    ) -> [UIElement] {
        var seen = Set<String>()
        var kept: [UIElement] = []
        var secondaries = 0

        // Things worth pointing at first, then the filler. Ordering the work
        // rather than the output: the list keeps the order the tree was walked
        // in, which is roughly reading order and is what makes it legible.
        let ordered = elements.filter { !secondaryRoles.contains($0.role) }
            + elements.filter { secondaryRoles.contains($0.role) }

        for element in ordered {
            if secondaryRoles.contains(element.role) {
                guard secondaries < secondaryLimit else { continue }
            }
            let admissible = actionableRoles.contains(element.role)
                || (namedRoles.contains(element.role) && element.isNamed)
            guard admissible else { continue }
            let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else { continue }

            // A label that is only the name of the kind of thing it is tells
            // nobody anything. Web views produce these in quantity — a table of
            // cells each helpfully labelled "cell" — and they spend the cap
            // while being impossible to refer to or point at.
            guard !genericLabels.contains(label.lowercased()) else { continue }
            guard element.width >= 4, element.height >= 4 else { continue }

            // A web view names its outermost group after the window, so the
            // list opens with a "control" the size of the screen whose centre
            // is the middle of the document. Pointing there is worse than not
            // pointing: it looks deliberate and it is nowhere.
            if let window {
                if element.width * element.height > window.area * 0.7 { continue }
                let frame = Bounds(x: element.x, y: element.y,
                                   width: element.width, height: element.height)
                guard frame.intersects(window) else { continue }
            }

            // A named group almost always wraps a named image at the same spot.
            // Both of them are the button. Rounding the position to the nearest
            // few points collapses the pair without merging two real controls,
            // which are never this close together and named the same.
            let key = "\(label.lowercased())|\(Int(element.x / 8))|\(Int(element.y / 8))"
            guard seen.insert(key).inserted else { continue }
            if secondaryRoles.contains(element.role) { secondaries += 1 }
            kept.append(element)
            if kept.count == limit { break }
        }
        return kept
    }

    /// The ones that are real but not on screen.
    ///
    /// Dropping them outright was half a fix. A control scrolled out of view
    /// must not be pointed at, but it is still the answer to "where is the
    /// export button" — and Goo saying nothing about it leaves the user
    /// scrolling blind, or worse, told it is not there.
    ///
    /// They come back with no size, which is the same shape a closed menu item
    /// has: nameable, not placeable. Everything downstream already refuses to
    /// put a marker on something with no size.
    public static func outOfView(_ elements: [UIElement], window: Bounds) -> [UIElement] {
        var seen = Set<String>()
        return elements.compactMap { element in
            let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard actionableRoles.contains(element.role) || namedRoles.contains(element.role),
                  !label.isEmpty, !genericLabels.contains(label.lowercased()),
                  element.width >= 4, element.height >= 4,
                  seen.insert(label.lowercased()).inserted
            else { return nil }
            let frame = Bounds(x: element.x, y: element.y,
                               width: element.width, height: element.height)
            guard !frame.intersects(window) else { return nil }
            return UIElement(
                role: element.role, label: label,
                x: element.x, y: element.y, width: 0, height: 0,
                isNamed: element.isNamed)
        }
    }

    /// Whether the accessibility tree is missing the part the user is working
    /// in, and the pixels are the only thing that can see it.
    ///
    /// This used to be a count: fewer than four elements meant blind. That is
    /// the wrong question in exactly the application this is most useful in. A
    /// video editor hands over eight toolbar buttons and a timeline the tree
    /// cannot see at all — eight is not fewer than four, so Goo considered
    /// itself well informed and never looked at the picture, while the user
    /// dragged clips around underneath it. The same holds for an image editor,
    /// a browser showing a canvas, a game, a PDF.
    ///
    /// Coverage asks the question that was meant: how much of this window is
    /// accounted for. A handful of controls around the edge of a large empty
    /// middle is a canvas, whatever the count says.
    ///
    /// - Parameter windowArea: zero when unknown, which falls back to counting.
    public static func isThin(_ elements: [UIElement], windowArea: Double) -> Bool {
        guard windowArea > 0 else { return elements.count < 4 }
        let covered = elements.reduce(0) { $0 + $1.width * $1.height }
        return covered / windowArea < 0.15
    }

    /// Renders the list compactly. One line per element beats JSON here: it is
    /// fewer tokens and the model reads it just as reliably.
    ///
    /// - Parameter frame: the picture the model is being shown. Positions are
    ///   given in the picture's own pixels when one is supplied, so that the
    ///   list and the image agree with each other. Told that a button is at
    ///   460,340 while looking at a picture where it is plainly at 220,220, a
    ///   model has to decide which to believe, and half the time it believes
    ///   its eyes.
    public static func render(_ elements: [UIElement], in frame: CaptureFrame? = nil) -> String {
        elements.map { element in
            let (cx, cy) = element.center
            let (x, y) = frame?.toPicture(x: cx, y: cy) ?? (cx, cy)
            return "\(element.role.dropFirst(2)) \"\(element.label)\" at \(Int(x)),\(Int(y))"
        }.joined(separator: "\n")
    }
}

/// Turning a menu item's key equivalent into something sayable.
///
/// Menus carry their shortcuts in the accessibility tree, and Goo was throwing
/// them away. Reading them out is often better than pointing: "Export is
/// command shift E" is faster to act on than a marker, it works when the menu
/// is closed, and unlike a marker the user still has it tomorrow. It is the
/// difference between being shown where something is and being taught where it
/// is.
public enum KeyEquivalent {
    /// Modifier bits as the accessibility API reports them. Command is the
    /// absent one: the bit means *no* command, because a menu shortcut has it
    /// unless it says otherwise.
    private static let shift = 1
    private static let option = 2
    private static let control = 4
    private static let noCommand = 8

    /// The modifier symbols, as they appear in a menu.
    public static let symbols: Set<Character> = ["\u{2318}", "\u{2325}", "\u{2303}", "\u{21E7}"]

    /// Whether an answer told the user to press something.
    ///
    /// This matters to guidance, not to speech. Goo decides whether to keep
    /// watching by asking whether the answer handed over an action, and it used
    /// to judge that entirely on whether a marker was placed. Then Goo learned
    /// to prefer shortcuts, and "press command E" became an answer with nothing
    /// to point at — a silent answer, by the old reckoning, two of which in a
    /// row mean the task is over. Which would have stopped Goo following along
    /// through exactly the instructions it now gives most readily.
    public static func appears(in text: String) -> Bool {
        text.contains { symbols.contains($0) }
    }

    /// - Parameters:
    ///   - character: the key, as the menu reports it.
    ///   - modifiers: the bitmask, or nil when there is no shortcut.
    /// - Returns: something like "⌘⇧E", or nil when there is nothing to say.
    public static func describe(character: String?, modifiers: Int?) -> String? {
        guard let character, !character.isEmpty, let modifiers else { return nil }
        var symbols = ""
        if modifiers & control != 0 { symbols += "⌃" }
        if modifiers & option != 0 { symbols += "⌥" }
        if modifiers & shift != 0 { symbols += "⇧" }
        if modifiers & noCommand == 0 { symbols += "⌘" }
        guard !symbols.isEmpty else { return nil }
        return symbols + character.uppercased()
    }
}
