import XCTest
@testable import GooCore

/// Words the recogniser is told to expect. Without them, in real use,
/// "Splunk" was heard as "punk" and "spunk", "Splunk and Grafana" as "spunk
/// grana", and "Goo" as "Chemist" — and the misheard words became the task
/// an agent was sent off with.
final class SpeechVocabularyTests: XCTestCase {
    func testItAlwaysKnowsItsOwnNameAndTheToolsItTalksAbout() {
        let words = SpeechVocabulary.phrases(apps: [], folders: [])
        for word in ["Goo", "Claude Code", "agent", "Splunk", "Grafana", "GitHub"] {
            XCTAssertTrue(words.contains(word), word)
        }
    }

    func testTheAppsAndProjectsOnThisMacAreAdded() {
        let words = SpeechVocabulary.phrases(apps: ["Final Cut Pro"], folders: ["goo", "invoice-api"])
        XCTAssertTrue(words.contains("Final Cut Pro"))
        XCTAssertTrue(words.contains("invoice api"), "said as words, not with the dash")
    }

    /// Apple's guidance is about a hundred; past that recognition gets worse.
    func testItStaysWithinTheLimit() {
        let many = (0..<500).map { "project\($0)" }
        XCTAssertLessThanOrEqual(
            SpeechVocabulary.phrases(apps: many, folders: many).count, SpeechVocabulary.limit)
    }

    /// The fixed words come first, so a Mac with hundreds of folders cannot
    /// push them out.
    func testTheFixedWordsSurviveACrowd() {
        let many = (0..<500).map { "project\($0)" }
        XCTAssertTrue(SpeechVocabulary.phrases(apps: many, folders: many).contains("Splunk"))
    }

    func testNoDuplicatesAndNoHiddenFolders() {
        let words = SpeechVocabulary.phrases(apps: ["Goo"], folders: [".git", "goo", "Goo"])
        XCTAssertEqual(words.filter { $0.lowercased() == "goo" }.count, 1)
        XCTAssertFalse(words.contains(".git"))
    }
}
