import CoreGraphics
import Foundation

/// Where the agent orbs sit on a screen.
///
/// An edge, rather than the menu bar or the pointer: a Mac with a notch has no
/// menu bar item at all and the notch panel exists only on the built-in
/// display, and the assistant orb already owns the pointer — two things
/// trailing the cursor is a mistake this project has made once.
///
/// *Which* edge stopped being decided here when `place` became a delegate to
/// `OrbAnchor`; the argument for the one orbs start on is with
/// `OrbAnchor.default`, which is the value that makes it.
public enum OrbDock {
    /// How far apart stacked orbs sit, as a fraction of one orb's height.
    ///
    /// Not private: `OrbAnchor.origin` reuses this so a stack anchored to the
    /// left or off-centre spaces its orbs identically to one on the right at
    /// the middle. Both types live in GooCore, so nothing outside the module
    /// can see it.
    static let spacing: CGFloat = 1.6

    /// The origin of one orb's window.
    ///
    /// - Parameters:
    ///   - index: which orb, from the top of the stack.
    ///   - count: how many there are, so the stack can be centred as a whole
    ///     rather than growing downwards from a fixed first position.
    ///   - inset: the gap from the screen edge.
    ///   - anchor: which edge, and how far along it. Defaults to the right
    ///     edge at the middle — where every orb sat before an anchor could be
    ///     chosen — so nothing moves because this parameter shipped.
    public static func place(
        index: Int, of count: Int, orbSize: CGSize, in screen: CGRect, inset: CGFloat,
        anchor: OrbAnchor = .default
    ) -> CGPoint {
        anchor.origin(
            index: index, of: count, orbSize: orbSize, in: screen, inset: inset)
    }
}
