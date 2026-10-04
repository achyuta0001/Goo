import CoreGraphics
import Foundation

// What makes the drops look like liquid rather than a flat disc: the shades
// they are filled with, the geometry of their highlights, and the one bit of
// motion that is not an arrangement (`DropMotion`).
//
// The app icon (`Scripts/makelogo.swift`) draws its two drops as glossy liquid
// glass. The orb is thirteen points across, so it cannot carry the icon's
// refraction, but it can carry the four things the eye reads as "wet": a
// gradient from light at the upper left to deep at the lower right, a small
// crisp glint in the upper left, a thin rim of light exiting at the lower
// right, and a faint caustic just inside the bottom edge. All of it is
// arithmetic on the rig — the same numbers `OrbView`, `PointerDotView` and the
// `--orbsnap` harness paint from, so what the harness shows is what the app
// draws.

/// The shades one drop is painted in, derived from the colour it would have
/// been as a flat disc: the orb's blue when lit, the label greys when not, an
/// agent's own tint for an agent. Lit and unlit go through the same
/// derivation, so an idle orb is mercury and a live one is a blue drop, not a
/// grey disc beside a shaded one.
public struct GooShades: Equatable {
    public struct RGB: Equatable {
        public var r: CGFloat, g: CGFloat, b: CGFloat
        public init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
            self.r = r
            self.g = g
            self.b = b
        }

        func mixed(with other: RGB, _ t: CGFloat) -> RGB {
            RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
        }

        public func cgColor(alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        }
    }

    /// The upper left, where the light comes in.
    public var light: RGB
    /// The body: the colour the drop would be flat.
    public var body: RGB
    /// The lower right, away from the light.
    public var deep: RGB
    /// The thin edge of light exiting at the lower right.
    public var rim: RGB
    /// The faint caustic under the drop.
    public var caustic: RGB

    public static let white = RGB(1, 1, 1)
    public static let black = RGB(0, 0, 0)

    public init(body: RGB) {
        self.body = body
        light = body.mixed(with: Self.white, 0.5)
        deep = body.mixed(with: Self.black, 0.4)
        rim = body.mixed(with: Self.white, 0.8)
        caustic = body.mixed(with: Self.white, 0.6)
    }

    /// From a colour in any space, or nil if it will not convert.
    public init?(body colour: CGColor) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = colour.converted(to: space, intent: .defaultIntent, options: nil),
              let comps = c.components, comps.count >= 3 else { return nil }
        self.init(body: RGB(comps[0], comps[1], comps[2]))
    }

    /// The glint is white whatever the drop's colour: it is the light itself.
    public static let glint = RGB(1, 1, 1)
    public static let glintAlpha: CGFloat = 0.92
    public static let rimAlpha: CGFloat = 0.6
    public static let causticAlpha: CGFloat = 0.22
    /// Where the body colour sits between light and deep on the gradient.
    public static let bodyStop: CGFloat = 0.42
}

/// The highlights of a `GooShape`, as paths to fill.
///
/// Light comes from the upper left, in the y-up space every path here is in.
public struct GooTexture {
    /// The gel gradient of one drop: a radial from `focus`, light at its
    /// centre to deep at `radius`, to be clipped to `outline`.
    public struct Gel {
        public var outline: CGPath
        public var focus: CGPoint
        public var radius: CGFloat
    }

    /// One per drop of the shape, in order; a drop too small to draw has an
    /// empty outline and no radius.
    public var gels: [Gel]
    /// A small crisp glint on each drop's upper left. The bridge has none of
    /// its own.
    public var glints: CGPath
    /// The thin brighter edge inside each drop's lower right.
    public var rims: CGPath
    /// The faint crescent just inside each drop's bottom edge.
    public var caustics: CGPath

    /// Upper left, in radians from three o'clock.
    public static let lightAngle: CGFloat = 3 * .pi / 4
}

extension GooShape {
    /// The drops' highlights, for the outline as it is now (wobble and all).
    public var texture: GooTexture {
        let glints = CGMutablePath(), rims = CGMutablePath(), caustics = CGMutablePath()
        var gels: [GooTexture.Gel] = []
        let toward = GooTexture.lightAngle
        for i in drops.indices {
            let drop = drops[i]
            let r = drop.radius
            guard r > Self.vanishingRadius else {
                gels.append(.init(outline: CGMutablePath(), focus: drop.centre, radius: 0))
                continue
            }
            gels.append(.init(
                outline: outline(i),
                focus: CGPoint(x: drop.centre.x - r * 0.32, y: drop.centre.y + r * 0.34),
                radius: r * 1.45))

            // The glint: a short ellipse lying along the edge it sits near,
            // between the centre and the rim.
            let at = CGPoint(x: drop.centre.x + cos(toward) * r * 0.52,
                             y: drop.centre.y + sin(toward) * r * 0.52)
            var lay = CGAffineTransform(translationX: at.x, y: at.y)
            lay = lay.rotated(by: toward - .pi / 2)
            glints.addPath(CGPath(ellipseIn: CGRect(x: -r * 0.3, y: -r * 0.17,
                                                    width: r * 0.6, height: r * 0.34),
                                  transform: nil), transform: lay)

            // The rim and the caustic are crescents: an arc of the outline
            // and a second, pulled inward by a width that swells in the middle
            // of the arc and tapers to nothing at both ends.
            func crescent(into path: CGMutablePath, from: CGFloat, to: CGFloat,
                          inset: CGFloat, width: CGFloat) {
                let steps = 14
                var outer: [CGPoint] = [], inner: [CGPoint] = []
                for k in 0...steps {
                    let t = CGFloat(k) / CGFloat(steps)
                    let angle = from + (to - from) * t
                    let env = pow(sin(.pi * t), 0.8)
                    let edge = outlineRadius(i, at: angle) - r * inset
                    let d = CGPoint(x: cos(angle), y: sin(angle))
                    outer.append(CGPoint(x: drop.centre.x + d.x * edge, y: drop.centre.y + d.y * edge))
                    let inside = edge - r * width * env
                    inner.append(CGPoint(x: drop.centre.x + d.x * inside, y: drop.centre.y + d.y * inside))
                }
                path.move(to: outer[0])
                for p in outer.dropFirst() { path.addLine(to: p) }
                for p in inner.reversed() { path.addLine(to: p) }
                path.closeSubpath()
            }
            let degrees = CGFloat.pi / 180
            crescent(into: rims, from: -108 * degrees, to: 2 * degrees, inset: 0.02, width: 0.19)
            crescent(into: caustics, from: -150 * degrees, to: -50 * degrees, inset: 0.13, width: 0.17)
        }
        return GooTexture(gels: gels, glints: glints, rims: rims, caustics: caustics)
    }
}

/// The liquid parts of the pointing drop's flight. The rest of what makes the
/// orb liquid is in `GooShape` (the ripple) and `OrbChoreography` (the jiggle).
public enum DropMotion {
    /// The most a flying drop stretches: a quarter longer along its flight,
    /// and correspondingly slimmer across, so it keeps its area.
    public static let maxStretch: CGFloat = 0.25
    /// Points a second at which it reaches that.
    public static let fullStretchSpeed: Double = 2600

    /// How much a drop moving `speed` points a second is stretched along its
    /// flight, 0 to `maxStretch`. Zero while resting, and always zero when
    /// motion is off (Reduce Motion).
    public static func stretch(speed: Double, moves: Bool) -> CGFloat {
        guard moves, speed.isFinite, speed > 0 else { return 0 }
        return maxStretch * CGFloat(min(1, speed / fullStretchSpeed))
    }

    /// Stretches by `stretch` along `angle` and slims across, about the
    /// origin: a circle through it is an ellipse of the same area.
    public static func transform(angle: CGFloat, stretch: CGFloat) -> CGAffineTransform {
        let along = 1 + stretch
        return CGAffineTransform(rotationAngle: -angle)
            .concatenating(CGAffineTransform(scaleX: along, y: 1 / along))
            .concatenating(CGAffineTransform(rotationAngle: angle))
    }
}
