import CoreGraphics
import Foundation

/// Which edge a stack of agent orbs lives on, and how far along it.
///
/// `OrbDock.place` computed `screen.maxX - inset`: the right edge was not a
/// preference, it was arithmetic, and somebody whose work lives at the right
/// of their screen had no answer but to move the window. Kept here and pure
/// so that snapping, clamping and the shape of the stored value can be
/// checked without a screen to check them on.
public struct OrbAnchor: Equatable {
    public enum Edge: String, Equatable {
        case left, right
    }

    public let edge: Edge
    /// How far up the edge, from 0 at the bottom to 1 at the top.
    public let fraction: CGFloat

    public init(edge: Edge, fraction: CGFloat) {
        self.edge = edge
        self.fraction = min(max(fraction, 0), 1)
    }

    /// Where orbs have always been, so nothing moves because this shipped.
    ///
    /// An edge rather than the menu bar, because a Mac with a notch has no
    /// menu bar item at all and the notch panel exists only on the built-in
    /// display — see `OrbDock`, which is where docking to an edge is argued.
    /// The right one, at the middle, because that is the exact spot
    /// `OrbDock.place` computed when it was arithmetic rather than a
    /// preference, and nobody should have their orbs move because this became
    /// choosable.
    ///
    /// This is also what answers for a display with nothing stored against it
    /// and for a stored value that cannot be read, so it is the placement most
    /// people will ever see.
    public static let `default` = OrbAnchor(edge: .right, fraction: 0.5)

    /// The edge a drop belongs to, and how far along it the drop was.
    ///
    /// Clamped rather than refused: a drag can end past the edge of the
    /// screen, and an orb nobody can see is the same as no orb — the rule
    /// `OrbDock` already applies to a stack taller than its screen.
    public static func nearest(to point: CGPoint, in screen: CGRect) -> OrbAnchor {
        let edge: Edge = (point.x - screen.minX) < (screen.maxX - point.x) ? .left : .right
        let travel = screen.height
        let fraction = travel > 0 ? (point.y - screen.minY) / travel : 0.5
        return OrbAnchor(edge: edge, fraction: fraction)
    }

    /// The origin of one orb's window, as `OrbDock.place` computed it.
    public func origin(
        index: Int, of count: Int, orbSize: CGSize, in screen: CGRect, inset: CGFloat
    ) -> CGPoint {
        let x: CGFloat
        switch edge {
        case .right: x = screen.maxX - inset - orbSize.width
        case .left: x = screen.minX + inset
        }
        let step = orbSize.height * OrbDock.spacing
        let stackHeight = step * CGFloat(max(count - 1, 0)) + orbSize.height
        // The fraction names the middle of the stack, so a stack grows evenly
        // around where it was put rather than hanging below it.
        let centre = screen.minY + screen.height * fraction
        let top = centre + stackHeight / 2 - orbSize.height
        let y = top - step * CGFloat(index)
        let lowest = screen.minY
        let highest = screen.maxY - orbSize.height
        return CGPoint(x: x, y: min(max(y, lowest), highest))
    }

    /// `right:0.5`, for `UserDefaults`.
    ///
    /// Trailing zeros trimmed: `%.4f` alone writes `0.25` as `0.2500`, which
    /// round-trips fine but is not what anybody would call a written-down
    /// `0.25`.
    public var storedValue: String {
        var fixed = String(format: "%.4f", fraction)
        while fixed.hasSuffix("0") { fixed.removeLast() }
        if fixed.hasSuffix(".") { fixed.removeLast() }
        return "\(edge.rawValue):\(fixed)"
    }

    /// Nil for anything that is not an anchor. A value written by hand or
    /// left by an older version must not put orbs where nobody can find them.
    public init?(stored: String) {
        let parts = stored.split(separator: ":")
        guard parts.count == 2,
              let edge = Edge(rawValue: String(parts[0])),
              let fraction = Double(parts[1])
        else { return nil }
        self.init(edge: edge, fraction: CGFloat(fraction))
    }
}
