import AppKit
import GooCore

/// The layers that make drops of goo look wet: what `OrbView` and
/// `PointerDotView` lay over the halo.
///
/// Back to front, all inside one container so the pointing drop can be
/// stretched by transforming it:
///
/// - the body, one flat fill of the whole outline in the drop's own colour —
///   it is all the bridge between two drops gets;
/// - a gel for each drop, a radial gradient from light at the upper left to
///   deep at the lower right, clipped to that drop's outline. Its mask is a
///   small shape layer, cheap at this size; the gradient itself is the GPU's;
/// - the faint caustic, the rim of light, and the glint, each one shape layer
///   with every drop's piece in one path. Nothing here is per-pixel work, and
///   nothing is drawn but paths rebuilt from the rig: `GooShape.texture`.
///
/// `paint` draws the same thing into a `CGContext` from the same geometry, so
/// the `--orbsnap` harness shows what these layers show.
final class GooSurface {
    let container = CALayer()
    /// The flat fill; also what an unshaded frame would show.
    let body = CAShapeLayer()
    private let gels: [CAGradientLayer]
    private let masks: [CAShapeLayer]
    private let caustics = CAShapeLayer()
    private let rims = CAShapeLayer()
    private let glints = CAShapeLayer()
    private let size: CGSize

    /// - Parameter slots: how many drops there can be.
    init(size: CGSize, slots: Int) {
        self.size = size
        var gels: [CAGradientLayer] = [], masks: [CAShapeLayer] = []
        for _ in 0..<slots {
            let gel = CAGradientLayer()
            gel.type = .radial
            gel.locations = [0, NSNumber(value: Double(GooShades.bodyStop)), 1]
            let mask = CAShapeLayer()
            mask.fillColor = NSColor.black.cgColor
            gel.mask = mask
            gels.append(gel)
            masks.append(mask)
        }
        self.gels = gels
        self.masks = masks

        for layer in [caustics, rims, glints] { layer.strokeColor = nil }
        let stack: [CALayer] = [body] + gels + [caustics, rims, glints]
        for layer in stack {
            layer.bounds = CGRect(origin: .zero, size: size)
            layer.position = CGPoint(x: size.width / 2, y: size.height / 2)
            container.addSublayer(layer)
        }
        for mask in masks {
            mask.bounds = CGRect(origin: .zero, size: size)
            mask.position = CGPoint(x: size.width / 2, y: size.height / 2)
        }
        container.bounds = CGRect(origin: .zero, size: size)
        container.position = CGPoint(x: size.width / 2, y: size.height / 2)
        glints.fillColor = GooShades.glint.cgColor(alpha: GooShades.glintAlpha)
    }

    /// The colours, from the drop's flat colour. Animates between states along
    /// with the rest, as the flat fill did.
    func setShades(_ shades: GooShades) {
        body.fillColor = shades.body.cgColor()
        let ramp = [shades.light.cgColor(), shades.body.cgColor(), shades.deep.cgColor()]
        for gel in gels { gel.colors = ramp }
        rims.fillColor = shades.rim.cgColor(alpha: GooShades.rimAlpha)
        caustics.fillColor = shades.caustic.cgColor(alpha: GooShades.causticAlpha)
    }

    /// Lays everything out for `shape`. Wants implicit actions off: it runs
    /// every frame.
    func update(_ shape: GooShape, path: CGPath) {
        body.path = path
        let texture = shape.texture
        for (k, gel) in gels.enumerated() {
            guard k < texture.gels.count, texture.gels[k].radius > 0 else {
                masks[k].path = nil
                continue
            }
            let g = texture.gels[k]
            masks[k].path = g.outline
            // A radial gradient's end point is its radius, in the layer's
            // unit square, y up on macOS.
            gel.startPoint = CGPoint(x: g.focus.x / size.width, y: g.focus.y / size.height)
            gel.endPoint = CGPoint(x: (g.focus.x + g.radius) / size.width,
                                   y: (g.focus.y + g.radius) / size.height)
        }
        glints.path = texture.glints
        rims.path = texture.rims
        caustics.path = texture.caustics
    }

    /// The same, drawn into `context`: the gels clipped to each drop, then the
    /// caustic, the rim and the glint, exactly as the layers stack them.
    static func paint(_ shape: GooShape, shades: GooShades, in context: CGContext) {
        let texture = shape.texture
        context.saveGState()
        context.addPath(shape.path)
        context.setFillColor(shades.body.cgColor())
        context.fillPath()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let gradient = CGGradient(
            colorsSpace: space,
            colors: [shades.light.cgColor(), shades.body.cgColor(), shades.deep.cgColor()] as CFArray,
            locations: [0, GooShades.bodyStop, 1])!
        for gel in texture.gels where gel.radius > 0 {
            context.saveGState()
            context.addPath(gel.outline)
            context.clip()
            context.drawRadialGradient(
                gradient, startCenter: gel.focus, startRadius: 0,
                endCenter: gel.focus, endRadius: gel.radius,
                options: [.drawsAfterEndLocation])
            context.restoreGState()
        }
        context.setFillColor(shades.caustic.cgColor(alpha: GooShades.causticAlpha))
        context.addPath(texture.caustics)
        context.fillPath()
        context.setFillColor(shades.rim.cgColor(alpha: GooShades.rimAlpha))
        context.addPath(texture.rims)
        context.fillPath()
        context.setFillColor(GooShades.glint.cgColor(alpha: GooShades.glintAlpha))
        context.addPath(texture.glints)
        context.fillPath()
        context.restoreGState()
    }
}
