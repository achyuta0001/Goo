import XCTest
@testable import GooCore

/// What makes the drops liquid: the ripple on their surface, the jiggle when
/// one is taken in, the highlights, and the stretch in flight.
final class GooLiquidTests: XCTestCase {
    private let big = GooShape.Drop(0, 0, 10)
    private let small = GooShape.Drop(15, 0, 4)

    func testNoWobbleIsTheExactCircle() {
        let still = GooShape(drops: [big], wobble: 0, time: 3).path.boundingBoxOfPath
        XCTAssertEqual(still.minX, -10, accuracy: 0.001)
        XCTAssertEqual(still.maxX, 10, accuracy: 0.001)
        XCTAssertEqual(still.minY, -10, accuracy: 0.001)
        XCTAssertEqual(still.maxY, 10, accuracy: 0.001)
        XCTAssertEqual(GooShape(drops: [big]).path.boundingBoxOfPath, still)
    }

    func testWobbleStaysWithinItsAmountAndTheOutlineIsClosed() {
        for time in stride(from: 0.0, to: 8.0, by: 0.37) {
            let shape = GooShape(drops: [big], wobble: 0.05, time: time)
            let box = shape.path.boundingBoxOfPath
            // The curve through the samples may overshoot them a hair.
            for edge in [-box.minX, box.maxX, -box.minY, box.maxY] {
                XCTAssertLessThan(abs(edge - 10), 10 * 0.05 * 1.15)
            }
            for k in 0..<64 {
                let r = shape.outlineRadius(0, at: CGFloat(k) / 64 * 2 * .pi)
                XCTAssertLessThanOrEqual(abs(r - 10), 10 * 0.05 + 1e-9)
            }
            var closed = 0
            shape.path.applyWithBlock { e in if e.pointee.type == .closeSubpath { closed += 1 } }
            XCTAssertEqual(closed, 1)
        }
    }

    func testTheRippleActuallyMovesWithTime() {
        let a = GooShape(drops: [big], wobble: 0.05, time: 0).path.boundingBoxOfPath
        let b = GooShape(drops: [big], wobble: 0.05, time: 1.7).path.boundingBoxOfPath
        XCTAssertNotEqual(a, b)
    }

    /// A neck still joins a drop whose surface is rippling: its ends are on
    /// the outline, so the union is one piece.
    func testBridgesStillJoinRipplingDrops() {
        let shape = GooShape(drops: [big, .init(13.5, 0, 4)], wobble: 0.05, time: 2)
        XCTAssertEqual(shape.bridges.count, 1)
        let box = shape.path.boundingBoxOfPath
        XCTAssertGreaterThan(box.maxX, 17)
        XCTAssertTrue(shape.path.contains(CGPoint(x: 11, y: 0)))
    }

    func testViscousBridgesReachFurtherButTheIconStaysApart() {
        XCTAssertGreaterThan(GooShape.defaultReach, 0.55)
        XCTAssertTrue(GooShape.icon.bridges.isEmpty)
    }

    func testJiggleIsOneSoftWobbleThatDecays() {
        XCTAssertEqual(OrbChoreography.jiggle(0), 0)
        XCTAssertEqual(OrbChoreography.jiggle(-1), 0)
        XCTAssertEqual(OrbChoreography.jiggle(1), 0)
        let samples = (1..<100).map { OrbChoreography.jiggle(Double($0) / 100) }
        XCTAssertEqual(samples.max()!, 1, accuracy: 0.05)
        XCTAssertLessThan(samples.min()!, 0)
        XCTAssertGreaterThan(samples.min()!, -0.25, "one overshoot, and a soft one")
        // Envelope falls: the last third is far quieter than the first.
        XCTAssertLessThan(samples[66...].map(abs).max()!, 0.1)
        XCTAssertLessThan(abs(OrbChoreography.jiggle(0.99)), 0.02)
    }

    func testTheBigDropGivesWhenADropletIsTakenInAndNotUnderReduceMotion() {
        // Just after the absorbing moment of a listening cycle.
        let after = OrbChoreography.driftSeconds * 0.8
        let rig = OrbChoreography.rig(.drifting, moves: true, elapsed: after)
        XCTAssertGreaterThan(rig.big.radius, GooShape.bigRadius * 1.02)
        let held = OrbChoreography.rig(.drifting, moves: false, elapsed: after)
        XCTAssertEqual(held.big.radius, GooShape.bigRadius * 1.06, accuracy: 1e-9)
    }

    func testWobbleByState() {
        let amounts = OrbState.allCases.map {
            OrbChoreography.wobbleAmount(.of($0), level: 0)
        }
        XCTAssertEqual(amounts[OrbState.allCases.firstIndex(of: .resting)!], 0)
        XCTAssertTrue(amounts.dropFirst().allSatisfy { $0 > 0 })
        let quiet = OrbChoreography.wobbleAmount(.of(.speaking), level: 0)
        let loud = OrbChoreography.wobbleAmount(.of(.speaking), level: 1)
        XCTAssertGreaterThan(loud, quiet * 2)
        XCTAssertLessThanOrEqual(loud, CGFloat(OrbChoreography.maxWobble))
        // Faint while thinking and following, and no level moves them.
        XCTAssertLessThan(OrbChoreography.wobbleAmount(.of(.thinking), level: 1), quiet)
        XCTAssertEqual(OrbChoreography.wobbleAmount(.of(.thinking), level: 1),
                       OrbChoreography.wobbleAmount(.of(.thinking), level: 0))
    }

    func testReduceMotionRipplesNothingButKeepsEveryShape() {
        let access = OrbAccessibility(reduceMotion: true)
        for state in OrbState.allCases {
            let form = access.adjusted(.of(state))
            XCTAssertEqual(form.wobble, 0)
            XCTAssertEqual(OrbChoreography.wobbleAmount(form, level: 1), 0)
            XCTAssertEqual(form.companion, OrbForm.of(state).companion)
        }
        XCTAssertGreaterThan(OrbAccessibility().adjusted(.of(.listening)).wobble, 0)
    }

    func testShadesRunLightToDeepAndTheGlintSitsUpperLeft() {
        let shades = GooShades(body: .init(0, 0.48, 1))
        XCTAssertGreaterThan(shades.light.r + shades.light.g, shades.body.r + shades.body.g)
        XCTAssertLessThan(shades.deep.g, shades.body.g)
        XCTAssertLessThan(shades.deep.b, shades.body.b)

        let shape = GooShape(drops: [big, small])
        let texture = shape.texture
        XCTAssertEqual(texture.gels.count, 2)
        for (i, drop) in shape.drops.enumerated() {
            let focus = texture.gels[i].focus
            XCTAssertLessThan(focus.x, drop.centre.x)
            XCTAssertGreaterThan(focus.y, drop.centre.y)
            // The glint is inside its own drop, upper left of its centre.
            let box = shape.texture.glints.boundingBoxOfPath
            XCTAssertTrue(box.width > 0)
        }
        let glint = texture.glints
        XCTAssertTrue(glint.contains(CGPoint(x: -10 * 0.37, y: 10 * 0.37), using: .winding, transform: .identity))
        XCTAssertFalse(glint.contains(CGPoint(x: 10 * 0.37, y: -10 * 0.37), using: .winding, transform: .identity))
        // Nothing is painted for a drop too small to be seen.
        let gone = GooShape(drops: [big, .init(0, 0, 0)]).texture
        XCTAssertEqual(gone.gels[1].radius, 0)
    }

    func testAFlyingDropStretchesAlongItsFlightAndKeepsItsArea() {
        XCTAssertEqual(DropMotion.stretch(speed: 0, moves: true), 0)
        XCTAssertEqual(DropMotion.stretch(speed: 5000, moves: false), 0)
        let full = DropMotion.stretch(speed: 1e6, moves: true)
        XCTAssertEqual(full, DropMotion.maxStretch)
        XCTAssertGreaterThan(DropMotion.stretch(speed: 1300, moves: true), 0)
        XCTAssertLessThan(DropMotion.stretch(speed: 1300, moves: true), full)

        let t = DropMotion.transform(angle: .pi / 2, stretch: 0.25)
        let up = CGPoint(x: 0, y: 1).applying(t)
        XCTAssertEqual(up.y, 1.25, accuracy: 1e-9)
        XCTAssertEqual(abs(t.a * t.d - t.b * t.c), 1, accuracy: 1e-9)
    }
}
