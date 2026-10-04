import XCTest
@testable import GooCore

final class DisplayAwakeTests: XCTestCase {
    func testAnAppHoldingTheDisplayAwakeIsPlaying() {
        let list = [DisplayAwake.Assertion(holderPID: 42, type: "PreventUserIdleDisplaySleep")]
        XCTAssertTrue(DisplayAwake.held(by: 42, in: list))
        XCTAssertFalse(DisplayAwake.held(by: 7, in: list))
    }

    /// Keeping the Mac awake is not keeping the screen on: a build, a
    /// download, `caffeinate` without `-d`.
    func testSystemSleepAloneIsNotAVideo() {
        let list = [DisplayAwake.Assertion(holderPID: 42, type: "PreventUserIdleSystemSleep")]
        XCTAssertFalse(DisplayAwake.held(by: 42, in: list))
    }

    /// Safari's video is held by a WebKit process on its behalf; Chrome's by
    /// one of its helper children.
    func testHelpersCountForTheAppTheyWorkFor() {
        let webkit = DisplayAwake.Assertion(holderPID: 900, onBehalfOfPID: 42,
                                            type: "PreventUserIdleDisplaySleep")
        let helper = DisplayAwake.Assertion(holderPID: 901, parentPID: 43,
                                            type: "NoDisplaySleepAssertion")
        XCTAssertTrue(DisplayAwake.held(by: 42, in: [webkit]))
        XCTAssertTrue(DisplayAwake.held(by: 43, in: [helper]))
        XCTAssertFalse(DisplayAwake.held(by: 44, in: [webkit, helper]))
    }

    func testNoAssertionsNoVideo() {
        XCTAssertFalse(DisplayAwake.held(by: 42, in: []))
    }
}
