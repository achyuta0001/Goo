import XCTest
@testable import GooCore

/// When a follow-up can lean on the picture the model already has. The change
/// test is Freefall's; the rest is Goo's rule that a picture is sent on any
/// doubt, so most of these hold the doubts.
final class FrameGateTests: XCTestCase {
    private let frame = CaptureFrame(originX: 0, originY: 0, scale: 0.8, width: 1152, height: 720)
    private let context = UUID()
    private let start = Date(timeIntervalSince1970: 10_000)

    private func plain(_ value: UInt8 = 200) -> FrameThumbnail {
        FrameThumbnail(pixels: Array(repeating: value, count: FrameThumbnail.width * FrameThumbnail.height))
    }

    /// `cells` cells, from the top left, set to `value`.
    private func with(_ cells: Int, at value: UInt8, on base: FrameThumbnail) -> FrameThumbnail {
        var pixels = base.pixels
        for index in 0..<cells { pixels[index] = value }
        return FrameThumbnail(pixels: pixels)
    }

    private func gateAfterOnePicture(controls: String = "c") -> FrameGate {
        var gate = FrameGate()
        gate.sent(thumbnail: plain(), frame: frame, app: "Safari", controls: controls,
                  contextID: context, now: start)
        return gate
    }

    private func verdict(
        _ gate: FrameGate, thumbnail: FrameThumbnail? = nil, frame: CaptureFrame? = nil,
        app: String = "Safari", controls: String = "c", contextID: UUID? = nil,
        keepsWholeConversation: Bool = true, wantsGuidance: Bool = false,
        enabled: Bool = true, after seconds: TimeInterval = 10
    ) -> FrameGate.Verdict {
        gate.verdict(
            thumbnail: thumbnail ?? plain(), frame: frame ?? self.frame, app: app,
            controls: controls, contextID: contextID ?? context,
            keepsWholeConversation: keepsWholeConversation, wantsGuidance: wantsGuidance,
            enabled: enabled, now: start.addingTimeInterval(seconds))
    }

    func testTheSameScreenAgainIsNotSentAgain() {
        XCTAssertEqual(verdict(gateAfterOnePicture()), .reuse)
        XCTAssertFalse(FrameGate.Verdict.reuse.sends)
    }

    func testTheFirstPictureAlwaysGoesUp() {
        XCTAssertEqual(verdict(FrameGate()), .firstInContext)
        XCTAssertTrue(FrameGate.Verdict.firstInContext.sends)
    }

    func testTurnedOffEveryPictureGoesUp() {
        XCTAssertEqual(verdict(gateAfterOnePicture(), enabled: false), .off)
        let gate = gateAfterOnePicture()
        XCTAssertEqual(
            gate.verdict(thumbnail: nil, frame: frame, app: "Safari", controls: "c",
                         contextID: context, keepsWholeConversation: true,
                         wantsGuidance: false, enabled: true, now: start),
            .off, "no thumbnail, nothing to compare")
    }

    func testANewConversationHasNotSeenTheLastPicture() {
        let gate = gateAfterOnePicture()
        XCTAssertEqual(verdict(gate, contextID: UUID()), .newContext)
        // A backend that keeps a window of history may have let it go.
        XCTAssertEqual(verdict(gate, keepsWholeConversation: false), .newContext)
        XCTAssertEqual(
            gate.verdict(thumbnail: plain(), frame: frame, app: "Safari", controls: "c",
                         contextID: nil, keepsWholeConversation: true,
                         wantsGuidance: false, enabled: true, now: start),
            .newContext)
    }

    func testAnotherAppOrWindowSizeIsAnotherPicture() {
        let gate = gateAfterOnePicture()
        XCTAssertEqual(verdict(gate, app: "Mail"), .reframed)
        let bigger = CaptureFrame(originX: 0, originY: 0, scale: 0.8, width: 1280, height: 720)
        XCTAssertEqual(verdict(gate, frame: bigger), .reframed)
        let display = CaptureFrame(originX: 0, originY: 0, scale: 0.8, width: 1152, height: 720,
                                   showsWholeDisplay: true)
        XCTAssertEqual(verdict(gate, frame: display), .reframed)
    }

    func testShowMeHowAlwaysGetsAFreshPicture() {
        // The marks are measured on this picture, so it has to be this one.
        XCTAssertEqual(verdict(gateAfterOnePicture(), wantsGuidance: true), .guidance)
    }

    func testAnOldPictureIsSentAgain() {
        XCTAssertEqual(verdict(gateAfterOnePicture(), after: FrameGate.maxAge + 1), .stale)
        XCTAssertEqual(verdict(gateAfterOnePicture(), after: FrameGate.maxAge - 1), .reuse)
    }

    func testOnePictureStandsInForAFewTurnsAtMost() {
        var gate = gateAfterOnePicture()
        for _ in 0..<FrameGate.maxReuses {
            XCTAssertEqual(verdict(gate), .reuse)
            gate.reused()
        }
        XCTAssertEqual(verdict(gate), .stale)
    }

    func testControlsThatChangedAreAChangeWhateverThePixelsSay() {
        XCTAssertEqual(verdict(gateAfterOnePicture(), controls: "d"), .controlsChanged)
    }

    func testAChangedScreenIsSent() {
        let gate = gateAfterOnePicture()
        // The whole screen shifting a little: Freefall's measure.
        XCTAssertEqual(verdict(gate, thumbnail: plain(203)), .pixelsChanged)
        // A checkbox ticked: barely any mean, but a few cells changed outright.
        XCTAssertEqual(verdict(gate, thumbnail: with(8, at: 0, on: plain())), .pixelsChanged)
    }

    func testNoiseIsNotAChange() {
        let gate = gateAfterOnePicture()
        // A whole-picture shimmer of one level, as compression leaves.
        XCTAssertEqual(verdict(gate, thumbnail: plain(201)), .reuse)
        // A caret's worth of cells.
        XCTAssertEqual(verdict(gate, thumbnail: with(2, at: 0, on: plain())), .reuse)
    }

    func testASendResetsTheCount() {
        var gate = gateAfterOnePicture()
        for _ in 0..<FrameGate.maxReuses { gate.reused() }
        XCTAssertEqual(verdict(gate), .stale)
        gate.sent(thumbnail: plain(), frame: frame, app: "Safari", controls: "c",
                  contextID: context, now: start)
        XCTAssertEqual(verdict(gate), .reuse)
    }

    func testForgettingSendsTheNextOne() {
        var gate = gateAfterOnePicture()
        gate.forget()
        XCTAssertEqual(verdict(gate), .firstInContext)
        gate = gateAfterOnePicture()
        gate.sent(thumbnail: nil, frame: frame, app: "Safari", controls: "c",
                  contextID: context, now: start)
        XCTAssertEqual(verdict(gate), .firstInContext, "a picture with no thumbnail")
    }

    func testThumbnailDifference() {
        let a = plain(100)
        XCTAssertEqual(a.difference(from: a).mean, 0)
        XCTAssertEqual(a.difference(from: a).changedShare, 0)
        let b = plain(110)
        XCTAssertEqual(a.difference(from: b).mean, 10)
        XCTAssertEqual(a.difference(from: b).changedShare, 0, "within a cell's step")
        let small = FrameThumbnail(width: 2, height: 1, pixels: [0, 0])
        XCTAssertEqual(a.difference(from: small).mean, 255, "unlike sizes are unlike")
    }

    func testControlsIgnoreAPixelOfDrift() {
        let a = [UIElement(role: "AXButton", label: "Export", x: 100, y: 200, width: 80, height: 24)]
        let b = [UIElement(role: "AXButton", label: "Export", x: 101, y: 201, width: 80, height: 24)]
        let moved = [UIElement(role: "AXButton", label: "Export", x: 100, y: 400, width: 80, height: 24)]
        let renamed = [UIElement(role: "AXButton", label: "Exported", x: 100, y: 200, width: 80, height: 24)]
        let base = FrameGate.controls(windowTitle: "Doc", elements: a, focus: "")
        XCTAssertEqual(base, FrameGate.controls(windowTitle: "Doc", elements: b, focus: ""))
        XCTAssertNotEqual(base, FrameGate.controls(windowTitle: "Doc", elements: moved, focus: ""))
        XCTAssertNotEqual(base, FrameGate.controls(windowTitle: "Doc", elements: renamed, focus: ""))
        XCTAssertNotEqual(base, FrameGate.controls(windowTitle: "Doc 2", elements: a, focus: ""))
        XCTAssertNotEqual(base, FrameGate.controls(windowTitle: "Doc", elements: a, focus: "AXTextField:1"))
    }

    func testTheModelIsToldThePictureIsTheSame() {
        let reused = ScreenBriefing.build(
            appName: "Safari", windowTitle: nil, frame: frame, elements: [], menus: [],
            pictureReused: true)
        XCTAssertTrue(reused.contains("SAME PICTURE"))
        XCTAssertTrue(reused.contains("1152x720"))
        XCTAssertFalse(reused.contains("PICTURE: "))
        let fresh = ScreenBriefing.build(
            appName: "Safari", windowTitle: nil, frame: frame, elements: [], menus: [])
        XCTAssertTrue(fresh.contains("PICTURE: 1152x720"))
        XCTAssertFalse(fresh.contains("SAME PICTURE"))
    }
}
