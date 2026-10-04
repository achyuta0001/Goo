import CoreGraphics
import XCTest
@testable import GooCore

/// The target an agent orb is dropped on to put it away.
final class OrbDismissZoneTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testItSitsCentredNearTheBottomOfTheScreen() {
        let zone = OrbDismissZone.frame(in: screen)
        XCTAssertEqual(zone.midX, screen.midX, accuracy: 0.5)
        XCTAssertLessThan(zone.maxY, screen.midY)
        XCTAssertGreaterThan(zone.minY, screen.minY, "clear of the bottom edge, not touching it")
    }

    func testItFollowsTheScreenItIsOn() {
        let second = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        let zone = OrbDismissZone.frame(in: second)
        XCTAssertTrue(second.contains(zone))
        XCTAssertEqual(zone.midX, second.midX, accuracy: 0.5)
    }

    func testADropOnTheTargetCounts() {
        let zone = OrbDismissZone.frame(in: screen)
        XCTAssertTrue(OrbDismissZone.contains(CGPoint(x: zone.midX, y: zone.midY), in: screen))
    }

    /// A little forgiving: an orb carried to the target and let go at its
    /// edge was meant for it.
    func testADropJustOutsideTheEdgeStillCounts() {
        let zone = OrbDismissZone.frame(in: screen)
        XCTAssertTrue(OrbDismissZone.contains(CGPoint(x: zone.maxX + 8, y: zone.midY), in: screen))
    }

    /// Moving an orb to another edge is the other thing a drag does, and it
    /// must never be read as putting it away.
    func testADropAtAScreenEdgeDoesNotCount() {
        for point in [CGPoint(x: screen.maxX - 20, y: screen.midY),
                      CGPoint(x: screen.minX + 20, y: screen.midY),
                      CGPoint(x: screen.midX, y: screen.maxY - 20)] {
            XCTAssertFalse(OrbDismissZone.contains(point, in: screen), "\(point)")
        }
    }

    /// Dropping a running agent stops it, which cannot be undone; the target
    /// says so before the hand lets go.
    func testTheLabelSaysWhatTheDropWillDo() {
        XCTAssertEqual(OrbDismissZone.label(running: false), "Dismiss")
        XCTAssertEqual(OrbDismissZone.label(running: true), "Stop and dismiss")
    }
}
