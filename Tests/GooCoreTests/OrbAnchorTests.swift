import XCTest
@testable import GooCore

/// Where a stack of agent orbs lives.
///
/// `OrbDock.place` computed `screen.maxX - inset`, so the right edge was not
/// a preference — it was arithmetic. An orb that covers the thing somebody is
/// working on has no answer today but "move the window".
final class OrbAnchorTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    func testTheDefaultIsWhereOrbsHaveAlwaysBeen() {
        // Nobody's orbs move because this shipped.
        XCTAssertEqual(OrbAnchor.default.edge, .right)
        XCTAssertEqual(OrbAnchor.default.fraction, 0.5, accuracy: 0.001)
    }

    func testADropSnapsToTheNearerEdge() {
        XCTAssertEqual(OrbAnchor.nearest(to: CGPoint(x: 1400, y: 500), in: screen).edge, .right)
        XCTAssertEqual(OrbAnchor.nearest(to: CGPoint(x: 80, y: 500), in: screen).edge, .left)
    }

    func testADropKeepsHowFarDownTheEdgeItWas() {
        let anchor = OrbAnchor.nearest(to: CGPoint(x: 1400, y: 736), in: screen)
        // 736 of 982 measured from the bottom, which is three quarters up.
        XCTAssertEqual(anchor.fraction, 0.75, accuracy: 0.01)
    }

    func testADropOutsideTheScreenIsClampedRatherThanRefused() {
        // A drag can end past the edge, and an orb nobody can see is the same
        // as no orb — the rule `OrbDock` already applies to a tall stack.
        let high = OrbAnchor.nearest(to: CGPoint(x: 1400, y: 5000), in: screen)
        XCTAssertEqual(high.fraction, 1.0, accuracy: 0.001)
        let low = OrbAnchor.nearest(to: CGPoint(x: 1400, y: -200), in: screen)
        XCTAssertEqual(low.fraction, 0.0, accuracy: 0.001)
    }

    func testAnAnchorSurvivesBeingWrittenDown() {
        let anchor = OrbAnchor(edge: .left, fraction: 0.25)
        XCTAssertEqual(anchor.storedValue, "left:0.25")
        XCTAssertEqual(OrbAnchor(stored: "left:0.25"), anchor)
    }

    func testRubbishInDefaultsIsIgnoredRatherThanTrusted() {
        // A defaults value written by hand, or left behind by an older
        // version, must not put orbs somewhere nobody can find them.
        XCTAssertNil(OrbAnchor(stored: ""))
        XCTAssertNil(OrbAnchor(stored: "sideways:0.5"))
        XCTAssertNil(OrbAnchor(stored: "left:banana"))
    }

    func testTheRightEdgeAtTheMiddlePlacesOrbsWhereTheyAreToday() {
        // Against literals, not against `OrbDock.place` — `place` now calls
        // this method, so comparing the two only proved the delegation
        // forwards its arguments. These are the numbers the old body
        // computed: x = 1512 - 16 - 38, and a three-orb stack centred on
        // 982/2 with a 1.6x step, top orb first.
        let anchored = OrbAnchor.default.origin(
            index: 0, of: 3, orbSize: CGSize(width: 38, height: 38),
            in: screen, inset: 16)
        XCTAssertEqual(anchored.x, 1458, accuracy: 0.01)
        XCTAssertEqual(anchored.y, 532.8, accuracy: 0.01)
    }

    func testTheLeftEdgeIsInsetFromTheLeft() {
        let size = CGSize(width: 38, height: 38)
        let origin = OrbAnchor(edge: .left, fraction: 0.5).origin(
            index: 0, of: 1, orbSize: size, in: screen, inset: 16)
        XCTAssertEqual(origin.x, 16, accuracy: 0.001)
    }
}
