import CoreGraphics

/// The target an agent orb is dropped on to put it away.
///
/// A drag already moves an orb to another edge, so putting one away by drag
/// needs somewhere that is plainly not an edge: centred, a little above the
/// bottom of the screen the orb is on, where the Dock-style "drag it off"
/// habit already points. It is only on screen while an orb is being carried.
///
/// Before this the only way to take a finished orb down was to open its panel
/// and close it again, and a running one could only be stopped from inside
/// its panel.
public enum OrbDismissZone {
    public static let size = CGSize(width: 180, height: 52)
    /// Gap between the target and the bottom of the visible frame.
    static let lift: CGFloat = 72
    /// How far outside the drawn target a drop still counts.
    static let slop: CGFloat = 16

    /// Where the target is drawn, in the same coordinates as `screen`.
    ///
    /// - Parameter screen: the visible frame of the display the orb is on.
    public static func frame(in screen: CGRect) -> CGRect {
        CGRect(
            x: screen.midX - size.width / 2,
            y: screen.minY + lift,
            width: size.width, height: size.height)
    }

    /// Whether letting go at `point` puts the orb away.
    public static func contains(_ point: CGPoint, in screen: CGRect) -> Bool {
        frame(in: screen).insetBy(dx: -slop, dy: -slop).contains(point)
    }

    /// What the target says. A running agent dropped here is stopped, and
    /// that is said before the hand lets go rather than discovered after.
    public static func label(running: Bool) -> String {
        running ? "Stop and dismiss" : "Dismiss"
    }
}
