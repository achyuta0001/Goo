import XCTest
@testable import GooCore

/// First-run setup, one page at a time.
final class SetupFlowTests: XCTestCase {
    func testTheRestartPageIsOnlyThereWhileARestartWouldDoSomething() {
        XCTAssertFalse(SetupFlow.pages(for: SetupState()).contains(.restart))
        XCTAssertEqual(SetupFlow.pages(for: SetupState(restartNeeded: true)),
                       [.welcome, .hear, .see, .restart, .claude, .voice, .tryIt])
    }

    func testSeeingLeadsToRestartOnlyWhenNeeded() {
        XCTAssertEqual(SetupFlow.next(after: .see, in: SetupState()), .claude)
        XCTAssertEqual(SetupFlow.next(after: .see, in: SetupState(restartNeeded: true)), .restart)
        XCTAssertNil(SetupFlow.next(after: .tryIt, in: SetupState()))
    }

    func testBackSkipsARestartPageThatIsNotThere() {
        XCTAssertEqual(SetupFlow.previous(before: .claude, in: SetupState()), .see)
        XCTAssertEqual(SetupFlow.previous(before: .claude, in: SetupState(restartNeeded: true)), .restart)
        XCTAssertNil(SetupFlow.previous(before: .welcome, in: SetupState()))
    }

    func testPermissionPagesAreDoneWhenGrantedButWelcomeNeedsAPress() {
        let all = SetupState(hearGranted: true, seeGranted: true, claudeReady: true, voiceReady: true)
        XCTAssertTrue(SetupFlow.isDone(.hear, in: all))
        XCTAssertTrue(SetupFlow.isDone(.see, in: all))
        XCTAssertTrue(SetupFlow.isDone(.claude, in: all))
        XCTAssertFalse(SetupFlow.isDone(.welcome, in: all))
        XCTAssertFalse(SetupFlow.isDone(.tryIt, in: all))
        XCTAssertFalse(SetupFlow.isDone(.hear, in: SetupState()))
    }

    /// After the restart, the saved page is the restart page, which is gone
    /// in the new process: setup picks up at the page after it.
    func testResumingAfterTheRestartGoesOnToClaude() {
        XCTAssertEqual(SetupFlow.resume(saved: SetupPage.restart.rawValue, in: SetupState()), .claude)
    }

    func testResumingKeepsAPageThatStillApplies() {
        XCTAssertEqual(SetupFlow.resume(saved: SetupPage.voice.rawValue, in: SetupState()), .voice)
    }

    func testNothingSavedOrNonsenseStartsAtWelcome() {
        XCTAssertEqual(SetupFlow.resume(saved: nil, in: SetupState()), .welcome)
        XCTAssertEqual(SetupFlow.resume(saved: 99, in: SetupState()), .welcome)
    }

    func testPositionCountsThePagesShown() {
        let position = SetupFlow.position(of: .claude, in: SetupState())
        XCTAssertEqual(position.index, 3)
        XCTAssertEqual(position.count, 6)
    }
}
