import XCTest
@testable import GooCore

/// The orb's numbers used to be seven hand-written constants in the view and a
/// second copy of four of them in `--orbsnap`. Nothing tied them together, so
/// shrinking the orb meant editing both lists in step and hoping, and the
/// harness would happily photograph the size the app had stopped drawing.
final class OrbGeometryTests: XCTestCase {
    /// Everything the orb ever draws has to fit inside the window it draws in.
    ///
    /// The window is click-through and borderless, so nothing marks its edge:
    /// a drop that reaches past it is simply cut off square. The widest thing
    /// is not the drops but the landing ripple, which scales to 1.9 when the
    /// orb arrives on a target.
    func testEverythingItDrawsFitsInsideItsWindow() {
        // 0.4 and 1.5 are the two ends of `Settings.clampOrbScale`, so these
        // are every size the app can actually be asked to draw, not a sample.
        for scale in [OrbGeometry.Scale(1.5), .init(1.0), .init(0.8),
                      .init(0.7), .init(0.6), .init(0.4)] {
            let geometry = OrbGeometry(scale: scale)
            XCTAssertLessThanOrEqual(
                geometry.drawnExtent, geometry.windowSize.width / 2,
                "clipped at scale \(scale.factor)")
        }
    }

    /// The halo is a length like any other, with a floor: below three quarters
    /// of a point it is not drawn at all, and the orb's legibility on a pale
    /// page or a black video rests on it.
    func testHairlinesScaleButNeverVanish() {
        let full = OrbGeometry(scale: .init(1.0))
        let small = OrbGeometry(scale: .init(0.7))
        XCTAssertEqual(small.smallRadius, full.smallRadius * 0.7, accuracy: 0.0001)
        let floor = OrbGeometry(scale: .init(0.3))
        XCTAssertGreaterThanOrEqual(floor.haloWidth, 1.5 - 0.0001)
        XCTAssertGreaterThanOrEqual(floor.shadowBlur, 1.5)
        XCTAssertGreaterThan(floor.shadowDrop, 0)
    }

    /// The icon's small drop sits in the same place beside the big one at
    /// every size, in proportion: the pointing drop leaves from, and comes
    /// home to, that place.
    func testTheHomeSmallDropIsUpAndToTheRightOfTheBigOne() {
        for factor in stride(from: CGFloat(0.4), through: 1.5, by: 0.1) {
            let orb = OrbGeometry(scale: .init(factor))
            let centre = CGPoint(x: 31, y: 31)
            let home = orb.homeSmallCentre(centre: centre)
            XCTAssertGreaterThan(home.x, centre.x - 1, "at \(factor)")
            XCTAssertGreaterThan(home.y, centre.y - 1, "at \(factor)")
            XCTAssertEqual(orb.bigRadius / orb.smallRadius,
                           GooShape.bigRadius / GooShape.smallRadius, accuracy: 0.0001)
        }
    }

    /// The halo and the shadow are drawn past the drops' reach, so the window
    /// has to have room for the heaviest of them there, not only for the drops.
    func testTheWindowHasRoomForTheHeaviestHaloAndTheShadow() {
        let orb = OrbGeometry(scale: .full)
        let reach = OrbChoreography.reach * orb.dropScale
        XCTAssertLessThanOrEqual(reach + orb.haloWidth * OrbGeometry.heaviestHalo / 2,
                                 orb.drawnExtent)
        XCTAssertLessThanOrEqual(reach + orb.shadowBlur + orb.shadowDrop, orb.drawnExtent)
    }

    /// `heaviestHalo` is what the accessibility settings can actually ask for.
    func testHeaviestHaloIsTheMostAnyFormAndSettingCanAskFor() {
        for state in OrbState.allCases {
            for contrast in [false, true] {
                let scale = OrbAccessibility(increaseContrast: contrast)
                    .haloScale(for: OrbForm.of(state))
                XCTAssertLessThanOrEqual(scale, Double(OrbGeometry.heaviestHalo) + 0.0001)
            }
        }
        XCTAssertEqual(
            OrbAccessibility(increaseContrast: true).haloScale(for: OrbForm.of(.resting)),
            Double(OrbGeometry.heaviestHalo), accuracy: 0.0001)
    }

    /// Shrinking is a change of size, not of character. Only lengths scale.
    func testScalingChangesEveryLengthAndNothingElse() {
        let full = OrbGeometry(scale: .init(1.0))
        let small = OrbGeometry(scale: .init(0.7))

        XCTAssertEqual(small.bigRadius, full.bigRadius * 0.7, accuracy: 0.0001)
        XCTAssertEqual(small.landingRadius, full.landingRadius * 0.7, accuracy: 0.0001)
        XCTAssertEqual(small.windowSize.width, full.windowSize.width * 0.7, accuracy: 0.0001)
        XCTAssertEqual(small.dropScale, full.dropScale * 0.7, accuracy: 0.0001)
    }

    /// An agent orb is meant to be smaller than the assistant's at every size
    /// the user can choose, and a number of its own cannot promise that.
    ///
    /// 0.45 was smaller than 0.6 and larger than the 0.4 floor, so the
    /// relationship it was chosen for ran backwards at one end of the very
    /// setting it had to survive.
    func testAScaleDerivedFromAnotherStaysSmallerThanIt() {
        // The two ends of `Settings.clampOrbScale` and the default between.
        for factor in [CGFloat(0.4), 0.6, 1.0, 1.5] {
            let assistant = OrbGeometry.Scale(factor)
            let agent = assistant.times(0.75)
            XCTAssertLessThan(agent.factor, assistant.factor, "at orb scale \(factor)")
            XCTAssertLessThan(
                OrbGeometry(scale: agent).windowSize.width,
                OrbGeometry(scale: assistant).windowSize.width,
                "at orb scale \(factor)")
        }
    }

    /// And the fraction is the one the agent orb was drawn and looked at with:
    /// three quarters of the 0.6 the setting ships at is the 0.45 it had.
    func testTheDerivedScaleKeepsTheSizeTheAgentOrbShippedAt() {
        XCTAssertEqual(OrbGeometry.Scale(0.6).times(0.75).factor, 0.45, accuracy: 0.0001)
    }

    /// The window is the size the drops were drawn and looked at with: it
    /// holds the landing ripple, and the halo and shadow past the drops'
    /// reach. Grown with the drops once the lens was gone and they were too
    /// small to find.
    func testTheOrbIsTheSizeItWasLookedAtWith() {
        let orb = OrbGeometry(scale: .init(1.0))
        XCTAssertEqual(orb.landingRadius, 16, accuracy: 0.0001)
        XCTAssertEqual(orb.windowSize.width, 74, accuracy: 0.0001)
        XCTAssertEqual(orb.bigRadius * 2, 15.9, accuracy: 0.1)
    }
}
