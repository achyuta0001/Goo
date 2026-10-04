import CoreGraphics
import Foundation

/// Every length the orb is drawn from, derived from one scale.
///
/// These were seven constants in `CursorHUD` and a second copy of four of them
/// in `--orbsnap`, under a comment calling that copy "the real plan". Nothing
/// held the two lists together, so the harness could photograph a size the app
/// had stopped drawing — the same shape of fault as a harness that bypasses
/// the controller it is supposed to exercise, and the fifth of its kind on
/// this project.
///
/// Here rather than beside the view because it
/// is arithmetic with a property worth asserting, and the property is exactly
/// what breaks when somebody shrinks one number and not its neighbours.
public struct OrbGeometry {
    /// How large the orb is drawn, as a fraction of the size it shipped at.
    public struct Scale: Equatable {
        public let factor: CGFloat
        public init(_ factor: CGFloat) { self.factor = factor }
        public static let full = Scale(1.0)

        /// A fraction of this scale, for an orb that has to stay smaller than
        /// the one the user sized.
        ///
        /// Relative because an absolute number does not hold the relationship
        /// it was chosen for. The agent orb was a flat 0.45 "smaller than the
        /// assistant's", which it was at the old 0.6 default and is not at the 0.4
        /// floor, where the small companion is larger than the thing it is
        /// meant to sit beside.
        public func times(_ fraction: CGFloat) -> Scale { Scale(factor * fraction) }
    }

    public let scale: Scale

    /// The numbers as they shipped, before any scaling.
    private static let baseLanding: CGFloat = 16
    private static let baseWindow: CGFloat = 74
    /// Points to one unit of the mark: the big drop's radius is 0.215 of it.
    /// 37 rather than the 26 it had inside the lens: without the frosted disc
    /// around them the drops are all there is to see, and at 26 the big one
    /// was seven points across at the default size — too small to find.
    private static let baseDropScale: CGFloat = 37

    public init(scale: Scale = .full) { self.scale = scale }

    private func scaled(_ length: CGFloat) -> CGFloat { length * scale.factor }

    public var windowSize: CGSize {
        CGSize(width: scaled(Self.baseWindow), height: scaled(Self.baseWindow))
    }

    /// Points to one unit of the mark, which is what `GooRig.shape` scales by.
    public var dropScale: CGFloat { scaled(Self.baseDropScale) }
    /// The big drop, about 8 points in radius at full size.
    public var bigRadius: CGFloat { GooShape.bigRadius * dropScale }
    /// The small one, which is also what the pointing dot is drawn as.
    public var smallRadius: CGFloat { GooShape.smallRadius * dropScale }

    /// The halo that hugs the drops' outline, in the window background
    /// colour, as the pointer is edged in white: an outline either side of the
    /// whole shape (half of it under the drops), with a floor because below
    /// three quarters of a point it is not there. `OrbAccessibility.haloScale`
    /// thickens it for a resting orb and under Increase Contrast.
    public var haloWidth: CGFloat { 2 * max(0.75, scaled(1.25)) }
    /// The heaviest the halo ever is, as a multiple of `haloWidth`: the resting
    /// orb's extra weight and Increase Contrast's, together.
    public static let heaviestHalo: CGFloat = 1.4 * 1.6

    /// The soft shadow under the goo: how far it blurs and how far it falls.
    public var shadowBlur: CGFloat { max(1.5, scaled(3)) }
    public var shadowDrop: CGFloat { max(0.5, scaled(1)) }

    public var landingWidth: CGFloat { scaled(1.6) }
    /// Where the landing ripple starts from, about the pointing drop: a ring
    /// that grows to `landingRipple` times this and fades.
    public var landingRadius: CGFloat { scaled(Self.baseLanding) }

    /// How far the landing ripple expands when the orb arrives on a target.
    /// Not a length — a multiplier — so it does not scale.
    public static let landingRipple: CGFloat = 1.9

    /// Where the small drop sits in the icon's pose, about a big drop centred on
    /// `centre` — where the pointing drop leaves from and comes home to.
    public func homeSmallCentre(centre: CGPoint) -> CGPoint {
        let rig = OrbChoreography.rig(.apart, moves: false, elapsed: 0)
        let at = rig.smalls[0].centre
        return CGPoint(x: centre.x + at.x * dropScale, y: centre.y + at.y * dropScale)
    }

    /// How far from the centre the furthest-reaching thing the orb draws gets.
    ///
    /// The candidates: the landing ripple, which is the widest at rest; and
    /// the drops at their furthest, with their heaviest halo and their shadow
    /// falling and blurring past it. Taking the largest means a future edit to
    /// any of them is covered without anybody having to remember which mattered.
    public var drawnExtent: CGFloat {
        let ripple = landingRadius * Self.landingRipple + landingWidth / 2
        let reach = OrbChoreography.reach * dropScale
        let halo = reach + haloWidth * Self.heaviestHalo / 2
        let shadow = reach + shadowBlur + shadowDrop
        return [ripple, halo, shadow].max()!
    }
}
