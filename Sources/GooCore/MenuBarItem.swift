import Foundation

/// Whether Goo needs a menu bar item, given which displays have a notch.
///
/// Where the notch is the only screen, the notch panel is the whole interface
/// and a second copy of it in the menu bar is clutter. Anywhere else there is
/// a screen with a menu bar and no notch — a monitor, or a docked laptop with
/// the lid shut — and somebody working there cannot see the panel at all.
/// macOS gives every display a menu bar, so the item reaches them there.
///
/// Decided on every display change, not once at launch: once at launch meant a
/// laptop launched with its lid open and then docked shut had no panel and no
/// item — no interface at all but the chord.
public enum MenuBarItem {
    public static func wanted(displaysHaveNotch: [Bool]) -> Bool {
        displaysHaveNotch.contains(false) || displaysHaveNotch.isEmpty
    }
}
