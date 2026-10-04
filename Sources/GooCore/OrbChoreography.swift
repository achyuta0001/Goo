import CoreGraphics
import Foundation

/// How big the two drops are and how far apart, as fractions of the mark.
public struct OrbProportions: Equatable {
    public var big: CGFloat
    public var small: CGFloat
    public var distance: CGFloat

    public init(big: CGFloat, small: CGFloat, distance: CGFloat) {
        self.big = big
        self.small = small
        self.distance = distance
    }

    /// The icon's.
    public static let icon = OrbProportions(
        big: GooShape.bigRadius, small: GooShape.smallRadius, distance: GooShape.pairDistance)
    /// The glyph's, for the menu bar and the notch strip: the icon's own rule
    /// at small sizes — bigger drops, a wider gap between them, so at sixteen
    /// points they cannot close into one lump.
    public static let glyph = OrbProportions(big: 0.25, small: 0.12, distance: 0.46)

    /// The distance at which the two just touch.
    public var touching: CGFloat { big + small }

    /// Where the big drop sits in the icon's pose so the pair is centred by its
    /// bounding box, on both axes.
    public var pairOffset: CGFloat {
        -(cos(GooShape.pairAngle) * distance + small - big) / 2
    }
}

/// The big drop and up to three small ones, at one moment.
///
/// A fixed set of slots rather than a list that grows and shrinks: a state
/// change is then two rigs and a blend between them, slot by slot, with the
/// small drop of one state growing out of — or sinking into — the big drop of
/// the next. Unused slots have no radius and sit inside the big drop. In
/// units of the mark, y up, with the origin at the centre of the lens.
public struct GooRig: Equatable {
    public static let slots = 3
    public var big: GooShape.Drop
    public var smalls: [GooShape.Drop]

    public init(big: GooShape.Drop, smalls: [GooShape.Drop]) {
        self.big = big
        self.smalls = smalls
    }

    /// All the drops, the big one first.
    public var drops: [GooShape.Drop] { [big] + smalls }

    public static func blend(_ a: GooRig, _ b: GooRig, _ t: Double) -> GooRig {
        let t = CGFloat(t)
        func mix(_ x: GooShape.Drop, _ y: GooShape.Drop) -> GooShape.Drop {
            GooShape.Drop(x.centre.x + (y.centre.x - x.centre.x) * t,
                          x.centre.y + (y.centre.y - x.centre.y) * t,
                          max(0, x.radius + (y.radius - x.radius) * t))
        }
        return GooRig(big: mix(a.big, b.big),
                      smalls: zip(a.smalls, b.smalls).map { mix($0, $1) })
    }

    /// The drops as drawn: `scale` points to the unit, about `centre`, with
    /// their surfaces rippling by `wobble` of their radius at `time`.
    public func shape(scale: CGFloat, centre: CGPoint,
                      wobble: CGFloat = 0, time: Double = 0) -> GooShape {
        func place(_ d: GooShape.Drop) -> GooShape.Drop {
            GooShape.Drop(centre.x + d.centre.x * scale, centre.y + d.centre.y * scale,
                          d.radius * scale)
        }
        return GooShape(drops: ([big] + smalls).map(place), wobble: wobble, time: time)
    }

    /// The rig as a list of numbers, for noticing that nothing has changed.
    public var numbers: [Double] {
        ([big] + smalls).flatMap { [Double($0.centre.x), Double($0.centre.y), Double($0.radius)] }
    }
}

/// Where Goo's drops are, for every state, at every moment.
///
/// One function of the state and the time, used by the orb, the glyphs and the
/// `--orbfilm` harness alike, so the film shows the arrangement the app draws
/// rather than a second description of it. Nothing here keeps state: the live
/// views hold the springs that blend one state into the next, and the speech
/// buds (`SpeechBuds`) that pace the speaking state.
///
/// The motion is small and soft. Everything that comes to rest does it on
/// `settle`, one gentle overshoot and done, and nothing stretches far: a bridge
/// forms only where two drops are already touching or nearly so
/// (`GooShape.reach`), so there is never a neck between them that could swing
/// like a stalk. What makes it liquid is small on purpose: the surface
/// ripples (`wobbleAmount`, drawn by `GooShape`), and a drop taken in gives the
/// big one a single soft jiggle (`jiggle`).
public enum OrbChoreography {
    /// One lap of the small drop round the big one while thinking.
    public static let orbitSeconds = 1.1
    /// One droplet's journey in while listening: drift, bridge, be taken up.
    public static let driftSeconds = 2.2
    /// How long a bud lives while speaking, from budding to gone.
    public static let budSeconds = 0.8
    /// How much of the big drop's radius a full-volume voice adds.
    public static let levelSwell: CGFloat = 0.12
    /// The furthest anything in the icon's proportions reaches from the
    /// centre, in units, in any state at any moment. The window is sized from
    /// it and a test holds it to it.
    public static let reach: CGFloat = 0.62

    /// 0 to 1 with one soft overshoot: a damped spring at 0.7, about a
    /// twentieth past the mark before it settles. `u` is time in units of the
    /// whole move.
    public static func settle(_ u: Double) -> Double {
        guard u > 0 else { return 0 }
        guard u < 1 else { return 1 }
        let damping = 0.7, omega = 9.0
        let decay = damping * omega
        let wd = omega * (1 - damping * damping).squareRoot()
        return 1 - exp(-decay * u) * (cos(wd * u) + decay / wd * sin(wd * u))
    }

    /// How long the jiggle a drop taken in leaves in the big one lasts.
    public static let jiggleSeconds = 0.45

    /// One soft damped wobble, in units of one: from nothing up to 1 in about
    /// a tenth of the way, one overshoot the other way at about a tenth of
    /// that, and gone. `u` is time since the drop was taken in, in units of
    /// `jiggleSeconds`; before it and after it the answer is 0.
    public static func jiggle(_ u: Double) -> Double {
        guard u > 0, u < 1 else { return 0 }
        // Windowed to nothing at the end, so the frame it stops on is not a step.
        let fade = 1 - smooth(0.85, 1, u)
        return 2.25 * exp(-5 * u) * sin(2 * .pi * 1.25 * u) * Double(fade)
    }

    /// How far the surfaces ripple right now, as a fraction of each drop's
    /// radius. The form's own (none at rest, faint waiting and thinking), and
    /// while the voice is in it — listening, speaking — it follows the level
    /// up, to at most `maxWobble`. Zero under Reduce Motion, where the form's
    /// is already zero.
    public static func wobbleAmount(_ form: OrbForm, level: Double) -> CGFloat {
        guard form.wobble > 0 else { return 0 }
        let voiced = form.moves && (form.companion == .drifting || form.companion == .budding)
        let follow = voiced ? min(1, max(0, level)) : 0
        return CGFloat(min(maxWobble, form.wobble * (1 + 1.6 * follow)))
    }

    /// The most a surface ripples, as a fraction of the radius.
    public static let maxWobble = 0.06

    private static func smooth(_ from: Double, _ to: Double, _ x: Double) -> CGFloat {
        let t = min(1, max(0, (x - from) / (to - from)))
        return CGFloat(t * t * (3 - 2 * t))
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private static func drop(from origin: CGPoint, angle: CGFloat, distance: CGFloat,
                             radius: CGFloat) -> GooShape.Drop {
        GooShape.Drop(origin.x + cos(angle) * distance, origin.y + sin(angle) * distance, radius)
    }

    /// The drops for `companion`, `elapsed` seconds into it.
    ///
    /// - Parameters:
    ///   - moves: false holds the state's still arrangement (Reduce Motion).
    ///   - level: the voice, 0 to 1: swells the big drop while listening and
    ///     breathes it while speaking.
    ///   - buds: seconds since each of the speaking buds began, or infinity for
    ///     none. See `SpeechBuds`.
    ///   - pace: laps or journeys per second, as a multiple of the assistant's.
    public static func rig(
        _ companion: Companion, moves: Bool, elapsed: Double, level: Double = 0,
        buds: [Double] = [], pace: Double = 1, proportions p: OrbProportions = .icon
    ) -> GooRig {
        let t = moves ? max(0, elapsed) * max(0, pace) : 0
        let angle = GooShape.pairAngle
        let rb = p.big, rs = p.small
        let loud = CGFloat(min(1, max(0, level)))
        // The icon's proportions are the yardstick for the hand-tuned offsets.
        let sc = p.distance / GooShape.pairDistance
        let home = p.pairOffset
        var big = GooShape.Drop(0, 0, rb)
        var smalls = [GooShape.Drop](repeating: GooShape.Drop(0, 0, 0), count: GooRig.slots)

        switch companion {
        case .tucked:
            break

        case .apart:
            big.centre = CGPoint(x: home, y: home)
            smalls[0] = drop(from: big.centre, angle: angle, distance: p.distance, radius: rs)

        case .drifting:
            guard moves else {
                // Swollen a little, with one droplet clearly apart on the
                // lower left, not touching: the state, held.
                big.centre = CGPoint(x: -home, y: -home)
                big.radius = rb * 1.06
                smalls[0] = drop(from: big.centre, angle: angle + .pi, distance: p.distance * 1.1,
                                 radius: rs)
                break
            }
            var taken: CGFloat = 0
            // One droplet at a time, with a beat of just the big drop between
            // one and the next.
            for i in 0..<1 {
                let phase = t / driftSeconds
                let journey = phase.rounded(.down)
                let u = phase - journey
                // Alternate sides of the lower left, so it is not one droplet
                // on one line.
                let side: CGFloat = Int(journey) % 2 == 0 ? 0.25 : -0.25
                let end = rs * 0.85
                let k: Double
                let distance: CGFloat, radius: CGFloat
                // Held short of touching until the last moment: a droplet
                // stuck to the big drop with a neck reads as a speech bubble.
                let apart = rb + end + end * 0.9
                if u < 0.7 {
                    // Drifts in, clearly a separate drop.
                    k = u / 0.7
                    distance = lerp(p.distance * 1.3, apart, smooth(0, 1, k))
                    radius = end * smooth(0, 0.3, k)
                } else if u < 0.8 {
                    // Bridges and is taken up, all inside a tenth of the cycle.
                    k = (u - 0.7) / 0.1
                    distance = lerp(apart, rb * 0.25, smooth(0, 1, k))
                    radius = end * (1 - smooth(0.5, 1, k))
                } else {
                    distance = rb * 0.25
                    radius = 0
                }
                smalls[i] = drop(from: .zero, angle: angle + .pi + side, distance: distance,
                                 radius: radius)
                // The big drop gives once, softly, as each is taken in.
                taken += 0.07 * CGFloat(jiggle((u - 0.77) * driftSeconds / jiggleSeconds))
            }
            big.radius = rb * (1 + levelSwell * loud + taken)

        case .orbiting:
            guard moves else {
                // Still, and joined: the small drop resting against the big.
                smalls[0] = drop(from: .zero, angle: .pi / 6, distance: p.touching * 0.97,
                                 radius: rs)
                break
            }
            // Clockwise. Twice a lap the small drop swings in to touch and
            // pulls away again with one soft overshoot; the big drop leans a
            // little toward it while they are close.
            let lap = t / orbitSeconds
            let theta = angle - CGFloat(2 * .pi * lap)
            let u = (lap * 2).truncatingRemainder(dividingBy: 1)
            let swing = u < 0.3 ? smooth(0, 1, u / 0.3)
                : u < 0.75 ? CGFloat(1 - settle((u - 0.3) / 0.45)) : 0
            let near = p.touching * 0.94
            smalls[0] = drop(from: .zero, angle: theta, distance: lerp(p.distance, near, swing),
                             radius: rs * (1 + 0.06 * max(0, swing)))
            big.centre = CGPoint(x: cos(theta) * 0.022 * sc * max(0, swing),
                                 y: sin(theta) * 0.022 * sc * max(0, swing))
            // And gives a little, once, at each touch.
            big.radius = rb * (1 + 0.04 * CGFloat(jiggle((u - 0.28) * orbitSeconds / 2 / jiggleSeconds)))

        case .budding:
            guard moves else {
                // The big drop with two small ones trailing off to the upper
                // right: the state, held.
                big.centre = CGPoint(x: -0.09 * sc, y: -0.09 * sc)
                smalls[0] = drop(from: big.centre, angle: angle, distance: p.distance, radius: rs)
                smalls[1] = drop(from: big.centre, angle: angle, distance: p.distance * 1.5,
                                 radius: rs * 0.6)
                break
            }
            big.centre = CGPoint(x: -0.03 * sc, y: -0.03 * sc)
            big.radius = rb * (1 + 0.04 * loud)
            let sides: [CGFloat] = [0.26, -0.24, 0.03]
            for i in 0..<GooRig.slots where i < buds.count && buds[i] < budSeconds {
                let u = buds[i] / budSeconds
                // Wells up inside the big drop, pushes out through its edge
                // and drifts away, shrinking.
                let out = CGFloat(1 - pow(1 - u, 2.4))
                let size = smooth(0, 0.15, u) * (1 - 0.7 * smooth(0.3, 1, u))
                    * (1 - smooth(0.85, 1, u))
                smalls[i] = drop(from: big.centre, angle: angle + sides[i],
                                 distance: lerp(rb * 0.3, p.distance * 1.5, out),
                                 radius: rs * size)
            }

        case .away:
            // The small drop is elsewhere; a stub on the big one marks where
            // it went.
            smalls[0] = drop(from: .zero, angle: angle, distance: rb + rs * 0.42,
                             radius: rs * 0.5)
        }

        // A drop with no size sits inside the big one, so the next state's
        // drop grows out of it.
        for i in smalls.indices where smalls[i].radius <= 0 { smalls[i].centre = big.centre }
        return GooRig(big: big, smalls: smalls)
    }
}

/// The speaking state's buds: one for each word.
///
/// The synthesizer says when a word starts (`SpeechLevel.wordPulse`) and the
/// level jumps; a bud begins on that rise, so what buds off is Goo's voice and
/// not a metronome. A voice that gives no rises for a while still buds now and
/// then, slowly, so an answer never looks like a resting orb.
public struct SpeechBuds: Equatable {
    /// Seconds since each bud began, or infinity for a slot not in use.
    public private(set) var ages = [Double](repeating: .infinity, count: GooRig.slots)
    private var next = 0
    private var lastLevel = 0.0
    /// Starts spaced out, so a voice's first word buds at once.
    private var sinceBud = SpeechBuds.spacing

    public init() {}

    /// How much the level has to rise, in one step, to count as a word.
    public static let rise = 0.12
    /// The least between two buds; a jittery level does not shower them.
    public static let spacing = 0.16
    /// The most silence between buds while the voice is going.
    public static let idle = 0.6

    /// Sees the level as it is now; a rise begins a bud.
    public mutating func observe(level: Double) {
        if level - lastLevel > Self.rise, sinceBud >= Self.spacing { bud() }
        lastLevel = level
    }

    public mutating func bud() {
        ages[next] = 0
        next = (next + 1) % GooRig.slots
        sinceBud = 0
    }

    public mutating func advance(by dt: Double) {
        sinceBud += dt
        for i in ages.indices where ages[i].isFinite {
            ages[i] += dt
            if ages[i] >= OrbChoreography.budSeconds { ages[i] = .infinity }
        }
        if sinceBud >= Self.idle { bud() }
    }

    public mutating func reset() { self = SpeechBuds() }
}
