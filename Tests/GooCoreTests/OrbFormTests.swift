import XCTest
@testable import GooCore

/// The orb's motion used to be constants applied once per frame, so how it
/// felt was a property of the frame rate.
final class OrbSpringTests: XCTestCase {
    /// Runs a spring from 100 to 0 at `hz` and reports where it is at each of
    /// `samples` seconds.
    private func positions(_ spring: OrbSpring, hz: Double, at samples: [Double]) -> [Double] {
        var position = 100.0, velocity = 0.0, time = 0.0
        let dt = 1 / hz
        var out: [Double] = []
        for sample in samples {
            while time + dt / 2 < sample {
                (position, velocity) = spring.step(
                    position: position, velocity: velocity, target: 0, dt: dt)
                time += dt
            }
            out.append(position)
        }
        return out
    }

    /// The whole point: 30, 60 and 120 Hz put the orb in the same place at
    /// the same moment.
    func testTheSameSpringMovesTheSameAtEveryFrameRate() {
        let samples = [0.1, 0.2, 0.3, 0.5]
        for spring in [OrbSpring.trail, .flight, .shape] {
            let at60 = positions(spring, hz: 60, at: samples)
            for hz in [30.0, 120.0] {
                let other = positions(spring, hz: hz, at: samples)
                for (a, b) in zip(at60, other) {
                    XCTAssertEqual(a, b, accuracy: 0.0001, "at \(hz) Hz")
                }
            }
        }
    }

    /// And therefore settles in the same time.
    func testSettleTimeDoesNotDependOnTheDisplay() {
        func settle(_ hz: Double) -> Double {
            var position = 100.0, velocity = 0.0, time = 0.0
            while abs(position) > 0.5 || abs(velocity) > 5 {
                (position, velocity) = OrbSpring.flight.step(
                    position: position, velocity: velocity, target: 0, dt: 1 / hz)
                time += 1 / hz
            }
            return time
        }
        // Within a frame of each other: the only difference left is which
        // frame first notices it has arrived.
        XCTAssertEqual(settle(60), settle(120), accuracy: 1.0 / 60)
        XCTAssertEqual(settle(60), settle(30), accuracy: 1.0 / 30)
    }

    /// Beside the pointer an overshoot reads as a bug.
    func testTheTrailNeverOvershootsThePointer() {
        var position = 100.0, velocity = 0.0
        for _ in 0..<240 {
            (position, velocity) = OrbSpring.trail.step(
                position: position, velocity: velocity, target: 0, dt: 1.0 / 120)
            XCTAssertGreaterThanOrEqual(position, -0.000001)
        }
        XCTAssertEqual(position, 0, accuracy: 0.01)
    }

    /// A flight lands with a small overshoot — enough to say "here", never a
    /// bounce.
    func testTheFlightOvershootsALittle() {
        var position = 100.0, velocity = 0.0, lowest = 100.0
        for _ in 0..<240 {
            (position, velocity) = OrbSpring.flight.step(
                position: position, velocity: velocity, target: 0, dt: 1.0 / 120)
            lowest = min(lowest, position)
        }
        XCTAssertLessThan(lowest, 0)
        XCTAssertGreaterThan(lowest, -15)
    }

    /// A hitch in the run loop is a long frame, not a different physics: one
    /// quarter-second step lands where fifteen short ones do.
    func testAHitchIsJustALongFrame() {
        let long = OrbSpring.flight.step(position: 100, velocity: 0, target: 0, dt: 0.25)
        var position = 100.0, velocity = 0.0
        for _ in 0..<15 {
            (position, velocity) = OrbSpring.flight.step(
                position: position, velocity: velocity, target: 0, dt: 0.25 / 15)
        }
        XCTAssertEqual(long.position, position, accuracy: 0.0001)
        XCTAssertEqual(long.velocity, velocity, accuracy: 0.001)
    }

    func testASpringValueSettlesOnItsTarget() {
        var gap = SpringValue(0, spring: .shape)
        gap.target = 0.18
        for _ in 0..<120 { gap.advance(by: 1.0 / 60) }
        XCTAssertEqual(gap.value, 0.18, accuracy: 0.001)
        XCTAssertTrue(gap.isSettled)
    }
}

/// State is carried by what the drops do, not by what colour they are.
final class OrbFormTests: XCTestCase {
    /// A grayscale recording of a turn has to tell every state apart.
    func testNoTwoStatesNeedColourToBeToldApart() {
        let silhouettes = OrbState.allCases.map { OrbForm.of($0).silhouette }
        XCTAssertEqual(Set(silhouettes).count, OrbState.allCases.count, "\(silhouettes)")
    }

    /// Even with Reduce Motion on, when nothing orbits, drifts or buds.
    func testStatesStayDistinctUnderReduceMotion() {
        let still = OrbAccessibility(reduceMotion: true)
        let silhouettes = OrbState.allCases.map { still.adjusted(OrbForm.of($0)).silhouette }
        XCTAssertEqual(Set(silhouettes).count, OrbState.allCases.count, "\(silhouettes)")
    }

    /// And the drops themselves differ, not just the labels: no two states
    /// draw the same picture when held still.
    func testEveryStateHasItsOwnStillArrangement() {
        let still = OrbAccessibility(reduceMotion: true)
        let pictures = OrbState.allCases.map { state -> [Double] in
            let form = still.adjusted(OrbForm.of(state))
            return OrbChoreography.rig(form.companion, moves: form.moves, elapsed: 0).numbers
        }
        XCTAssertEqual(Set(pictures.map { $0.map { ($0 * 1000).rounded() } }).count,
                       OrbState.allCases.count)
    }

    /// Listening is the state most worth being sure of; it has a signature of
    /// its own rather than being "resting, but brighter".
    func testListeningHasASignatureOfItsOwn() {
        let listening = OrbForm.of(.listening)
        XCTAssertTrue(listening.swells)
        XCTAssertTrue(listening.lit)
        XCTAssertEqual(listening.companion, .drifting)
    }

    /// The mark shows up in the product: following is the icon — the small
    /// drop apart from the big one — and pointing is the small drop gone.
    func testTheDropsAreTheMark() {
        XCTAssertEqual(OrbForm.of(.resting).companion, .tucked)
        XCTAssertEqual(OrbForm.of(.following).companion, .apart)
        XCTAssertFalse(OrbForm.of(.following).moves)
        XCTAssertEqual(OrbForm.of(.pointing).companion, .away)
        XCTAssertTrue(OrbForm.of(.pointing).lit)
        XCTAssertEqual(OrbForm.of(.speaking).companion, .budding)
        XCTAssertEqual(OrbForm.of(.thinking).companion, .orbiting)
    }

    /// Following and thinking both have a small drop beside the big one; they
    /// must still be different shapes in a still frame: apart, and joined.
    func testThinkingIsJoinedWhereFollowingIsApart() {
        let following = OrbChoreography.rig(.apart, moves: false, elapsed: 0)
        let thinking = OrbChoreography.rig(.orbiting, moves: false, elapsed: 0)
        XCTAssertTrue(GooShape(drops: following.drops).bridges.isEmpty)
        XCTAssertEqual(GooShape(drops: thinking.drops).bridges.count, 1)
        XCTAssertTrue(OrbForm.of(.thinking).moves)
    }

    /// At rest the orb is still. Perpetual motion beside the pointer is what
    /// made it read as a gadget.
    func testRestingIsStill() {
        let resting = OrbForm.of(.resting)
        XCTAssertFalse(resting.moves)
        XCTAssertFalse(resting.swells)
        XCTAssertTrue(resting.quiet)
    }
}

/// Reduce Motion, Increase Contrast and Reduce Transparency.
final class OrbAccessibilityTests: XCTestCase {
    func testReduceMotionStopsEveryMovementAndKeepsEveryShape() {
        let settings = OrbAccessibility(reduceMotion: true)
        for state in OrbState.allCases {
            let form = settings.adjusted(OrbForm.of(state))
            XCTAssertFalse(form.moves, "\(state)")
            XCTAssertFalse(form.swells, "\(state)")
            XCTAssertEqual(form.companion, OrbForm.of(state).companion, "\(state)")
        }
        XCTAssertEqual(settings.flight, .fade)
        XCTAssertFalse(settings.landingRipple)
        XCTAssertFalse(settings.dropsMove)
        XCTAssertFalse(settings.settleOvershoot)
        XCTAssertFalse(settings.trails)
    }

    func testByDefaultTheOrbMoves() {
        let settings = OrbAccessibility()
        XCTAssertEqual(settings.flight, .spring)
        XCTAssertTrue(settings.landingRipple)
        XCTAssertEqual(settings.haloOpacity, 0.85, accuracy: 0.0001)
        XCTAssertGreaterThan(settings.shadowOpacity, 0)
        XCTAssertEqual(settings.adjusted(OrbForm.of(.thinking)), OrbForm.of(.thinking))
    }

    func testIncreaseContrastLiftsTheDimStatesAndThickensTheHalo() {
        let settings = OrbAccessibility(increaseContrast: true)
        for state in OrbState.allCases {
            XCTAssertGreaterThanOrEqual(
                settings.adjusted(OrbForm.of(state)).strength, OrbAccessibility.contrastFloor)
        }
        XCTAssertEqual(settings.haloOpacity, 1)
        for state in OrbState.allCases {
            let form = OrbForm.of(state)
            XCTAssertGreaterThan(settings.haloScale(for: form),
                                 OrbAccessibility().haloScale(for: form), "\(state)")
        }
        XCTAssertGreaterThanOrEqual(
            settings.restingStrength(pointerStillFor: 60), OrbAccessibility.contrastFloor)
    }

    func testReduceTransparencyMakesTheHaloSolidAndDropsTheShadow() {
        let settings = OrbAccessibility(reduceTransparency: true)
        XCTAssertEqual(settings.haloOpacity, 1)
        XCTAssertEqual(settings.shadowOpacity, 0)
        XCTAssertGreaterThan(OrbAccessibility().shadowOpacity, 0)
    }

    /// The resting orb is the quiet grey drop, the weakest on busy content, so
    /// its halo is a little heavier than any other state's.
    func testTheRestingHaloIsHeavierThanTheRest() {
        let settings = OrbAccessibility()
        let resting = settings.haloScale(for: OrbForm.of(.resting))
        for state in OrbState.allCases where state != .resting {
            XCTAssertGreaterThan(resting, settings.haloScale(for: OrbForm.of(state)), "\(state)")
        }
        XCTAssertEqual(settings.haloScale(for: OrbForm.of(.listening)), 1)
    }

    /// Beside the pointer all day, the orb steps back while the pointer rests
    /// and comes up again when it moves.
    func testTheRestingOrbFadesWhileThePointerIsStill() {
        let settings = OrbAccessibility()
        let moving = settings.restingStrength(pointerStillFor: 0)
        XCTAssertEqual(moving, OrbForm.of(.resting).strength, accuracy: 0.0001)
        XCTAssertEqual(settings.restingStrength(pointerStillFor: OrbAccessibility.fadeAfter),
                       moving, accuracy: 0.0001)
        XCTAssertEqual(settings.restingStrength(pointerStillFor: 30),
                       OrbAccessibility.stillStrength, accuracy: 0.0001)
        // Monotonic on the way down: no flicker in the middle of the fade.
        var previous = moving
        for tenth in 0...60 {
            let now = settings.restingStrength(pointerStillFor: Double(tenth) / 10)
            XCTAssertLessThanOrEqual(now, previous + 0.000001)
            previous = now
        }
    }
}

/// The speaking buds ride Goo's voice, not the microphone.
final class SpeechLevelTests: XCTestCase {
    func testDecibelsMapOntoZeroToOne() {
        XCTAssertEqual(SpeechLevel.fromDecibels(-160), 0)
        XCTAssertEqual(SpeechLevel.fromDecibels(0), 1)
        XCTAssertEqual(SpeechLevel.fromDecibels(-.infinity), 0)
        XCTAssertEqual(SpeechLevel.fromDecibels(.nan), 0)
        XCTAssertGreaterThan(SpeechLevel.fromDecibels(-12), SpeechLevel.fromDecibels(-30))
    }

    func testAWordPulsesAndDecaysToAFloor() {
        let onset = SpeechLevel.wordPulse(secondsSinceWord: 0)
        let later = SpeechLevel.wordPulse(secondsSinceWord: 0.3)
        let long = SpeechLevel.wordPulse(secondsSinceWord: 5)
        XCTAssertGreaterThan(onset, later)
        XCTAssertGreaterThan(later, long)
        XCTAssertEqual(long, 0.3, accuracy: 0.001)
        XCTAssertLessThanOrEqual(onset, 1)
    }

    func testFlatteningKeepsAHueOverAGreyBackground() {
        let blue = CGColor(srgbRed: 0, green: 0.5, blue: 1, alpha: 0.5)
        let grey = CGColor(gray: 1, alpha: 1)
        let flat = blue.flattened(over: grey).converted(
            to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)!
        let c = flat.components!
        XCTAssertEqual(flat.alpha, 1)
        XCTAssertEqual(c[0], 0.5, accuracy: 0.01)
        XCTAssertEqual(c[1], 0.75, accuracy: 0.01)
        XCTAssertEqual(c[2], 1, accuracy: 0.01)
        let opaque = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        XCTAssertEqual(opaque.flattened(over: grey), opaque)
    }
}

/// The mark at glyph size has to fit the square it is given, in every motion
/// and at every moment — a menu bar item that clips reads as broken.
final class GooMarkTests: XCTestCase {
    func testTheMarkFitsItsSquareWhateverItIsDoing() {
        let side: CGFloat = 16
        let centre = CGPoint(x: 8, y: 8)
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        for motion in [GooMark.Motion.still, .merging, .orbiting, .budding] {
            for hundredth in 0..<400 {
                let mark = GooMark.drawing(
                    centre: centre, side: side, motion: motion, elapsed: Double(hundredth) / 100)
                XCTAssertTrue(square.contains(mark.boundingBoxOfPath), "\(motion) at \(hundredth)")
            }
        }
    }

    /// Still means still: an idle menu bar item draws the same picture forever.
    func testTheStillMarkDoesNotChangeOverTime() {
        let first = GooMark.drawing(centre: .zero, side: 16, motion: .still, elapsed: 0)
        let later = GooMark.drawing(centre: .zero, side: 16, motion: .still, elapsed: 7.3)
        XCTAssertEqual(first.boundingBoxOfPath, later.boundingBoxOfPath)
    }

    /// At sixteen points the two drops have a clear gap between them: a
    /// narrow one closes and the mark becomes a lump.
    func testTheStillMarkIsTwoDropsWithAGap() {
        let side: CGFloat = 16
        let rig = OrbChoreography.rig(.apart, moves: false, elapsed: 0, proportions: .glyph)
        let shape = rig.shape(scale: side * GooMark.fit, centre: .zero)
        XCTAssertTrue(shape.bridges.isEmpty)
        let gap = hypot(rig.smalls[0].centre.x - rig.big.centre.x,
                        rig.smalls[0].centre.y - rig.big.centre.y)
            - rig.big.radius - rig.smalls[0].radius
        XCTAssertGreaterThan(gap * side * GooMark.fit, 1)
    }

    /// The motions are different pictures, so the menu bar says which state.
    func testTheMotionsAreDifferentPictures() {
        let boxes = [GooMark.Motion.still, .merging, .orbiting, .budding].map {
            GooMark.drawing(centre: .zero, side: 16, motion: $0, elapsed: 0.3).boundingBoxOfPath
        }
        XCTAssertEqual(Set(boxes.map { "\($0)" }).count, boxes.count)
    }
}
