import XCTest
@testable import GooCore

final class SidebarDayTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour))!
    }

    func testRecencyBuckets() {
        let now = date(27, 22)
        XCTAssertEqual(SidebarDay.of(date(27, 0), now: now, calendar: calendar), .today)
        XCTAssertEqual(SidebarDay.of(date(26, 23), now: now, calendar: calendar), .yesterday)
        XCTAssertEqual(SidebarDay.of(date(21, 9), now: now, calendar: calendar), .thisWeek)
        XCTAssertEqual(SidebarDay.of(date(19, 9), now: now, calendar: calendar), .earlier)
    }

    func testHeadingsAreInOrderOfRecency() {
        XCTAssertEqual(SidebarDay.allCases.sorted(), [.today, .yesterday, .thisWeek, .earlier])
    }
}
