import XCTest
@testable import GooCore

final class DockPresenceTests: XCTestCase {
    func testAtRestThereIsNoDockIcon() {
        XCTAssertFalse(DockPresence().showsInDock)
    }

    func testTheIconStaysUntilTheLastWindowCloses() {
        var dock = DockPresence()
        XCTAssertTrue(dock.opened("dashboard"))
        XCTAssertTrue(dock.opened("welcome"))
        XCTAssertTrue(dock.closed("dashboard"))
        XCTAssertFalse(dock.closed("welcome"))
    }

    func testOpeningTheSameWindowTwiceNeedsOneClose() {
        // A second "Open Dashboard" raises the window it already has.
        var dock = DockPresence()
        _ = dock.opened("dashboard")
        _ = dock.opened("dashboard")
        XCTAssertFalse(dock.closed("dashboard"))
    }

    func testClosingSomethingNeverOpenedChangesNothing() {
        var dock = DockPresence()
        XCTAssertFalse(dock.closed("welcome"))
    }
}
