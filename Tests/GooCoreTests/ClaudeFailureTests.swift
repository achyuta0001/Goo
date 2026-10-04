import XCTest
@testable import GooCore

/// One sentence covered four different failures, and "restart the session"
/// fixes only one of them. Each now says what actually happened and what to
/// do about it — and only for the CLI's own messages, not for anything that
/// happens to share a word with them.
final class ClaudeFailureTests: XCTestCase {
    func testNotSignedIn() {
        for text in ["Invalid API key · Please run /login",
                     "Not logged in · Please run /login"] {
            XCTAssertEqual(ClaudeFailure(errorText: text), .notSignedIn, text)
        }
    }

    func testUsageLimit() {
        XCTAssertEqual(ClaudeFailure(errorText: "5-hour limit reached · resets 3pm"),
                       .usageLimit(resets: "at 3pm"))
        XCTAssertEqual(ClaudeFailure(errorText: "Claude AI usage limit reached|1789000000"),
                       .usageLimit(resets: nil))
        XCTAssertEqual(ClaudeFailure(errorText: "You've hit your limit · resets 11am (Europe/Berlin)"),
                       .usageLimit(resets: "at 11am"))
    }

    /// Reproduced against the shipped CLI: "resets at 3pm" came out as "It
    /// resets at at."
    func testResetTimesWithTheirOwnPreposition() {
        XCTAssertEqual(ClaudeFailure.resetTime(in: "your limit resets at 3pm"), "at 3pm")
        XCTAssertEqual(ClaudeFailure.resetTime(in: "your limit resets in 2 hours."), "in 2 hours")
        XCTAssertEqual(ClaudeFailure.resetTime(in: "limit reached · resets Oct 3, 2pm"), "at Oct 3, 2pm")
    }

    /// Real CLI messages that say "limit reached" about something that is not
    /// the user's allowance. Each has text of its own worth keeping.
    func testOtherLimitsAreNotUsageLimits() {
        for text in ["Subagent nesting limit reached (depth 3)",
                     "Concurrent subagent limit reached. You can run 4 subagents at once.",
                     "Budget limit reached ($5.00 spent of the $5.00 maximum)",
                     "Context limit reached"] {
            XCTAssertEqual(ClaudeFailure(errorText: text), .other, text)
        }
    }

    func testOffline() {
        for text in ["API Error: Connection error.", "Request timed out.",
                     "API Error: getaddrinfo ENOTFOUND api.anthropic.com"] {
            XCTAssertEqual(ClaudeFailure(errorText: text), .offline, text)
        }
    }

    /// An agent explaining an unrelated failure in its own words.
    func testAnAgentsProseAboutTheNetworkIsNotOffline() {
        XCTAssertEqual(
            ClaudeFailure(errorText: "The download kept timing out over the flaky network, so I gave up."),
            .other)
        XCTAssertEqual(ClaudeFailure(errorText: "The integration test timed out."), .other)
    }

    func testALongAnswerIsNeverClassified() {
        let long = String(repeating: "word ", count: 80) + "Please run /login"
        XCTAssertEqual(ClaudeFailure(errorText: long), .other)
    }

    func testOverloaded() {
        XCTAssertEqual(
            ClaudeFailure(errorText: #"API Error: 529 {"type":"error","error":{"type":"overloaded_error"}}"#),
            .overloaded)
    }

    func testAnythingElseKeepsItsOwnFirstSentence() {
        let failure = ClaudeFailure(errorText: "The model refused. More detail follows.")
        XCTAssertEqual(failure, .other)
        XCTAssertEqual(failure.spoken(from: "The model refused. More detail follows."),
                       "The model refused.")
    }

    func testEachSaysWhatToDo() {
        XCTAssertEqual(ClaudeFailure.notSignedIn.spoken(from: ""),
                       "Claude Code is not signed in. Open Goo's setup window to sign in.")
        XCTAssertEqual(ClaudeFailure.usageLimit(resets: "at 3pm").spoken(from: ""),
                       "You have reached your Claude usage limit. It resets at 3pm.")
        XCTAssertEqual(ClaudeFailure.usageLimit(resets: "in 2 hours").spoken(from: ""),
                       "You have reached your Claude usage limit. It resets in 2 hours.")
        XCTAssertEqual(ClaudeFailure.usageLimit(resets: nil).spoken(from: ""),
                       "You have reached your Claude usage limit for now.")
        XCTAssertEqual(ClaudeFailure.offline.spoken(from: ""),
                       "I can't reach Claude. Check your internet connection.")
        XCTAssertEqual(ClaudeFailure.overloaded.spoken(from: ""),
                       "Claude is overloaded right now. Try again in a minute.")
    }
}
