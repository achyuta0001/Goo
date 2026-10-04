import XCTest
@testable import GooCore

/// Whether Goo needs a menu bar item, from which displays have a notch.
///
/// It used to be decided once at launch from "is there a notch anywhere".
/// Launched with the lid open and then docked with it shut, Goo had no notch
/// panel and no menu bar item — no interface at all but the chord.
final class MenuBarItemTests: XCTestCase {
    /// The case the notch panel was built for: it is the whole interface, and
    /// a second copy of it in the menu bar is clutter.
    func testALaptopOnItsOwnLivesInTheNotch() {
        XCTAssertFalse(MenuBarItem.wanted(displaysHaveNotch: [true]))
    }

    /// Working on the monitor, the notch is on another screen entirely.
    func testALaptopWithAMonitorAlsoGetsTheMenuBar() {
        XCTAssertTrue(MenuBarItem.wanted(displaysHaveNotch: [true, false]))
    }

    /// Lid shut: the built-in display, and its notch, are gone.
    func testADockedLaptopWithTheLidShutGetsTheMenuBar() {
        XCTAssertTrue(MenuBarItem.wanted(displaysHaveNotch: [false]))
    }

    func testAMacWithNoNotchAnywhereGetsTheMenuBar() {
        XCTAssertTrue(MenuBarItem.wanted(displaysHaveNotch: [false, false]))
    }

    /// Mid-reconfiguration the screen list can be briefly empty. An item that
    /// is not needed costs a few points of menu bar; one that is missing
    /// leaves nothing to click.
    func testNoDisplaysAtAllErrsTowardsAnItem() {
        XCTAssertTrue(MenuBarItem.wanted(displaysHaveNotch: []))
    }
}
