// Draws Goo's mark — two drops of goo, one big and one small — at every size,
// from one definition.
//
//     swift Scripts/makelogo.swift Resources/logo
//
// Writes:
//   goo-logo-<px>.png        the app icon, 16–1024, which `Scripts/bundle.sh`
//                            assembles into Goo.icns (the macOS 14–15 icon;
//                            macOS 26 uses the layered Resources/Goo.icon)
//   goo-mark-1024.png        the mark alone, in colour, on transparent
//   goo-mark-template-1024.png  the mark alone in black, for a template image
//                            (menu bar, favicon)
//   goo-logo-sizes.png       a contact sheet of every size on light and dark,
//                            at native pixels, so the small end is judged
//                            honestly
//
// The mark: a big drop and a small one beside it, up and to the right, not
// touching. The big one is Goo; the small one is the part of it that goes out
// into the world — it drifts off to point at things, circles while Goo thinks,
// and comes back. Drawn as Liquid Glass: each drop bends the background
// through it, is tinted blue where it is thick, and carries a bright rim on
// the side facing the light.
//
// The icon sits on Apple's icon grid — an 824-of-1024 continuous-corner body,
// centred, with its shadow inside the margin.

import AppKit
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments.dropFirst()
guard let out = arguments.first else {
    FileHandle.standardError.write(Data("usage: swift Scripts/makelogo.swift <output-folder>\n".utf8))
    exit(1)
}
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

typealias RGB = (Double, Double, Double)
func hex(_ h: UInt32) -> RGB {
    (Double((h >> 16) & 0xFF) / 255, Double((h >> 8) & 0xFF) / 255, Double(h & 0xFF) / 255)
}
func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
    (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
}
func cg(_ c: RGB, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(c.0), green: CGFloat(c.1), blue: CGFloat(c.2), alpha: alpha)
}

/// Blue-black background, so the icon has a colour of its own in a Dock full
/// of grey utilities; the drops in system blue, Apple's own accent.
let bgTop = hex(0x1A2233), bgBottom = hex(0x0A0D16)
let deep = hex(0x0643C9), mid = hex(0x2E8BFF), light = hex(0xB5DCFF)

struct Drop { var x: Double; var y: Double; var r: Double }

/// The two drops, as fractions of the icon body, y running down. Small sizes
/// get bigger drops and a wider gap: at 16 px a one-pixel gap closes and the
/// mark becomes a single lump.
func drops(px: Int) -> [Drop] {
    let angle = -45.0 * .pi / 180
    func pair(_ cx: Double, _ cy: Double, _ big: Double, _ small: Double, _ dist: Double) -> [Drop] {
        [Drop(x: cx, y: cy, r: big),
         Drop(x: cx + cos(angle) * dist, y: cy + sin(angle) * dist, r: small)]
    }
    switch px {
    case ...16: return pair(0.43, 0.57, 0.26, 0.13, 0.47)
    case ...32: return pair(0.44, 0.56, 0.25, 0.12, 0.43)
    default:    return pair(0.46, 0.54, 0.215, 0.088, 0.37)
    }
}

/// Renders the drops into a `side`×`side` bitmap: top-down rows, RGBA.
///
/// Each drop is inflated like a balloon — a dome whose height falls to zero at
/// its edge — and lit from the upper left. The big drop is taller than the
/// small one in proportion to its radius, as real drops are.
///
/// - Parameters:
///   - background: paint the icon's background; off for the mark on transparent.
///   - detail: refraction, rim and caustic; off at 32 px and below, where they
///     turn to noise.
func renderDrops(side: Int, drops: [Drop], background: Bool, detail: Bool) -> CGImage {
    let S = Double(side)
    let bigR = drops.map(\.r).max()! * S
    let heightScale = 0.16 * S
    let L: RGB = { let l = (-0.5, -0.6, 0.62); let n = sqrt(l.0 * l.0 + l.1 * l.1 + l.2 * l.2); return (l.0 / n, l.1 / n, l.2 / n) }()
    let H: RGB = { let h = (L.0, L.1, L.2 + 1); let n = sqrt(h.0 * h.0 + h.1 * h.1 + h.2 * h.2); return (h.0 / n, h.1 / n, h.2 / n) }()

    /// Signed distance to the nearest drop edge, in pixels, positive inside.
    func edge(_ x: Double, _ y: Double) -> Double {
        var best = -Double.infinity
        for d in drops { best = max(best, d.r * S - hypot(x - d.x * S, y - d.y * S)) }
        return best
    }
    /// The dome's height and which drop it belongs to.
    func height(_ x: Double, _ y: Double) -> Double {
        var h = 0.0
        for d in drops {
            let r = d.r * S, q = hypot(x - d.x * S, y - d.y * S) / r
            if q < 1 { h = max(h, sqrt(1 - q * q) * heightScale * (r / bigR)) }
        }
        return h
    }
    func backdrop(_ x: Double, _ y: Double) -> RGB {
        let t = max(0, min(1, y / S))
        var b = mix(bgTop, bgBottom, t)
        // A soft pool of light behind the drops, up and to the left.
        let dx = x / S - 0.42, dy = t - 0.40
        b = mix(b, (min(1, bgTop.0 * 1.9), min(1, bgTop.1 * 1.9), min(1, bgTop.2 * 1.9)),
                exp(-(dx * dx + dy * dy) / 0.09) * 0.7)
        // Faint diagonal bands, so the refraction has something to bend.
        let band = 0.5 + 0.5 * sin((x + y) / S * 9)
        return (b.0 + band * 0.035, b.1 + band * 0.04, b.2 + band * 0.06)
    }

    var px = [UInt8](repeating: 0, count: side * side * 4)
    for y in 0..<side {
        for x in 0..<side {
            let fx = Double(x) + 0.5, fy = Double(y) + 0.5
            let d = edge(fx, fy)
            var col = backdrop(fx, fy)
            var alpha = background ? 1.0 : 0.0
            if background {
                // Contact shadow, down and to the right.
                let ds = edge(fx - 0.02 * S, fy - 0.035 * S)
                col = mix(col, (0, 0, 0.02), min(1, exp(min(0, ds) / (0.05 * S))) * 0.45)
                // A faint blue glow around the drops.
                if d < 0 { col = mix(col, mid, exp(d / (0.06 * S)) * 0.10) }
            }
            let cover = min(1, max(0, 0.5 + d))
            if cover > 0 {
                let hx = (height(fx + 1, fy) - height(fx - 1, fy)) / 2
                let hy = (height(fx, fy + 1) - height(fx, fy - 1)) / 2
                var n: RGB = (-hx, -hy, 1)
                let nl = sqrt(n.0 * n.0 + n.1 * n.1 + n.2 * n.2)
                n = (n.0 / nl, n.1 / nl, n.2 / nl)
                let thick = min(1, height(fx, fy) / heightScale)
                let ndh = max(0, n.0 * H.0 + n.1 * H.1 + n.2 * H.2)
                var g: RGB
                if detail {
                    // The background bent through the drop, lifted and tinted.
                    let ref = backdrop(fx - n.0 * 0.10 * S, fy - n.1 * 0.10 * S)
                    let lifted = (min(1, ref.0 * 1.8 + 0.05), min(1, ref.1 * 1.8 + 0.08), min(1, ref.2 * 1.8 + 0.14))
                    g = mix(lifted, mid, 0.18 + 0.30 * thick)
                    // Light falls through: brighter toward the key light.
                    let across = (fx / S - 0.5) + (fy / S - 0.5)
                    g = mix(g, light, max(0, -across) * 0.35)
                    g = mix(g, deep, max(0, across) * 0.35)
                    // Rim bright where the edge faces the light, and a softer
                    // one opposite, where light leaves the glass.
                    let rimBand = exp(-max(0, d) / (0.028 * S))
                    let key = max(0, -n.0 * 0.7 - n.1 * 0.7), fill = max(0, n.0 * 0.7 + n.1 * 0.7)
                    let rim = rimBand * (0.75 * pow(key, 1.2) + 0.10)
                    let exit = rimBand * fill * 0.7
                    g = (min(1, g.0 + rim + exit * light.0 * 0.6),
                         min(1, g.1 + rim + exit * light.1 * 0.8),
                         min(1, g.2 + rim + exit))
                } else {
                    // Small sizes: flat blue with a lighter top, no fine detail.
                    let diff = max(0, n.0 * L.0 + n.1 * L.1 + n.2 * L.2)
                    g = mix(mix(deep, mid, 0.55), light, pow(diff, 3) * 0.6)
                }
                let sp = pow(ndh, 120) * (detail ? 0.7 : 0.5)
                g = (min(1, g.0 + sp), min(1, g.1 + sp), min(1, g.2 + sp))
                // On transparent there is nothing behind the edge to blend with.
                col = background ? mix(col, g, cover) : g
                alpha = background ? 1 : cover
            }
            let i = (y * side + x) * 4
            // Premultiplied.
            px[i] = UInt8(max(0, min(255, col.0 * alpha * 255)))
            px[i + 1] = UInt8(max(0, min(255, col.1 * alpha * 255)))
            px[i + 2] = UInt8(max(0, min(255, col.2 * alpha * 255)))
            px[i + 3] = UInt8(max(0, min(255, alpha * 255)))
        }
    }
    return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                   bytesPerRow: side * 4, space: sRGB,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil,
                   shouldInterpolate: true, intent: .defaultIntent)!
}

/// Apple's continuous-corner icon shape, as a superellipse. A circular-arc
/// rounded rectangle has visibly different corners beside system icons.
func squircle(_ rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let path = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = rect.midX + a * copysign(pow(abs(c), 2 / n), c)
        let y = rect.midY + b * copysign(pow(abs(s), 2 / n), s)
        i == 0 ? path.move(to: CGPoint(x: x, y: y)) : path.addLine(to: CGPoint(x: x, y: y))
    }
    path.closeSubpath()
    return path
}

func canvas(_ px: Int) -> CGContext {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high
    return ctx
}

/// The app icon at `px` pixels.
func makeIcon(px: Int) -> CGImage {
    let S = CGFloat(px)
    let ctx = canvas(px)
    // The grid: an 824-of-1024 body. At 16 and 32 px the margin would eat a
    // third of the pixels, and macOS draws those sizes in lists and the menu
    // bar rather than beside other icons, so the small end keeps less margin.
    let bodyFraction: CGFloat = px <= 32 ? 0.90 : 824.0 / 1024
    let side = (S * bodyFraction).rounded()
    let body = CGRect(x: ((S - side) / 2).rounded(), y: ((S - side) / 2 + (px > 32 ? S * 0.01 : 0)).rounded(),
                      width: side, height: side)
    let shape = squircle(body)
    if px > 32 {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -S * 0.02), blur: S * 0.04,
                      color: CGColor(gray: 0, alpha: 0.30))
        ctx.addPath(shape)
        ctx.setFillColor(cg(bgBottom))
        ctx.fillPath()
        ctx.restoreGState()
    }
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.draw(renderDrops(side: Int(side), drops: drops(px: px), background: true, detail: px > 32),
             in: body)
    if px >= 64 {
        // A faint top edge, the light the system's own icons carry.
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.10))
        ctx.setLineWidth(S * 0.004)
        ctx.addPath(shape)
        ctx.strokePath()
    }
    ctx.restoreGState()
    return ctx.makeImage()!
}

/// The mark alone, filling its own canvas, for places that are not the Dock.
func makeMark(px: Int, template: Bool) -> CGImage {
    // The small-size geometry (bigger drops, wider gap) for a small glyph,
    // fitted to the canvas by its bounding box with a little margin.
    let base = drops(px: px)
    let minX = base.map { $0.x - $0.r }.min()!, maxX = base.map { $0.x + $0.r }.max()!
    let minY = base.map { $0.y - $0.r }.min()!, maxY = base.map { $0.y + $0.r }.max()!
    let scale = 0.94 / max(maxX - minX, maxY - minY)
    let ox = (minX + maxX) / 2, oy = (minY + maxY) / 2
    let ds = base.map { d in Drop(x: 0.5 + (d.x - ox) * scale, y: 0.5 + (d.y - oy) * scale, r: d.r * scale) }
    if !template {
        return renderDrops(side: px, drops: ds, background: false, detail: true)
    }
    let ctx = canvas(px)
    let S = CGFloat(px)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    for d in ds {
        let r = CGFloat(d.r) * S
        let cx = CGFloat(d.x) * S, cy = S - CGFloat(d.y) * S
        ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }
    return ctx.makeImage()!
}

func write(_ image: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: out).appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

let sizes = [1024, 512, 256, 128, 64, 32, 16]
var icons: [Int: CGImage] = [:]
for px in sizes {
    icons[px] = makeIcon(px: px)
    write(icons[px]!, "goo-logo-\(px).png")
}
write(makeMark(px: 1024, template: false), "goo-mark-1024.png")
write(makeMark(px: 1024, template: true), "goo-mark-template-1024.png")

// Contact sheet: every size at native pixels, on a light and a dark matte.
do {
    let W = 1080, H = 640
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(cg(hex(0xECECEE))); ctx.fill(CGRect(x: 0, y: H / 2, width: W, height: H / 2))
    ctx.setFillColor(cg(hex(0x1E1E20))); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H / 2))
    for y in [H / 2 + 24, 24] {
        var x: CGFloat = 32
        for px in [256, 128, 64, 32, 16] {
            let f = CGFloat(px)
            ctx.draw(icons[px]!, in: CGRect(x: x, y: CGFloat(y) + (256 - f) / 2, width: f, height: f))
            x += f + 40
        }
        // The template glyph at menu bar size, 16 pt at 1x and 2x.
        for px in [16, 32] {
            let mark = makeMark(px: px, template: true)
            let f = CGFloat(px)
            ctx.saveGState()
            ctx.clip(to: CGRect(x: x, y: CGFloat(y) + 120, width: f, height: f), mask: mark)
            ctx.setFillColor(y == 24 ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: x, y: CGFloat(y) + 120, width: f, height: f))
            ctx.restoreGState()
            x += f + 24
        }
    }
    write(ctx.makeImage()!, "goo-logo-sizes.png")
}
print("wrote \(sizes.count) icon sizes, two marks and a contact sheet to \(out)")
