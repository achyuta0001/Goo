import XCTest
@testable import GooCore

final class PrivateAppsTests: XCTestCase {
    private func freshSettings() -> Settings {
        Settings(defaults: UserDefaults(suiteName: "goo.tests.\(UUID().uuidString)")!)
    }

    func testPasswordManagersAreHiddenOutOfTheBox() {
        let ids = PrivateApps.defaults.map(\.bundleID)
        XCTAssertTrue(ids.contains("com.1password.1password"))
        XCTAssertTrue(ids.contains("com.apple.keychainaccess"))
        XCTAssertTrue(ids.contains("com.apple.Passwords"))
        XCTAssertTrue(ids.contains("com.bitwarden.desktop"))
    }

    func testMatchingIgnoresCase() {
        // Bundle identifiers are case-insensitive to Launch Services, and one
        // typed into a list by hand should not slip through on a capital.
        XCTAssertTrue(PrivateApps.contains("com.apple.KeychainAccess",
                                           in: ["com.apple.keychainaccess"]))
    }

    func testNoFrontmostAppIsNotPrivate() {
        XCTAssertFalse(PrivateApps.contains(nil, in: ["com.apple.keychainaccess"]))
        XCTAssertFalse(PrivateApps.contains("com.apple.Safari", in: ["com.apple.keychainaccess"]))
    }

    func testANewInstallStartsWithTheDefaults() {
        XCTAssertEqual(freshSettings().privateApps, PrivateApps.defaults.map(\.bundleID))
    }

    func testRemovingADefaultSticks() {
        // The list is the user's once they touch it: a default they took out
        // must not come back on the next launch.
        let settings = freshSettings()
        settings.privateApps = ["com.bitwarden.desktop", "com.example.bank"]
        XCTAssertEqual(settings.privateApps, ["com.bitwarden.desktop", "com.example.bank"])
    }

    func testAPrivateAppInFrontIsSaidAndItsWindowTitleIsNot() {
        let text = ScreenBriefing.build(
            appName: "1Password", windowTitle: "Chase — login", frame: nil,
            elements: [], menus: [], privateAppInFront: true)
        XCTAssertTrue(text.contains("PRIVATE APP IN FRONT"))
        XCTAssertFalse(text.contains("Chase"))
    }

    func testHiddenBackgroundAppsAreNamedToTheModel() {
        // So an answer does not describe a blank patch of screen as empty
        // when a window was cut out of it.
        let text = ScreenBriefing.build(
            appName: "Safari", windowTitle: "News", frame: nil,
            elements: [], menus: [], hiddenApps: ["1Password"])
        XCTAssertTrue(text.contains("1Password"))
        XCTAssertTrue(text.contains("left out of the picture"))
    }
}

final class DeleteHistoryTests: XCTestCase {
    func testForgettingClearsTurnsAndFinishedRunsButNotRunningOnes() {
        let log = SessionLog(fileURL: nil)
        log.startTurn(heard: "what is this", appName: "Safari", windowTitle: "News")
        let done = log.startAgentRun(task: "tidy", folder: "/tmp")
        log.finishAgentRun(done, output: "done", failed: false)
        _ = log.startAgentRun(task: "still going", folder: "/tmp")
        let before = log.currentConversation

        log.forgetHistory()

        XCTAssertTrue(log.turns.isEmpty)
        // A run still working is not history: its orb and panel are on
        // screen, and its answer has somewhere to land when it comes.
        XCTAssertEqual(log.agentRuns.map(\.task), ["still going"])
        XCTAssertNotEqual(log.currentConversation, before)
    }
}
