import XCTest
@testable import GooCore

/// Goo's drops as one outline: circles, and a neck between two that are close.
final class GooShapeTests: XCTestCase {
    private func pair(gap: CGFloat) -> GooShape {
        let r: CGFloat = 0.2, s: CGFloat = 0.1
        return GooShape(drops: [.init(0, 0, r), .init(r + s + gap, 0, s)])
    }

    /// Close enough and there is a neck; far enough and there is not.
    func testABridgeFormsWhenDropsAreCloseAndNotWhenTheyAreFar() {
        XCTAssertEqual(pair(gap: 0).bridges.count, 1)
        XCTAssertEqual(pair(gap: -0.03).bridges.count, 1)
        XCTAssertTrue(pair(gap: 0.3).bridges.isEmpty)
        XCTAssertTrue(pair(gap: 1).bridges.isEmpty)
    }

    /// The icon's own gap is a gap: its two drops are not joined.
    func testTheIconsDropsAreNotJoined() {
        XCTAssertTrue(GooShape.icon.bridges.isEmpty)
    }

    /// The neck thins to nothing at the edge of its reach, so it lets go
    /// rather than snapping off.
    func testTheBridgeThinsAsTheDropsPartAndVanishesPastTheReach() {
        var last: CGFloat = 2
        for step in 0..<10 {
            guard let neck = pair(gap: CGFloat(step) * 0.005).bridges.first else { break }
            XCTAssertLessThanOrEqual(neck.strength, last)
            last = neck.strength
        }
        let reach = GooShape.defaultReach * 0.1
        XCTAssertEqual(
            GooShape.bridge(.init(0, 0, 0.2), .init(0.3 + reach * 0.999, 0, 0.1))?.strength ?? 0,
            0, accuracy: 0.01)
        XCTAssertNil(GooShape.bridge(.init(0, 0, 0.2), .init(0.3 + reach * 1.01, 0, 0.1)))
    }

    /// One drop inside another has no neck, and a drop with no size none.
    func testNoBridgeToAContainedOrVanishedDrop() {
        XCTAssertNil(GooShape.bridge(.init(0, 0, 0.2), .init(0.05, 0, 0.05)))
        XCTAssertNil(GooShape.bridge(.init(0, 0, 0.2), .init(0.3, 0, 0)))
    }

    /// The outline stays inside the window the drops are in: circles, and a
    /// neck that never bulges past them.
    func testTheOutlineStaysInsideTheDropsHull() {
        for gap in stride(from: CGFloat(-0.05), through: 0.06, by: 0.01) {
            let shape = pair(gap: gap)
            let hull = shape.drops.map {
                CGRect(x: $0.centre.x - $0.radius, y: $0.centre.y - $0.radius,
                       width: $0.radius * 2, height: $0.radius * 2)
            }.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -0.0001, dy: -0.0001)
            XCTAssertTrue(hull.contains(shape.path.boundingBoxOfPath), "gap \(gap)")
        }
    }

    /// Circles and necks all run the same way round, so where they overlap
    /// the fill is one shape and not a shape with holes.
    func testTheNeckAndTheDropsAreOneSolidShape() {
        let path = pair(gap: -0.02).path
        XCTAssertTrue(path.contains(CGPoint(x: 0, y: 0)))
        XCTAssertTrue(path.contains(CGPoint(x: 0.28, y: 0)))
        XCTAssertTrue(path.contains(CGPoint(x: 0.2, y: 0)))
        XCTAssertFalse(path.contains(CGPoint(x: 0.25, y: 0.2)))
    }

    /// No stray line joins one drop to the next: the outline of the icon is
    /// just two circles, and a stroke of it is nothing in the gap.
    func testTwoSeparateDropsHaveTheirOwnOutlinesOnly() {
        let path = GooShape.icon.path
        let stroke = path.copy(strokingWithWidth: 0.004, lineCap: .butt, lineJoin: .miter,
                               miterLimit: 1)
        let along = GooShape.bigRadius + (GooShape.pairDistance - GooShape.bigRadius
                                          - GooShape.smallRadius) / 2
        let mid = CGPoint(x: cos(GooShape.pairAngle) * along, y: sin(GooShape.pairAngle) * along)
        XCTAssertFalse(stroke.contains(mid))
        XCTAssertFalse(path.contains(mid))
    }

    /// The same drops give the same outline: nothing in it depends on when
    /// it is asked for.
    func testItIsDeterministic() {
        XCTAssertEqual(pair(gap: -0.01).path, pair(gap: -0.01).path)
        let a = OrbChoreography.rig(.orbiting, moves: true, elapsed: 0.37)
        let b = OrbChoreography.rig(.orbiting, moves: true, elapsed: 0.37)
        XCTAssertEqual(a.shape(scale: 26, centre: .zero).path,
                       b.shape(scale: 26, centre: .zero).path)
    }
}

/// Where the drops are, for every state at every moment.
final class OrbChoreographyTests: XCTestCase {
    private func everyMoment(_ body: (Companion, Double, GooRig) -> Void) {
        for companion in [Companion.tucked, .apart, .drifting, .orbiting, .budding, .away] {
            for step in 0..<600 {
                let t = Double(step) / 100
                let buds = (0..<GooRig.slots).map { i -> Double in
                    let age = (t - Double(i) * 0.45).truncatingRemainder(dividingBy: 1.35)
                    return age >= 0 && age < OrbChoreography.budSeconds ? age : .infinity
                }
                body(companion, t, OrbChoreography.rig(
                    companion, moves: true, elapsed: t, level: 1, buds: buds))
            }
        }
    }

    /// Nothing the drops do takes them further than the window is sized for.
    func testNothingReachesPastTheDeclaredReach() {
        everyMoment { companion, t, rig in
            for drop in rig.drops {
                let out = hypot(drop.centre.x, drop.centre.y) + drop.radius
                XCTAssertLessThanOrEqual(out, OrbChoreography.reach, "\(companion) at \(t)")
            }
        }
    }

    /// Holding still is holding still: no time in it.
    func testWithoutMotionTimeChangesNothing() {
        for companion in [Companion.drifting, .orbiting, .budding] {
            XCTAssertEqual(
                OrbChoreography.rig(companion, moves: false, elapsed: 0, level: 1),
                OrbChoreography.rig(companion, moves: false, elapsed: 3.7, level: 0))
        }
    }

    /// Thinking swings in to touch twice a lap and is apart otherwise.
    func testThinkingBridgesTwiceALap() {
        var bridged: [Bool] = []
        for step in 0..<1100 {
            let rig = OrbChoreography.rig(.orbiting, moves: true, elapsed: Double(step) / 1000)
            bridged.append(!GooShape(drops: rig.drops).bridges.isEmpty)
        }
        var runs = 0
        for (i, on) in bridged.enumerated() where on && (i == 0 || !bridged[i - 1]) { runs += 1 }
        XCTAssertEqual(runs, 2)
        // Brief: joined for well under half the lap.
        XCTAssertLessThan(Double(bridged.filter { $0 }.count) / Double(bridged.count), 0.45)
    }

    /// One lap comes back to where it began.
    func testThinkingIsOneLapInAboutASecondAndABit() {
        let start = OrbChoreography.rig(.orbiting, moves: true, elapsed: 0)
        let lap = OrbChoreography.rig(.orbiting, moves: true, elapsed: OrbChoreography.orbitSeconds)
        XCTAssertEqual(start.smalls[0].centre.x, lap.smalls[0].centre.x, accuracy: 0.0001)
        XCTAssertEqual(start.smalls[0].centre.y, lap.smalls[0].centre.y, accuracy: 0.0001)
        XCTAssertEqual(OrbChoreography.orbitSeconds, 1.1, accuracy: 0.2)
    }

    /// A droplet stuck to the big drop reads as a speech bubble: while
    /// listening they touch only briefly, and held still not at all.
    func testListeningTouchesBrieflyAndNeverWhenHeld() {
        var joined = 0
        let steps = 2200
        for step in 0..<steps {
            let t = Double(step) / 1000
            let rig = OrbChoreography.rig(.drifting, moves: true, elapsed: t)
            if !GooShape(drops: rig.drops).bridges.isEmpty { joined += 1 }
        }
        XCTAssertLessThanOrEqual(Double(joined) / Double(steps), 0.15)
        let held = OrbChoreography.rig(.drifting, moves: false, elapsed: 0)
        XCTAssertTrue(GooShape(drops: held.drops).bridges.isEmpty)
    }

    /// The big drop swells with the voice while listening.
    func testTheBigDropSwellsWithTheLevel() {
        let quiet = OrbChoreography.rig(.drifting, moves: true, elapsed: 0.1, level: 0)
        let loud = OrbChoreography.rig(.drifting, moves: true, elapsed: 0.1, level: 1)
        XCTAssertGreaterThan(loud.big.radius, quiet.big.radius)
    }

    /// The settle overshoots once, a little, and arrives.
    func testSettleOvershootsOnceGently() {
        var peak = 0.0
        var lowestAfter = 1.0
        for step in 1...1000 {
            let now = OrbChoreography.settle(Double(step) / 1000)
            if now > peak { peak = now } else { lowestAfter = min(lowestAfter, now) }
        }
        XCTAssertGreaterThan(peak, 1.01)
        XCTAssertLessThan(peak, 1.08)
        // And no second bounce worth seeing.
        XCTAssertGreaterThan(lowestAfter, 0.99)
        XCTAssertEqual(OrbChoreography.settle(1), 1)
    }

    func testBlendingRigsGoesFromOneToTheOther() {
        let a = OrbChoreography.rig(.tucked, moves: false, elapsed: 0)
        let b = OrbChoreography.rig(.apart, moves: false, elapsed: 0)
        XCTAssertEqual(GooRig.blend(a, b, 0).numbers, a.numbers)
        XCTAssertEqual(GooRig.blend(a, b, 1).numbers, b.numbers)
        // The small drop grows out of the big one.
        XCTAssertEqual(GooRig.blend(a, b, 0.5).smalls[0].radius, b.smalls[0].radius / 2,
                       accuracy: 0.0001)
    }
}

/// Speaking buds on the words.
final class SpeechBudsTests: XCTestCase {
    private func alive(_ buds: SpeechBuds) -> Int { buds.ages.filter { $0.isFinite }.count }

    func testARiseInTheLevelBuds() {
        var buds = SpeechBuds()
        buds.observe(level: 0.3)
        XCTAssertEqual(alive(buds), 1)
        buds.advance(by: 0.2)
        buds.observe(level: 0.31)
        XCTAssertEqual(alive(buds), 1)
        buds.observe(level: 0.9)
        XCTAssertEqual(alive(buds), 2)
    }

    func testAJitteryLevelDoesNotShowerBuds() {
        var buds = SpeechBuds()
        buds.observe(level: 0.9)
        buds.advance(by: 0.01)
        buds.observe(level: 0.3)
        buds.observe(level: 0.9)
        XCTAssertEqual(alive(buds), 1)
    }

    func testBudsExpireAndTheVoiceBudsSlowlyEvenWithoutRises() {
        var buds = SpeechBuds()
        buds.bud()
        for _ in 0..<100 { buds.advance(by: 0.01) }
        XCTAssertGreaterThanOrEqual(alive(buds), 1)
        XCTAssertLessThanOrEqual(alive(buds), 2)
    }
}
