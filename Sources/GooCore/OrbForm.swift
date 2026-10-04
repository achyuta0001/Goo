import CoreGraphics
import Foundation

/// What the assistant is doing, as far as its orb is concerned.
public enum OrbState: CaseIterable, Equatable {
    /// Goo is running and has nothing to do. Dim and still. Whether it is
    /// drawn at all is `OrbPresence`'s call: by default it is not, and the
    /// menu bar and notch mark say Goo is alive; with the orb set to always
    /// show, this is the dim drop that answers "has it crashed?" all day.
    case resting
    /// Idle, but watching for the user to finish a step.
    case following
    case listening
    case thinking
    case speaking
    /// Sitting on the thing it just told you about.
    case pointing
}

/// Where the small drop is, or what it is doing: the part of the mark that
/// moves.
///
/// The mark is two drops of goo — a big one, and a small one up and to the
/// right (`GooShape`). The big drop is Goo and stays; each state is something
/// the small drop, or a few small ones, do with it. `OrbChoreography` draws
/// every one of them, moving and — for Reduce Motion — held still.
public enum Companion: Equatable {
    /// Inside the big drop: there is only one drop to see.
    case tucked
    /// Beside it, up and to the right, apart: the icon.
    case apart
    /// Droplets coming in from the lower left to be taken up.
    case drifting
    /// Going round it, swinging in to touch and away again.
    case orbiting
    /// Budding off it toward the upper right, one on each word.
    case budding
    /// Gone — at the target, pointing — leaving a stub where it left.
    case away
}

/// What the orb's shape is doing, independent of colour.
///
/// State used to be carried by colour — blue, orange, green — and by tempo.
/// Orange and green already mean "microphone" and "camera" on every Mac, so an
/// orange orb after the chord was released read as "still listening", which
/// is exactly the question the orb exists to answer; and orange against green
/// is the pair a deuteranope cannot tell apart. The orb is one hue now,
/// and each state is something the drops *do*, so a grayscale recording of a
/// turn still reads.
///
/// The drops are the app's mark come to life. Following is the icon exactly:
/// a big drop and a small one, apart. Pointing is the small one leaving for
/// the target while the big one waits by the pointer with a stub where it
/// went. Thinking is the small one going round the big one and touching it
/// twice a lap — joined, so a different shape from the icon's gap even in a
/// still frame.
public struct OrbForm: Equatable {
    public var companion: Companion
    /// Whether the companion's movement plays: the orbit, the drift, the
    /// buds. Off, each state still keeps its own shape.
    public var moves: Bool
    /// Whether the big drop swells with the level (listening).
    public var swells: Bool
    /// How much of itself the orb shows, 0 to 1.
    public var strength: Double
    /// Whether the drops are drawn in the orb's colour. Unlit, they are drawn
    /// in the system's label colour — dark in Light Mode, light in Dark Mode.
    public var lit: Bool
    /// Unlit and receding: the secondary label colour rather than the
    /// primary, for an orb that is only keeping company.
    public var quiet: Bool
    /// How fast the companion goes, as a multiple of the assistant's pace.
    public var pace: Double
    /// How far the drops' surfaces ripple, as a fraction of their radius: none
    /// at rest, faint while waiting and thinking, more while a voice is in
    /// it. See `OrbChoreography.wobbleAmount`.
    public var wobble: Double

    public init(companion: Companion = .tucked, moves: Bool = false, swells: Bool = false,
                strength: Double = 1, lit: Bool = false,
                quiet: Bool = false, pace: Double = 1, wobble: Double = 0) {
        self.companion = companion
        self.moves = moves
        self.swells = swells
        self.strength = strength
        self.lit = lit
        self.quiet = quiet
        self.pace = pace
        self.wobble = wobble
    }

    public static func of(_ state: OrbState) -> OrbForm {
        switch state {
        case .resting:
            // A presence, not an announcement: the big drop alone in the
            // secondary label colour. Not white — a white drop on a light page
            // read as a disabled control.
            return OrbForm(companion: .tucked, strength: 0.6, quiet: true)
        case .following:
            // The icon: the small drop apart from the big one, ready to
            // leave. Waiting for you to finish the step.
            return OrbForm(companion: .apart, strength: 0.85, wobble: 0.012)
        case .listening:
            // Lit; droplets drift in and are taken up, and the big drop swells
            // with your voice.
            return OrbForm(companion: .drifting, moves: true, swells: true,
                           strength: 1, lit: true, wobble: 0.022)
        case .thinking:
            // The small drop goes round the big one, touching it twice a lap:
            // the familiar "working" motion, and a different shape from
            // following.
            return OrbForm(companion: .orbiting, moves: true, strength: 1, lit: true, wobble: 0.014)
        case .speaking:
            // Droplets bud off toward the upper right on each word and drift
            // away, where listening is drops coming in with yours.
            return OrbForm(companion: .budding, moves: true, strength: 1, lit: true, wobble: 0.022)
        case .pointing:
            // The small drop is away at the target; the big one waits by the
            // pointer, lit, with a stub where it left.
            return OrbForm(companion: .away, strength: 1, lit: true, wobble: 0.01)
        }
    }

    /// Everything about the form a grayscale picture can see, for asserting
    /// that no two states depend on colour to be told apart.
    public var silhouette: String {
        [String(describing: companion), moves ? "moving" : "still", swells ? "swells" : "still-size",
         String(format: "strength %.2f", strength)].joined(separator: " ")
    }
}

/// The three display settings the orb answers to.
///
/// The orb is the one thing always on screen, animating beside the pointer,
/// and it ignored all three. Reduce Motion exists for exactly this: somebody
/// with vestibular sensitivity should not have perpetual motion parked next to
/// their cursor.
public struct OrbAccessibility: Equatable {
    public var reduceMotion: Bool
    public var increaseContrast: Bool
    public var reduceTransparency: Bool

    public init(reduceMotion: Bool = false, increaseContrast: Bool = false,
                reduceTransparency: Bool = false) {
        self.reduceMotion = reduceMotion
        self.increaseContrast = increaseContrast
        self.reduceTransparency = reduceTransparency
    }

    /// The form as drawn under these settings.
    ///
    /// Reduce Motion keeps every state's *shape* and takes away its movement:
    /// no orbit, no drift, no swell, no buds, no ripple on the surface (see
    /// `dropsMove`); the shading and the highlight stay. Each state's
    /// drops hold one still arrangement of their own — the parting is shape,
    /// and without it speaking would look like listening. Increase Contrast
    /// lifts the dim states so none of them is faint.
    public func adjusted(_ form: OrbForm) -> OrbForm {
        var form = form
        if reduceMotion {
            form.moves = false
            form.swells = false
            form.wobble = 0
        }
        if increaseContrast {
            form.strength = max(form.strength, Self.contrastFloor)
        }
        return form
    }

    /// The least of itself the orb shows under Increase Contrast.
    public static let contrastFloor = 0.7

    public enum Flight: Equatable {
        /// A spring across the screen.
        case spring
        /// Gone at the pointer, faded in at the target — what the system
        /// itself does under Reduce Motion.
        case fade
    }

    public var flight: Flight { reduceMotion ? .fade : .spring }
    /// The ripple that leaves the orb when it lands, and the overshoot on
    /// arrival. Both are motion; a single brightening says "here" instead.
    public var landingRipple: Bool { !reduceMotion }
    /// Whether the drops drift, orbit and bud, ripple, jiggle when they take one
    /// in and stretch in flight, or each hold one still arrangement.
    public var dropsMove: Bool { !reduceMotion }
    public var settleOvershoot: Bool { !reduceMotion }
    /// Beside the pointer the orb follows on a spring; under Reduce Motion it
    /// sits where it belongs.
    public var trails: Bool { !reduceMotion }

    /// The halo hugging the drops, in the window background colour — light in
    /// Light Mode, dark in Dark Mode — so they stand off whatever they pass
    /// over, the way the pointer is edged. Fully opaque under Increase
    /// Contrast, and under Reduce Transparency, where nothing about the orb
    /// is see-through.
    public var haloOpacity: Double { increaseContrast || reduceTransparency ? 1 : 0.85 }
    /// How much heavier than `OrbGeometry.haloWidth` the halo is for `form`.
    /// A resting orb is the quiet grey one and the weakest case on busy
    /// content, so its halo is a little thicker; Increase Contrast thickens
    /// every state's. Together they make `OrbGeometry.heaviestHalo`.
    public func haloScale(for form: OrbForm) -> Double {
        (form.quiet ? 1.4 : 1) * (increaseContrast ? 1.6 : 1)
    }
    /// The soft shadow under the goo. Blur is a kind of transparency, so
    /// Reduce Transparency has none, and the solid halo carries the edge alone.
    public var shadowOpacity: Double {
        reduceTransparency ? 0 : (increaseContrast ? 0.4 : 0.3)
    }

    /// How much of itself a resting orb shows, given how long the pointer has
    /// been still.
    ///
    /// The orb fades back while the pointer rests and comes up when it moves —
    /// the way macOS hides a scroll bar nobody is using.
    public func restingStrength(pointerStillFor seconds: Double) -> Double {
        let moving = OrbForm.of(.resting).strength
        let still = Self.stillStrength
        let t = min(1, max(0, (seconds - Self.fadeAfter) / Self.fadeOver))
        let eased = t * t * (3 - 2 * t)
        let strength = moving + (still - moving) * eased
        return increaseContrast ? max(strength, Self.contrastFloor) : strength
    }

    /// How long the pointer has to rest before the orb starts to fade.
    public static let fadeAfter = 3.0
    /// And how long the fade takes.
    public static let fadeOver = 1.2
    /// Where it fades to.
    public static let stillStrength = 0.4
}

/// How loud Goo's own voice is, 0 to 1, for the speaking buds.
///
/// The speaking motion used to ride the microphone, which during an answer is the
/// user being quiet — so the one state that is about Goo's voice moved to
/// everything but.
public enum SpeechLevel {
    /// From a player's average power, in decibels. Speech sits roughly
    /// between -40 and -6 dBFS; below the floor is silence.
    public static func fromDecibels(_ db: Float) -> Float {
        guard db.isFinite else { return 0 }
        let floor: Float = -45, ceiling: Float = -6
        let linear = (db - floor) / (ceiling - floor)
        return min(1, max(0, linear))
    }

    /// For a synthesizer that says when each word starts but not how loud it
    /// is: a pulse on every word that decays until the next, over a floor
    /// that says "still talking".
    public static func wordPulse(secondsSinceWord: Double) -> Float {
        guard secondsSinceWord >= 0 else { return 0.3 }
        return Float(0.3 + 0.55 * exp(-secondsSinceWord / 0.14))
    }
}

extension CGColor {
    /// This colour laid over `background` and made opaque. The unlit drops are
    /// the label colours, which are translucent, and the halo is drawn under
    /// the drops on the same outline: a translucent drop lets its own halo
    /// show through as a ring just inside its edge.
    public func flattened(over background: CGColor) -> CGColor {
        guard alpha < 1 else { return self }
        // Both in sRGB: mixing in the background's space would drop a tint's
        // hue if the background were ever grey.
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let over = converted(to: space, intent: .defaultIntent, options: nil),
              let under = background.converted(to: space, intent: .defaultIntent, options: nil),
              let comps = over.components, let base = under.components,
              comps.count == base.count, comps.count >= 2 else { return self }
        let a = over.alpha
        var out = zip(comps, base).map { $0 * a + $1 * (1 - a) }
        out[out.count - 1] = 1
        return CGColor(colorSpace: space, components: out) ?? self
    }
}
