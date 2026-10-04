import CoreGraphics
import XCTest
@testable import GooCore

/// Where a set of captions lands.
///
/// The first two tests are the two failures photographed in a `--liveask`
/// frame: two captions at a screen corner written on top of each other, and a
/// caption covering the menu bar. Both were the same cause — a caption placed
/// knowing only about its own mark and about the display's outer edge.
final class MarkCaptionsTests: XCTestCase {
    /// A 1440x900 display with a 25 point menu bar, in the view's own
    /// coordinates: y counts up from the bottom, and everything above 875 is
    /// the menu bar, which is not ours to draw on.
    private let usable = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let size = CGSize(width: 200, height: 22)

    private func caption(_ x: CGFloat, _ y: CGFloat,
                         _ width: CGFloat = 120, _ height: CGFloat = 30) -> MarkCaptions.Caption {
        MarkCaptions.Caption(
            anchor: CGRect(x: x, y: y, width: width, height: height), size: size)
    }

    private func overlaps(_ frames: [CGRect]) -> [(CGRect, CGRect)] {
        var found: [(CGRect, CGRect)] = []
        for (index, one) in frames.enumerated() {
            for other in frames.dropFirst(index + 1) where one.intersects(other) {
                found.append((one, other))
            }
        }
        return found
    }

    // MARK: - The two recorded failures

    func testTwoCaptionsAtACornerDoNotLandOnTopOfEachOther() {
        let frames = MarkCaptions.place(
            [caption(1380, 850, 40, 20), caption(1400, 820, 30, 20)], in: usable)
        XCTAssertEqual(frames.count, 2)
        XCTAssertTrue(overlaps(frames).isEmpty, "\(frames)")
        // And both are still on the screen, which is the other half of the
        // corner problem: sliding a caption back inside the width is what the
        // old code already did, and it is kept.
        for frame in frames {
            XCTAssertTrue(usable.contains(frame), "\(frame) is outside \(usable)")
        }
    }

    func testNothingIsEverWrittenOnTheMenuBar() {
        // A mark walked from the middle of the screen up past the top of it.
        // Every caption stays inside the usable area — above 875 belongs to
        // the menu bar, and a caption there is both unreadable and the one
        // part of the screen Goo must not cover.
        for y in stride(from: CGFloat(600), through: 900, by: 5) {
            let frames = MarkCaptions.place([caption(100, y)], in: usable)
            XCTAssertEqual(frames.count, 1)
            XCTAssertLessThanOrEqual(frames[0].maxY, usable.maxY, "mark at y=\(y)")
            XCTAssertGreaterThanOrEqual(frames[0].minY, usable.minY, "mark at y=\(y)")
        }
    }

    // MARK: - Where a caption goes when it can go where it likes

    func testACaptionSitsJustAboveItsOwnMark() {
        XCTAssertEqual(
            MarkCaptions.place([caption(100, 700)], in: usable),
            [CGRect(x: 100, y: 736, width: 200, height: 22)])
    }

    func testAMarkWithNoRoomAboveFlipsBelowItsOwnBox() {
        // The behaviour the old code had and the reason the candidates are
        // filtered rather than clamped: a mark at the top of the screen wants
        // its caption under it, not slid down over it.
        let frames = MarkCaptions.place([caption(100, 860)], in: usable)
        XCTAssertEqual(frames, [CGRect(x: 100, y: 832, width: 200, height: 22)])
    }

    func testAMarkWithNoRectangleIsStillCaptioned() {
        // A mark that resolved to nothing keeps its place in the numbering the
        // answer refers to, so it is a zero-size anchor rather than no anchor.
        let point = MarkCaptions.Caption(
            anchor: CGRect(x: 1430, y: 870, width: 0, height: 0), size: size)
        let frames = MarkCaptions.place([point], in: usable)
        XCTAssertEqual(frames, [CGRect(x: 1240, y: 842, width: 200, height: 22)])
    }

    // MARK: - A set that fights over one place

    func testMarksInOnePlaceGetARowEach() {
        let frames = MarkCaptions.place(Array(repeating: caption(100, 700), count: 4), in: usable)
        XCTAssertEqual(frames.count, 4)
        XCTAssertTrue(overlaps(frames).isEmpty, "\(frames)")
        // The first one keeps the place it would have had on its own: the
        // captions are numbered in the order the model wrote them and the
        // spoken answer refers to them by number, so it is the later ones
        // that move.
        XCTAssertEqual(frames[0], CGRect(x: 100, y: 736, width: 200, height: 22))
    }

    func testACaptionMovesRatherThanCoverAnotherMarksBox() {
        // Two boxes stacked with a caption's height between them. Captioning
        // the lower one above itself would hide the upper box — the control
        // the user was just told to look at — so it goes below instead.
        let frames = MarkCaptions.place([caption(100, 700), caption(100, 742)], in: usable)
        XCTAssertEqual(frames.count, 2)
        let boxes = [CGRect(x: 100, y: 700, width: 120, height: 30),
                     CGRect(x: 100, y: 742, width: 120, height: 30)]
        for (index, frame) in frames.enumerated() {
            for (other, box) in boxes.enumerated() where other != index {
                XCTAssertFalse(frame.intersects(box), "caption \(index + 1) covers box \(other + 1)")
            }
        }
        XCTAssertTrue(overlaps(frames).isEmpty, "\(frames)")
    }

    func testTwoMarksSideBySideTakeDifferentRows() {
        let frames = MarkCaptions.place([caption(100, 700), caption(300, 700)], in: usable)
        XCTAssertTrue(overlaps(frames).isEmpty, "\(frames)")
        XCTAssertNotEqual(frames[0].minY, frames[1].minY)
    }

    // MARK: - Degenerate cases

    func testAnEmptySetPlacesNothing() {
        XCTAssertTrue(MarkCaptions.place([], in: usable).isEmpty)
    }

    func testABoxTallerThanTheScreenStillGetsACaptionOnIt() {
        // No room above and none below. Something has to give, and what may
        // not give is the caption landing off the screen or on the menu bar.
        let tall = MarkCaptions.Caption(
            anchor: CGRect(x: 0, y: -50, width: 100, height: 1000), size: size)
        let frames = MarkCaptions.place([tall], in: usable)
        XCTAssertEqual(frames.count, 1)
        XCTAssertTrue(usable.contains(frames[0]), "\(frames[0])")
    }

    func testACaptionWiderThanTheScreenStartsAtTheEdge() {
        let wide = MarkCaptions.Caption(
            anchor: CGRect(x: 900, y: 400, width: 40, height: 20),
            size: CGSize(width: 2000, height: 22))
        let frames = MarkCaptions.place([wide], in: usable)
        XCTAssertEqual(frames[0].minX, usable.minX)
    }
}
