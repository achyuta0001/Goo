import XCTest
@testable import GooCore

/// Where the agent orbs sit, kept out of the view for the reason every other
/// piece of arithmetic on this project is: it has properties worth asserting,
/// and a rectangle that is wrong by half its own height looks fine on a small
/// orb and lands off-screen on a stack of them.
final class OrbDockTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let orb = CGSize(width: 28, height: 28)

    func testASingleOrbSitsAgainstTheRightEdgeVerticallyCentred() {
        let origin = OrbDock.place(index: 0, of: 1, orbSize: orb, in: screen, inset: 16)
        XCTAssertEqual(origin.x, 1512 - 16 - 28, accuracy: 0.01)
        XCTAssertEqual(origin.y, (982 - 28) / 2, accuracy: 0.01)
    }

    /// A stack stays centred as a whole rather than growing downwards from the
    /// first one, so adding an agent does not move the screen's balance.
    func testAStackIsCentredAsAWhole() {
        let first = OrbDock.place(index: 0, of: 3, orbSize: orb, in: screen, inset: 16)
        let last = OrbDock.place(index: 2, of: 3, orbSize: orb, in: screen, inset: 16)
        XCTAssertEqual((first.y + last.y) / 2, (982 - 28) / 2, accuracy: 0.01)
        XCTAssertGreaterThan(first.y, last.y, "later orbs sit below earlier ones")
    }

    /// Everything drawn has to stay on the screen it was placed on — the same
    /// property `OrbGeometry` asserts about the window, one level up.
    func testAStackTooTallForTheScreenIsStillOnIt() {
        for count in [1, 5, 40] {
            for index in 0..<count {
                let origin = OrbDock.place(
                    index: index, of: count, orbSize: orb, in: screen, inset: 16)
                XCTAssertGreaterThanOrEqual(origin.y, screen.minY, "orb \(index) of \(count)")
                XCTAssertLessThanOrEqual(origin.y + orb.height, screen.maxY,
                                         "orb \(index) of \(count)")
            }
        }
    }

    /// A screen whose origin is not zero — a second display sitting to the
    /// right — must not put the orbs on the first one.
    func testItPlacesOnTheScreenItWasGiven() {
        let secondary = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let origin = OrbDock.place(index: 0, of: 1, orbSize: orb, in: secondary, inset: 16)
        XCTAssertEqual(origin.x, 1512 + 1920 - 16 - 28, accuracy: 0.01)
    }

    /// The first orb (index 0) is at the top of the stack, which has the greatest y
    /// in AppKit coordinates. This test cannot be satisfied by an inverted
    /// implementation.
    func testTheFirstOrbHasTheGreatestYInTheStack() {
        let count = 5
        let first = OrbDock.place(index: 0, of: count, orbSize: orb, in: screen, inset: 16)
        for index in 1..<count {
            // Not `orb`: that name is the size in this file, and shadowing it
            // with a position inside a call that also passes `orbSize: orb`
            // reads as though the size were the thing being placed. The same
            // shape was renamed out of `CursorHUD.tick` in this range.
            let placed = OrbDock.place(index: index, of: count, orbSize: orb, in: screen, inset: 16)
            XCTAssertGreaterThan(
                first.y, placed.y, "orb 0 should be higher (greater y) than orb \(index)")
        }
    }
}
