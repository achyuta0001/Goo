import XCTest
@testable import GooCore

/// What went up with a turn, in a line.
///
/// The four combinations of `screenshotWanted` and `screenshotSent` are the
/// point of this. Three of them were indistinguishable in the log until
/// 2026-09-17, and the one that matters most — the rule saying no and a guard
/// taking a picture anyway — was every single turn on record without anybody
/// being able to see it.
final class TurnSummaryTests: XCTestCase {
    private func turn(
        wanted: Bool? = nil, sent: Bool? = nil,
        elements: Int? = nil, menus: Int? = nil, listed: Bool? = nil
    ) -> Turn {
        var turn = Turn(
            heard: "where is the export button", appName: "Obsidian",
            elementCount: elements, menuCount: menus, screenshotSent: sent)
        turn.screenshotWanted = wanted
        turn.menusListed = listed
        return turn
    }

    // MARK: - The picture, and which judgement decided

    func testARuleAndAPictureThatAgree() {
        XCTAssertEqual(TurnSummary.picture(for: turn(wanted: true, sent: true)), "picture sent")
    }

    func testTheRuleSaidNoAndAGuardTookOneAnyway() {
        let line = TurnSummary.picture(for: turn(wanted: false, sent: true))
        XCTAssertTrue(line.contains("picture sent"), line)
        XCTAssertTrue(line.contains("guard"), "the line must name what overruled the rule")
        XCTAssertTrue(line.contains("the rule said no"), line)
    }

    func testWithheldByTheRule() {
        let line = TurnSummary.picture(for: turn(wanted: false, sent: false))
        XCTAssertTrue(line.hasPrefix("no picture"), line)
        XCTAssertTrue(line.contains("withheld by the rule"), line)
    }

    func testTheRuleAskedForOneAndNoneArrived() {
        // Screen recording off, or a capture that failed: the answer was
        // composed blind about a question the rule read as being about the
        // screen. Not the same fact as withholding, and it must not read as
        // one.
        let line = TurnSummary.picture(for: turn(wanted: true, sent: false))
        XCTAssertTrue(line.hasPrefix("no picture"), line)
        XCTAssertFalse(line.contains("withheld"), line)
        XCTAssertTrue(line.contains("none arrived"), line)
    }

    func testATurnOlderThanTheFieldsSaysSoRatherThanNo() {
        // The transcript is a ring buffer and holds turns written before
        // either field existed. "No picture" would be a claim about them
        // that nothing recorded.
        XCTAssertEqual(TurnSummary.picture(for: turn()), "picture not recorded")
        XCTAssertEqual(
            TurnSummary.picture(for: turn(wanted: true)), "picture not recorded",
            "a rule verdict with no outcome beside it is still not an outcome")
    }

    func testAnOutcomeWithNoRuleVerdictIsStatedPlainly() {
        XCTAssertEqual(TurnSummary.picture(for: turn(sent: true)), "picture sent")
        XCTAssertEqual(TurnSummary.picture(for: turn(sent: false)), "no picture")
    }

    // MARK: - What was described instead

    func testTheLineCarriesTheCountsAfterThePicture() {
        let line = TurnSummary.line(
            for: turn(wanted: true, sent: true, elements: 12, menus: 90, listed: true))
        XCTAssertEqual(line, "picture sent · 12 controls · 90 menus, listed")
    }

    func testMenusPointedBackAtRatherThanSpelledOut() {
        let line = TurnSummary.line(
            for: turn(wanted: true, sent: true, elements: 12, menus: 90, listed: false))
        XCTAssertTrue(line.contains("90 menus, pointed back at"), line)
    }

    func testMenusWithNoVerdictAreJustCounted() {
        let line = TurnSummary.line(for: turn(sent: true, elements: 3, menus: 90))
        XCTAssertTrue(line.contains("90 menus"), line)
        XCTAssertFalse(line.contains("listed"), line)
        XCTAssertFalse(line.contains("pointed back at"), line)
    }

    func testNothingReadableIsStatedRatherThanCountedAsZero() {
        // What the briefing itself says out loud, and the reason an answer
        // could not point at anything.
        let line = TurnSummary.line(for: turn(sent: false, elements: 0, menus: 0))
        XCTAssertTrue(line.contains("no controls readable"), line)
        XCTAssertTrue(line.contains("no menus"), line)
    }

    func testOneOfSomethingReadsAsOne() {
        let line = TurnSummary.line(for: turn(sent: true, elements: 1, menus: 1, listed: true))
        XCTAssertTrue(line.contains("1 control ·"), line)
        XCTAssertTrue(line.contains("1 menu, listed"), line)
        XCTAssertFalse(line.contains("1 controls"), line)
    }

    func testCountsAbsentAltogetherLeaveTheLineToThePicture() {
        // An agent turn, or one that failed before the screen was read.
        XCTAssertEqual(TurnSummary.line(for: turn(wanted: false, sent: false)),
                       "no picture — withheld by the rule")
    }
}
