import XCTest
@testable import GooCore

/// Which model context has already been given which app's menu list.
///
/// Every test here is a way for the earlier copy to be gone while the flag
/// that replaced it said it was still there. They are the reason this is a
/// value with a test file and not a `String?` on the app delegate.
final class MenuMemoryTests: XCTestCase {
    private let context = UUID()

    private func remembering(app: String = "Terminal", contextID: UUID) -> MenuMemory {
        var memory = MenuMemory()
        memory.sent(app: app, contextID: contextID)
        return memory
    }

    private func mustRepeat(
        _ memory: MenuMemory, app: String = "Terminal", contextID: UUID?,
        keepsWholeConversation: Bool = true, wantsGuidance: Bool = false
    ) -> Bool {
        memory.mustRepeat(
            app: app, contextID: contextID,
            keepsWholeConversation: keepsWholeConversation,
            wantsGuidance: wantsGuidance)
    }

    func testTheFirstTurnWritesTheListOut() {
        XCTAssertTrue(mustRepeat(MenuMemory(), contextID: context))
    }

    func testTheSameAppInTheSameContextDoesNotRepeatIt() {
        XCTAssertFalse(mustRepeat(remembering(contextID: context),
                                  contextID: context))
    }

    func testAnotherAppWritesItsOwnListOut() {
        XCTAssertTrue(mustRepeat(remembering(contextID: context),
                                 app: "Obsidian", contextID: context))
    }

    func testAReplacedContextWritesItOutAgain() {
        // An idle recycle, a crash restart, a settings change, or a process
        // respawned by `send` after it found the last one dead. The id is what
        // makes the last of those look like the other three, which a flag
        // cleared at the restart paths by hand did not.
        XCTAssertTrue(mustRepeat(remembering(contextID: context),
                                 contextID: UUID()))
    }

    func testNoContextAtAllWritesItOut() {
        // Nothing is holding one: no backend yet, or one that is not running
        // and will start an empty context on the next send.
        XCTAssertTrue(mustRepeat(remembering(contextID: context), contextID: nil))
        XCTAssertTrue(mustRepeat(MenuMemory(), contextID: nil))
    }

    func testABackendThatTrimsItsHistoryAlwaysGetsTheList() {
        // The OpenAI-compatible path replays a bounded window of messages, so
        // a list sent twenty turns ago has fallen off the back of it and
        // "listed earlier in this conversation" points at nothing. Its
        // context id is perfectly valid, which is exactly why the id is
        // not enough on its own.
        XCTAssertTrue(mustRepeat(remembering(contextID: context),
                                 contextID: context,
                                 keepsWholeConversation: false))
    }

    func testAGuidanceQuestionGetsTheListWhateverIsRemembered() {
        // The one kind of answer that reaches for a menu item by name, where
        // the certainty is worth more than the saving.
        XCTAssertTrue(mustRepeat(remembering(contextID: context),
                                 contextID: context, wantsGuidance: true))
    }

    func testSendingAgainMovesTheMemoryToTheNewContext() {
        var memory = remembering(contextID: context)
        let next = UUID()
        memory.sent(app: "Terminal", contextID: next)
        XCTAssertFalse(mustRepeat(memory, contextID: next))
        XCTAssertTrue(mustRepeat(memory, contextID: context))
    }
}

/// What the log says about the menu list.
///
/// `menuCount` records how many menus the screen had, which is the same
/// number whether the turn spelled them out or pointed back at a copy sent
/// earlier. The saving this feature exists for is the ratio between those two
/// kinds of turn, and it cannot be read out of a log that does not
/// distinguish them — the same hole that left the screenshot rule
/// unfalsifiable for two hundred turns.
final class MenusListedRecordTests: XCTestCase {
    func testTheDecisionIsRecordedBesideTheCount() throws {
        var turn = Turn(heard: "where is the export button", appName: "Obsidian")
        turn.menuCount = 90
        turn.menusListed = false

        let decoded = try JSONDecoder().decode(
            Turn.self, from: JSONEncoder().encode(turn))
        XCTAssertEqual(decoded.menuCount, 90, "the screen had ninety")
        XCTAssertEqual(decoded.menusListed, false, "and this turn did not repeat them")
    }

    /// Unknown has to survive being written down, both ways round.
    ///
    /// A screen with no menus records nil rather than false, and so does a
    /// turn written before the field existed — the transcript is a ring
    /// buffer and the old ones stay in it for days. The first of those two
    /// decisions is made in `AppDelegate`, where the screen is read, which no
    /// test here can reach; what is checkable here is that nil goes out and
    /// comes back as nil rather than as a turn that withheld the list.
    func testUnknownSurvivesBeingWrittenDownAndSoDoesAnOlderTurn() throws {
        var none = Turn(heard: "what time is it", appName: "Terminal")
        none.menuCount = 0
        let round = try JSONDecoder().decode(Turn.self, from: JSONEncoder().encode(none))
        XCTAssertNil(round.menusListed)

        let json = """
        {"id":"\(UUID().uuidString)","askedAt":0,"heard":"hi","answer":"",\
        "appName":"Terminal","points":[],"menuCount":90}
        """
        let older = try JSONDecoder().decode(Turn.self, from: Data(json.utf8))
        XCTAssertNil(older.menusListed)
        XCTAssertEqual(older.menuCount, 90)
    }
}
