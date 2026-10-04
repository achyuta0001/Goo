import XCTest
@testable import GooCore

/// What Goo keeps, in words.
///
/// The assertions avoid the exact rendering of a byte count on purpose:
/// `ByteCountFormatter` is locale-aware, so a machine with a comma for a
/// decimal separator would fail an exact match while being perfectly
/// correct. What matters here is that the count, the size and the path are
/// all in the line, and that zero says so rather than disappearing.
final class RetentionTests: XCTestCase {
    private let path = NSHomeDirectory() + "/Library/Application Support/Goo/shots"

    func testTheLineCarriesTheCountTheSizeAndThePath() {
        let line = Retention.line(pictures: 40, bytes: 3_200_000, path: path)
        XCTAssertTrue(line.hasPrefix("40 pictures of your screen"), line)
        XCTAssertTrue(line.contains("MB"), line)
        XCTAssertTrue(line.contains("~/Library/Application Support/Goo/shots"), line)
    }

    func testOnePictureReadsAsOne() {
        let line = Retention.line(pictures: 1, bytes: 88_000, path: path)
        XCTAssertTrue(line.hasPrefix("1 picture of your screen"), line)
        XCTAssertFalse(line.contains("1 pictures"), line)
    }

    func testNothingKeptIsStatedRatherThanOmitted() {
        // A line that vanishes at zero is a line nobody can trust when it
        // comes back, and "no pictures are kept" is as much a fact about Goo
        // as a number is.
        let line = Retention.line(pictures: 0, bytes: 0, path: path)
        XCTAssertTrue(line.hasPrefix("No pictures kept"), line)
        XCTAssertTrue(line.contains("~/Library/Application Support/Goo/shots"), line)
        // No size beside a count of nothing: "0 bytes" is arithmetic, not
        // disclosure.
        XCTAssertFalse(line.contains("bytes"), line)
    }

    func testAPathOutsideHomeIsLeftAbsoluteAndAnEmptyOneIsLeftOut() {
        XCTAssertTrue(Retention.line(pictures: 2, bytes: 1_000, path: "/tmp/shots")
            .hasSuffix("/tmp/shots"))
        // Nowhere to point at is not the same as a folder called nothing.
        let noPath = Retention.line(pictures: 2, bytes: 1_000, path: "")
        XCTAssertFalse(noPath.hasSuffix("· "), noPath)
        XCTAssertTrue(noPath.hasPrefix("2 pictures of your screen"), noPath)
    }

    func testThePolicySaysHowManySurviveAndWhenTheRestGo() {
        let sentence = Retention.policy(keepingNewest: 40)
        XCTAssertTrue(sentence.contains("40"), sentence)
        XCTAssertTrue(sentence.contains("after each turn"), sentence)
        // Not "the newest 1 are kept".
        XCTAssertEqual(
            Retention.policy(keepingNewest: 1),
            "The newest one is kept. Older pictures are deleted after each turn.")
    }

    /// The number in the sentence has to be the number the pruning uses.
    ///
    /// It is passed in for that reason rather than written out here, and the
    /// app hands it the same constant it hands
    /// `SessionLog.orphanedScreenshots(keepingNewest:)`. This test is the
    /// reminder that a second copy of 40 would be a disclosure that can go
    /// quietly out of date.
    func testThePolicyNumberIsWhateverItIsGiven() {
        XCTAssertTrue(Retention.policy(keepingNewest: 12).contains("12"))
    }
}
