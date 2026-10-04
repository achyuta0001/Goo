import XCTest
@testable import GooCore

/// Where a held talk chord's words go: to the assistant, or to the agent
/// whose panel is open.
///
/// The panel had a text field and nothing else, so a running agent could be
/// told something only by typing — in an assistant whose whole point is not
/// having to.
final class VoiceRouteTests: XCTestCase {
    private let conversation = UUID()

    func testWithNoPanelOpenTheAssistantHearsIt() {
        XCTAssertEqual(
            VoiceRoute.of(panelShowing: nil, panelCanReply: false, offerStanding: false),
            .assistant)
    }

    func testAnOpenPanelThatCanTakeAReplyHearsIt() {
        XCTAssertEqual(
            VoiceRoute.of(panelShowing: conversation, panelCanReply: true, offerStanding: false),
            .agent(conversation))
    }

    /// A stopped run cannot be continued. Sending it the words would drop
    /// them; the assistant can at least answer.
    func testAPanelOnARunThatCannotContinueLeavesItToTheAssistant() {
        XCTAssertEqual(
            VoiceRoute.of(panelShowing: conversation, panelCanReply: false, offerStanding: false),
            .assistant)
    }

    /// Goo has just asked "shall I put one on?" out loud. Holding the chord
    /// is how that gets answered, and a panel left open on another agent
    /// must not swallow the yes.
    func testAStandingOfferIsAnsweredEvenWithAPanelOpen() {
        XCTAssertEqual(
            VoiceRoute.of(panelShowing: conversation, panelCanReply: true, offerStanding: true),
            .assistant)
    }
}
