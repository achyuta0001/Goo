import CoreGraphics
import Foundation

/// Goo's drops as geometry: circles, and the smooth neck that pulls between two
/// of them when they are close.
///
/// The icon (`Scripts/makelogo.swift`) is two drops — a big one and a small one
/// up and to the right, not touching. The orb and the glyphs draw the same two,
/// and what the orb *does* is move them: a drop that reaches for the other, a
/// bridge that forms and lets go. A separate path per drop would leave that to
/// two fills that overlap; here the whole thing is one outline, so a merge is
/// one shape and the seat under it outlines the union rather than each part.
///
/// Pure arithmetic on a handful of circles, rebuilt every frame at the
/// display's rate: no per-pixel work, no metaball field. The neck is the
/// standard two-circle connector — a cubic either side, pinched toward the axis
/// between the centres — which is exact to look at for two circles and costs
/// four points.
///
/// The surface can also be alive: with `wobble` above zero each drop's outline
/// carries a slow ripple (see `outlineRadius`), sampled as a closed smooth
/// curve. At zero the drops are the exact circles they always were.
public struct GooShape: Equatable {
    public struct Drop: Equatable {
        public var centre: CGPoint
        public var radius: CGFloat

        public init(centre: CGPoint, radius: CGFloat) {
            self.centre = centre
            self.radius = radius
        }

        public init(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            self.init(centre: CGPoint(x: x, y: y), radius: radius)
        }
    }

    public var drops: [Drop]
    /// How far past touching a bridge still forms, as a multiple of the
    /// smaller drop's radius. Short: a neck that reaches far reads as a stalk,
    /// and the icon's own gap has to stay a gap.
    public var reach: CGFloat
    /// How far the surface ripples, as a fraction of each drop's own radius:
    /// the outline never strays further than this from the circle. Zero keeps
    /// plain circles.
    public var wobble: CGFloat
    /// Seconds on the ripple's clock; its phases drift with it.
    public var time: Double

    public init(drops: [Drop], reach: CGFloat = GooShape.defaultReach,
                wobble: CGFloat = 0, time: Double = 0) {
        self.drops = drops
        self.reach = reach
        self.wobble = wobble
        self.time = time
    }

    /// The icon's drops, as fractions of its body. The big drop's radius, the
    /// small one's, and the distance between their centres.
    public static let bigRadius: CGFloat = 0.215
    public static let smallRadius: CGFloat = 0.088
    public static let pairDistance: CGFloat = 0.37
    /// Where the small drop sits round the big one, in radians from three
    /// o'clock in a y-up space: up and to the right. The icon says −45° because
    /// its y runs down.
    public static let pairAngle: CGFloat = .pi / 4

    /// Just under the icon's gap (0.76 of the small drop's radius), so the
    /// icon's pose has no bridge and anything closer than it does. Goo is
    /// viscous: the neck holds a little further than it used to (0.55) before
    /// it lets go, but still short of a stalk.
    public static let defaultReach: CGFloat = 0.7

    /// The icon: big drop at the origin, small one at `pairAngle`.
    public static var icon: GooShape {
        GooShape(drops: [
            Drop(0, 0, bigRadius),
            Drop(cos(pairAngle) * pairDistance, sin(pairAngle) * pairDistance, smallRadius),
        ])
    }

    /// The neck between two drops: four points on their edges and the control
    /// points that pull between them.
    public struct Bridge: Equatable {
        public var from: [CGPoint]
        public var handles: [CGPoint]
        /// 1 when they touch, falling to 0 as they part. The neck thins to
        /// nothing on the way, so it lets go rather than snapping off.
        public var strength: CGFloat
    }

    /// Below this a drop is not drawn: a radius still shrinking to nothing
    /// would otherwise leave a speck.
    public static let vanishingRadius: CGFloat = 0.0005

    /// The neck between `a` and `b`, or nil if they are too far apart for one
    /// or one lies inside the other.
    public static func bridge(_ a: Drop, _ b: Drop, reach: CGFloat = defaultReach) -> Bridge? {
        let r1 = a.radius, r2 = b.radius
        guard r1 > vanishingRadius, r2 > vanishingRadius else { return nil }
        let dx = b.centre.x - a.centre.x, dy = b.centre.y - a.centre.y
        let d = hypot(dx, dy)
        guard d > abs(r1 - r2) + 0.0001 else { return nil }

        let gap = d - (r1 + r2)
        let range = reach * min(r1, r2)
        guard gap < range else { return nil }
        // Full strength on touching, easing to nothing at the edge of the reach.
        let near = gap <= 0 ? 1 : 1 - gap / range
        let strength = near * near * (3 - 2 * near)
        let v = 0.58 * strength

        func clamped(_ x: CGFloat) -> CGFloat { min(1, max(-1, x)) }
        let overlaps = d < r1 + r2
        let u1 = overlaps ? acos(clamped((r1 * r1 + d * d - r2 * r2) / (2 * r1 * d))) : 0
        let u2 = overlaps ? acos(clamped((r2 * r2 + d * d - r1 * r1) / (2 * r2 * d))) : 0
        let axis = atan2(dy, dx)
        let spread = acos(clamped((r1 - r2) / d))

        let a1a = axis + u1 + (spread - u1) * v
        let a1b = axis - u1 - (spread - u1) * v
        let a2a = axis + .pi - u2 - (.pi - u2 - spread) * v
        let a2b = axis - .pi + u2 + (.pi - u2 - spread) * v
        func point(_ c: CGPoint, _ r: CGFloat, _ angle: CGFloat) -> CGPoint {
            CGPoint(x: c.x + r * cos(angle), y: c.y + r * sin(angle))
        }
        let p1a = point(a.centre, r1, a1a), p1b = point(a.centre, r1, a1b)
        let p2a = point(b.centre, r2, a2a), p2b = point(b.centre, r2, a2b)

        // How hard the neck pulls: capped by how far apart the edges are, and
        // by how close the centres are, so a merge does not bulge.
        let total = r1 + r2
        var pull = min(v * 2.8, hypot(p1a.x - p2a.x, p1a.y - p2a.y) / total)
        pull *= min(1, d * 2 / total)
        func handle(_ r: CGFloat, _ angle: CGFloat) -> CGPoint {
            CGPoint(x: r * pull * cos(angle), y: r * pull * sin(angle))
        }
        let half = CGFloat.pi / 2
        return Bridge(
            from: [p1a, p1b, p2a, p2b],
            handles: [handle(r1, a1a - half), handle(r1, a1b + half),
                      handle(r2, a2a + half), handle(r2, a2b - half)],
            strength: strength)
    }

    /// Every neck the drops make, one per close pair.
    public var bridges: [Bridge] { necks.map(\.neck) }

    private var necks: [(i: Int, j: Int, neck: Bridge)] {
        var out: [(Int, Int, Bridge)] = []
        for i in drops.indices {
            for j in drops.indices where j > i {
                if let neck = Self.bridge(drops[i], drops[j], reach: reach) { out.append((i, j, neck)) }
            }
        }
        return out
    }

    /// The ripple: three low harmonics of the angle round the drop, each with
    /// its own phase drifting at its own slow speed, weighted to sum to one so
    /// the outline never strays from the circle by more than `wobble` of the
    /// radius. Each drop's phases are offset from its neighbour's, so two drops
    /// do not breathe in step.
    private static let harmonics: [(order: Double, weight: Double, speed: Double, phase: Double)] = [
        (2, 0.5, 0.9, 0.0), (3, 0.3, -1.3, 1.7), (4, 0.2, 1.9, 4.1),
    ]

    /// How far drop `i`'s outline is from its centre in direction `angle`.
    public func outlineRadius(_ i: Int, at angle: CGFloat) -> CGFloat {
        let r = drops[i].radius
        guard wobble > 0 else { return r }
        var ripple = 0.0
        for h in Self.harmonics {
            ripple += h.weight * sin(h.order * Double(angle) + h.phase + h.speed * time + Double(i) * 2.1)
        }
        return r * (1 + wobble * CGFloat(ripple))
    }

    /// How many samples make a wobbling outline: enough that the smooth curve
    /// through them is a circle to the eye at any size the orb draws.
    private static let samples = 40

    /// One drop's own outline, counter-clockwise from three o'clock: the arc
    /// when it is still, otherwise a closed Catmull-Rom curve through
    /// `outlineRadius`.
    public func outline(_ i: Int) -> CGPath {
        let drop = drops[i]
        let path = CGMutablePath()
        guard drop.radius > Self.vanishingRadius else { return path }
        guard wobble > 0 else {
            // Started explicitly: after a closed subpath the current point is
            // still its start, and an arc would join a line to it.
            path.move(to: CGPoint(x: drop.centre.x + drop.radius, y: drop.centre.y))
            path.addArc(center: drop.centre, radius: drop.radius, startAngle: 0,
                        endAngle: 2 * .pi, clockwise: false)
            path.closeSubpath()
            return path
        }
        let n = Self.samples
        let points: [CGPoint] = (0..<n).map { k in
            let angle = 2 * CGFloat.pi * CGFloat(k) / CGFloat(n)
            let r = outlineRadius(i, at: angle)
            return CGPoint(x: drop.centre.x + r * cos(angle), y: drop.centre.y + r * sin(angle))
        }
        path.move(to: points[0])
        for k in 0..<n {
            let p0 = points[(k + n - 1) % n], p1 = points[k]
            let p2 = points[(k + 1) % n], p3 = points[(k + 2) % n]
            path.addCurve(
                to: p2,
                control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        path.closeSubpath()
        return path
    }

    /// The outline of all of it, to fill.
    ///
    /// Every piece runs the same way round, so where circles and necks
    /// overlap the non-zero fill unions them rather than cutting holes.
    public var path: CGPath {
        let path = CGMutablePath()
        for i in drops.indices where drops[i].radius > Self.vanishingRadius {
            path.addPath(outline(i))
        }
        for (i, j, neck) in necks {
            // A neck leaves the circle; a rippling drop is not the circle, so
            // its ends are slid along the radius to the outline, or the join
            // would show a step.
            func onOutline(_ p: CGPoint, _ k: Int) -> CGPoint {
                guard wobble > 0 else { return p }
                let c = drops[k].centre
                let scale = outlineRadius(k, at: atan2(p.y - c.y, p.x - c.x)) / drops[k].radius
                return CGPoint(x: c.x + (p.x - c.x) * scale, y: c.y + (p.y - c.y) * scale)
            }
            let p1a = onOutline(neck.from[0], i), p1b = onOutline(neck.from[1], i)
            let p2a = onOutline(neck.from[2], j), p2b = onOutline(neck.from[3], j)
            let h1a = neck.handles[0], h1b = neck.handles[1]
            let h2a = neck.handles[2], h2b = neck.handles[3]
            func plus(_ p: CGPoint, _ h: CGPoint) -> CGPoint { CGPoint(x: p.x + h.x, y: p.y + h.y) }
            path.move(to: p1b)
            path.addCurve(to: p2b, control1: plus(p1b, h1b), control2: plus(p2b, h2b))
            path.addLine(to: p2a)
            path.addCurve(to: p1a, control1: plus(p2a, h2a), control2: plus(p1a, h1a))
            path.closeSubpath()
        }
        return path
    }
}
