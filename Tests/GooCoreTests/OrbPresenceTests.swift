import XCTest
@testable import GooCore

final class OrbPresenceTests: XCTestCase {
    private func visible(_ setting: OrbVisibility, _ state: OrbState, priv: Bool = false,
                         full: Bool = false, walk: Bool = false, linger: Bool = false,
                         presenting: Bool = false, hidden: Bool = false) -> Bool {
        OrbPresence.visible(setting: setting, state: state, privateFrontmost: priv,
                            fullScreenFrontmost: full, walkthroughActive: walk, lingering: linger,
                            presentingFrontmost: presenting, hiddenByUser: hidden)
    }

    func testAPresentingAppKeepsTheRestingOrbAwayUnlessGooIsCalled() {
        XCTAssertFalse(visible(.always, .resting, presenting: true))
        XCTAssertFalse(visible(.always, .following, walk: true, presenting: true))
        for state in [OrbState.listening, .thinking, .speaking, .pointing] {
            XCTAssertTrue(visible(.always, state, presenting: true), "\(state)")
        }
    }

    func testHidingItKeepsItAwayUntilGooIsCalled() {
        XCTAssertFalse(visible(.always, .resting, hidden: true))
        XCTAssertFalse(visible(.whenCalled, .resting, linger: true, hidden: true))
        XCTAssertTrue(visible(.always, .listening, hidden: true))
    }

    func testAPrivateAppStillWinsOverEverything() {
        XCTAssertFalse(visible(.always, .listening, priv: true, presenting: true))
    }

    func testThePresentingDefaultsAreRegistered() {
        let suite = "goo.test.presentingApps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        XCTAssertTrue(PresentingApps.contains("com.apple.iWork.Keynote", in: settings.presentingApps))
        XCTAssertTrue(PresentingApps.contains("us.zoom.xos", in: settings.presentingApps))
        XCTAssertFalse(PresentingApps.contains("com.apple.Safari", in: settings.presentingApps))
    }

    func testWhenCalledHidesTheRestingOrbAndAlwaysShowsIt() {
        XCTAssertFalse(visible(.whenCalled, .resting))
        XCTAssertTrue(visible(.always, .resting))
    }

    func testCallingGooBringsItUpInEitherMode() {
        for state in [OrbState.listening, .thinking, .speaking, .pointing] {
            XCTAssertTrue(visible(.whenCalled, state), "\(state)")
            XCTAssertTrue(visible(.always, state), "\(state)")
        }
    }

    func testAWalkthroughKeepsItUpOnlyWhenCalled() {
        XCTAssertTrue(visible(.whenCalled, .following, walk: true))
        XCTAssertFalse(visible(.whenCalled, .following, walk: false))
        XCTAssertTrue(visible(.always, .following))
    }

    func testItLingersAfterTheTurnButOnlyWhenCalled() {
        XCTAssertTrue(visible(.whenCalled, .resting, linger: true))
        XCTAssertFalse(visible(.whenCalled, .resting, linger: false))
    }

    func testFullScreenHidesRestingAndFollowingInBothModes() {
        for setting in OrbVisibility.allCases {
            XCTAssertFalse(visible(setting, .resting, full: true))
            XCTAssertFalse(visible(setting, .resting, full: true, linger: true))
            XCTAssertFalse(visible(setting, .following, full: true, walk: true))
        }
    }

    func testFullScreenDoesNotHideAnOrbTheUserCalled() {
        for setting in OrbVisibility.allCases {
            for state in [OrbState.listening, .thinking, .speaking, .pointing] {
                XCTAssertTrue(visible(setting, state, full: true), "\(setting) \(state)")
            }
        }
    }

    func testAPrivateAppHidesTheOrbInEveryCase() {
        for setting in OrbVisibility.allCases {
            for state in OrbState.allCases {
                for full in [false, true] {
                    for walk in [false, true] {
                        for linger in [false, true] {
                            XCTAssertFalse(visible(setting, state, priv: true, full: full,
                                                   walk: walk, linger: linger))
                        }
                    }
                }
            }
        }
    }

    func testEveryCombinationAgainstTheRule() {
        for setting in OrbVisibility.allCases {
            for state in OrbState.allCases {
                for priv in [false, true] {
                    for full in [false, true] {
                        for walk in [false, true] {
                            for linger in [false, true] {
                                let called = [OrbState.listening, .thinking, .speaking, .pointing]
                                    .contains(state)
                                let expected: Bool
                                if priv { expected = false }
                                else if called { expected = true }
                                else if full { expected = false }
                                else if setting == .always { expected = true }
                                else { expected = walk || linger }
                                XCTAssertEqual(
                                    visible(setting, state, priv: priv, full: full,
                                            walk: walk, linger: linger),
                                    expected,
                                    "\(setting) \(state) private:\(priv) full:\(full) walk:\(walk) linger:\(linger)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testTheSettingDefaultsToAlwaysAndRoundTrips() {
        let suite = "goo.test.orbVisibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = Settings(defaults: defaults)
        XCTAssertEqual(settings.orbVisibility, .always)
        settings.orbVisibility = .whenCalled
        XCTAssertEqual(settings.orbVisibility, .whenCalled)
    }
}

final class FullScreenWindowsTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    private func sample(pid: Int32 = 10, layer: Int = 0, _ bounds: CGRect) -> FullScreenWindows.Sample {
        .init(ownerPID: pid, layer: layer, bounds: bounds)
    }

    func testAWindowOverTheWholeFrameCovers() {
        XCTAssertTrue(FullScreenWindows.covers(screen, by: 10, in: [sample(screen)]))
    }

    func testRoundingSlackIsForgiven() {
        let close = screen.insetBy(dx: 1, dy: 1)
        XCTAssertTrue(FullScreenWindows.covers(screen, by: 10, in: [sample(close)]))
    }

    func testAMaximisedWindowUnderTheMenuBarDoesNot() {
        let maximised = CGRect(x: 0, y: 38, width: 1512, height: 944)
        XCTAssertFalse(FullScreenWindows.covers(screen, by: 10, in: [sample(maximised)]))
    }

    func testAnotherAppsWindowDoesNot() {
        XCTAssertFalse(FullScreenWindows.covers(screen, by: 10, in: [sample(pid: 11, screen)]))
    }

    func testOnlyOrdinaryLayerWindowsCount() {
        // A menu bar or a dock is on a higher layer and may span the width.
        XCTAssertFalse(FullScreenWindows.covers(screen, by: 10, in: [sample(layer: 25, screen)]))
    }

    func testAWindowOnAnotherScreenDoesNot() {
        let other = CGRect(x: 1512, y: 0, width: 1512, height: 982)
        XCTAssertFalse(FullScreenWindows.covers(screen, by: 10, in: [sample(other)]))
    }

    func testNoWindowsIsNotFullScreen() {
        XCTAssertFalse(FullScreenWindows.covers(screen, by: 10, in: []))
    }
}
