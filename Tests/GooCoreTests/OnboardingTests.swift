import XCTest
@testable import GooCore

/// Whether Claude Code is signed in, read from `claude auth status`.
///
/// The setup window used to check only that the program existed, so somebody
/// who had installed it and never signed in saw a green tick and then a first
/// question that failed with "lost my connection to Claude Code".
final class ClaudeSignInTests: XCTestCase {
    func testASignedInSubscriberIsReadWithTheirPlan() {
        let json = #"{"loggedIn":true,"authMethod":"claude.ai","email":"a@b.c","subscriptionType":"max"}"#
        XCTAssertEqual(ClaudeSignIn.parse(Data(json.utf8)),
                       .signedIn(email: "a@b.c", plan: "Max"))
    }

    func testSignedOutIsSignedOut() {
        XCTAssertEqual(ClaudeSignIn.parse(Data(#"{"loggedIn":false}"#.utf8)), .signedOut)
    }

    /// An API key rather than a subscription is still signed in; there is
    /// just no plan to name.
    func testAnAPIKeySignInHasNoPlan() {
        let json = #"{"loggedIn":true,"authMethod":"api_key"}"#
        XCTAssertEqual(ClaudeSignIn.parse(Data(json.utf8)), .signedIn(email: nil, plan: nil))
    }

    /// An older CLI without `auth status` prints usage, not JSON. That is not
    /// the same as signed out, and must not be shown as a problem.
    func testOutputThatIsNotJSONIsUnknown() {
        XCTAssertEqual(ClaudeSignIn.parse(Data("error: unknown command 'auth'".utf8)), .unknown)
    }

    func testTheLineSaidForEachState() {
        XCTAssertEqual(ClaudeSignIn.signedIn(email: "a@b.c", plan: "Pro").summary,
                       "Signed in as a@b.c · Pro plan")
        XCTAssertEqual(ClaudeSignIn.signedIn(email: nil, plan: nil).summary, "Signed in")
        XCTAssertEqual(ClaudeSignIn.signedOut.summary,
                       "Installed, but not signed in. Goo needs your Claude account to answer.")
    }
}

/// Whether the setup window should offer to restart Goo.
final class RestartAdviceTests: XCTestCase {
    func testGrantingScreenRecordingWhileOpenNeedsARestart() {
        XCTAssertTrue(RestartAdvice.needed(
            grantedAtOpen: ["screenRecording": false, "microphone": true],
            grantedNow: ["screenRecording": true, "microphone": true]))
    }

    func testGrantingAccessibilityWhileOpenNeedsARestart() {
        XCTAssertTrue(RestartAdvice.needed(
            grantedAtOpen: ["accessibility": false], grantedNow: ["accessibility": true]))
    }

    /// The microphone works the moment it is allowed.
    func testGrantingTheMicrophoneDoesNot() {
        XCTAssertFalse(RestartAdvice.needed(
            grantedAtOpen: ["microphone": false], grantedNow: ["microphone": true]))
    }

    /// Already granted when Goo started is already in effect.
    func testNothingChangedNeedsNothing() {
        XCTAssertFalse(RestartAdvice.needed(
            grantedAtOpen: ["screenRecording": true], grantedNow: ["screenRecording": true]))
    }
}
