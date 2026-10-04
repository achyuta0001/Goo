import XCTest
@testable import GooCore

/// What the picture rule sends and what it withholds, judged against the turns
/// it was actually asked about.
///
/// A screenshot is 1,800–2,300 tokens and most of what a turn costs. The note
/// carried "it is skipped on the 10% of questions that provably are not about
/// the screen" for a week; the rule was inert at the time and the figure was a
/// replay, not an observation. `--picturerule` replays it as a command now, and
/// these are the sentences that replay turned up: every one is verbatim from
/// `transcript.json`.
final class PictureRuleTests: XCTestCase {
    private func needsScreen(_ said: String) -> Bool { Prompt.needsTheScreen(said) }

    // MARK: - Timezone arithmetic is a time question

    func testConvertingBetweenZonesNeedsNoPicture() {
        // Two recorded turns, both of which bought a photograph of a screen
        // that had nothing to do with the answer. "What time is it" was
        // already carved out; the same question with the zones named was not,
        // because none of the phrases it looks for appear in it.
        XCTAssertFalse(needsScreen("2133 highest UTC in IST"))
        XCTAssertFalse(needsScreen("53 UTC in IST"))
        XCTAssertFalse(needsScreen("what's 9pm PST in GMT"))
    }

    func testAZoneNamedBesideSomethingOnScreenStillNeedsThePicture() {
        // The carve-out is about the subject of the question, not about the
        // letters UTC appearing somewhere in it.
        XCTAssertTrue(needsScreen("is that timestamp on screen in UTC or IST"))
    }

    // MARK: - A conjunction is not a deixis

    func testThatAsAConjunctionDoesNotMakeAQuestionAboutTheScreen() {
        // Recorded: answered with a photograph because "given that" contains
        // "that", and the deictic check beats the time carve-out by design.
        // The design is right and the match was wrong — "that" joining two
        // clauses points at nothing.
        XCTAssertFalse(
            needsScreen("IQ what's the time in Tokyo right now given that it's 11:15 PM in end"))
        XCTAssertFalse(needsScreen("what time is it in Berlin, I think that is right"))
    }

    func testThatPointingAtSomethingStillCounts() {
        // The whole reason the word is in the list.
        XCTAssertTrue(needsScreen("what is that"))
        XCTAssertTrue(needsScreen("close that tab please"))
        XCTAssertTrue(needsScreen("what does that button do"))
    }

    // MARK: - Being asked to compose something

    func testWritingSomethingToOrderNeedsNoPicture() {
        // Recorded, and the discriminator was the wrong one: "Say a short
        // sentence about the weather" was withheld on the strength of the
        // word "weather", while the same instruction without it bought a
        // picture.
        XCTAssertFalse(needsScreen("Say one short sentence, nothing else."))
        XCTAssertFalse(needsScreen("tell me a joke"))
        XCTAssertFalse(needsScreen("write me a haiku about rain"))
    }

    func testComposingSomethingAboutTheScreenKeepsItsPicture() {
        XCTAssertTrue(needsScreen("write a commit message for what is on my screen"))
        XCTAssertTrue(needsScreen("say what that error means"))
    }

    // MARK: - Greetings

    func testAGreetingNeedsNoPicture() {
        XCTAssertFalse(needsScreen("What's up, dear?"))
        XCTAssertFalse(needsScreen("hey, how are you"))
    }

    // MARK: - What it already got right, which is most of it

    func testTheRefusalsOnRecordAllStand() {
        for said in ["Yes", "Yeah, I want an agent please", "Thank you",
                     "How is the weather in Bangalore right now?",
                     "How's the weather in Japan?",
                     "Say a short sentence about the weather, nothing else."] {
            XCTAssertFalse(needsScreen(said), said)
        }
    }

    func testTheSendsOnRecordThatWereAboutTheScreenAllStand() {
        for said in ["What's on my screen?",
                     "I think there's a logo script that I think written in Swift can you find it",
                     "Open a couple of folders in the code right now I want you to guide me through",
                     "I wanna open up a script inside the soft script",
                     "Do you see it anywhere?"] {
            XCTAssertTrue(needsScreen(said), said)
        }
    }
}
