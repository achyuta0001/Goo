import CoreGraphics
import Foundation

/// Goo's mark at glyph size — two drops of goo, a big one and a small one up
/// and to the right — for the menu bar and the notch strip, which draw it in
/// one flat colour.
///
/// One definition for both, so the two small copies of the mark cannot drift
/// apart the way the waveform and the bar glyph once did from the icon.
/// It is the icon's mark with the icon's rule for small sizes: bigger drops and
/// a wider gap (`OrbProportions.glyph`), so at sixteen points they read as two
/// and not one lump. Its motion is the orb's, from the same choreography.
public enum GooMark {
    /// What the mark is doing.
    public enum Motion: Equatable {
        case still
        /// Droplets drift in and are taken up: listening.
        case merging
        /// The small drop goes round the big one: thinking.
        case orbiting
        /// Droplets bud off to the upper right: speaking. A steady beat,
        /// where the orb's follows the words.
        case budding
    }

    /// How much of the square the mark's unit fills. The orbit is the widest
    /// thing it does, and has to stay inside the square.
    public static let fit: CGFloat = 0.82

    /// Seconds between one bud and the next.
    private static let beat = 0.45

    /// The mark filling a square of `side` points around `centre`, `elapsed`
    /// seconds into `motion`. In a y-up space; flip for a y-down one.
    public static func drawing(
        centre: CGPoint, side: CGFloat, motion: Motion, elapsed: Double
    ) -> CGPath {
        let companion: Companion
        var buds: [Double] = []
        var pace = 1.0
        switch motion {
        case .still:
            companion = .apart
        case .merging:
            companion = .drifting
        case .orbiting:
            companion = .orbiting
            // A little slower than the orb: at sixteen points a lap a second
            // is a blur.
            pace = 0.7
        case .budding:
            companion = .budding
            let period = beat * Double(GooRig.slots)
            buds = (0..<GooRig.slots).map { slot in
                var age = (elapsed - Double(slot) * beat).truncatingRemainder(dividingBy: period)
                if age < 0 { age += period }
                return age < OrbChoreography.budSeconds ? age : .infinity
            }
        }
        let rig = OrbChoreography.rig(
            companion, moves: motion != .still, elapsed: elapsed, buds: buds, pace: pace,
            proportions: .glyph)
        return rig.shape(scale: side * fit, centre: centre).path
    }
}
