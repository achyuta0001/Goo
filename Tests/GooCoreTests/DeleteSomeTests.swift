import XCTest
@testable import GooCore

final class DeleteConversationsTests: XCTestCase {
    /// Two conversations: an older one with a picture, and the current one.
    private func log() -> (SessionLog, old: UUID, current: UUID) {
        let log = SessionLog(fileURL: nil)
        let first = log.startTurn(heard: "old question", appName: "Safari", windowTitle: nil)
        log.update(first) { $0.screenshotFile = "old.jpg" }
        let old = log.currentConversation
        log.startNewConversation()
        log.startTurn(heard: "new question", appName: "Mail", windowTitle: nil)
        return (log, old, log.currentConversation)
    }

    func testDeletingOneConversationKeepsTheOthers() {
        let (log, old, current) = log()
        let result = log.deleteConversations([old])
        XCTAssertEqual(log.turns.map(\.heard), ["new question"])
        XCTAssertEqual(log.currentConversation, current)
        XCTAssertFalse(result.deletedCurrent)
        // The picture goes with the turn that took it.
        XCTAssertEqual(result.screenshots, ["old.jpg"])
    }

    func testDeletingTheCurrentOneStartsAFreshOne() {
        // The model still remembers it until the session restarts, and a new
        // question must not join a group that no longer exists.
        let (log, _, current) = log()
        let result = log.deleteConversations([current])
        XCTAssertTrue(result.deletedCurrent)
        XCTAssertNotEqual(log.currentConversation, current)
        XCTAssertEqual(log.turns.map(\.heard), ["old question"])
    }

    func testDeletingSeveralAtOnce() {
        let (log, old, current) = log()
        _ = log.deleteConversations([old, current])
        XCTAssertTrue(log.turns.isEmpty)
    }

    func testTurnsFromBeforeConversationsExistedCanBeDeletedToo() {
        let (log, _, _) = log()
        log.update(log.turns.last!.id) { $0.conversationID = nil }
        _ = log.deleteConversations([SessionLog.legacyConversation])
        XCTAssertEqual(log.turns.map(\.heard), ["new question"])
    }
}

final class DeleteAgentRunsTests: XCTestCase {
    func testFinishedRunsGoAndRunningOnesStay() {
        // A running run has an orb on screen and an answer on its way.
        let log = SessionLog(fileURL: nil)
        let done = log.startAgentRun(task: "done", folder: "/tmp")
        log.finishAgentRun(done, output: "ok", failed: false)
        let running = log.startAgentRun(task: "running", folder: "/tmp")
        log.deleteAgentRuns([done, running])
        XCTAssertEqual(log.agentRuns.map(\.task), ["running"])
    }

    func testClearingFinishedRunsLeavesRunningOnes() {
        let log = SessionLog(fileURL: nil)
        let a = log.startAgentRun(task: "a", folder: "/tmp")
        log.finishAgentRun(a, output: "", failed: false)
        _ = log.startAgentRun(task: "b", folder: "/tmp")
        log.deleteAgentRuns(Set(log.agentRuns.map(\.id)))
        XCTAssertEqual(log.agentRuns.map(\.task), ["b"])
    }
}
