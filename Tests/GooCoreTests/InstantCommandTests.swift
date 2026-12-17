import XCTest
@testable import GooCore

/// Simple commands Goo does itself. The grammar is adapted from Freefall's;
/// what these hold is the half that matters more in Goo, which explains
/// things: a sentence that only looks like a command still reaches the model.
final class InstantCommandTests: XCTestCase {
    private func match(
        _ text: String, app: String? = "Safari", lastScroll: InstantScroll? = nil,
        now: Date = Date(timeIntervalSince1970: 1000)
    ) -> InstantCommand? {
        InstantCommand.match(text, frontmostApp: app, lastScroll: lastScroll, now: now)
    }

    // MARK: Scrolling

    func testScrollingAsPeopleSayIt() {
        XCTAssertEqual(match("scroll down"), .scroll(.notches(3)))
        XCTAssertEqual(match("Scroll up."), .scroll(.notches(-3)))
        XCTAssertEqual(match("scroll down a bit"), .scroll(.notches(1)))
        XCTAssertEqual(match("scroll down a lot"), .scroll(.notches(8)))
        XCTAssertEqual(match("scroll down 5"), .scroll(.notches(5)))
        XCTAssertEqual(match("scroll up five times"), .scroll(.notches(-5)))
        XCTAssertEqual(match("scroll down by 2 lines"), .scroll(.notches(2)))
    }

    func testPolitenessIsNotPartOfTheCommand() {
        XCTAssertEqual(match("Please scroll down."), .scroll(.notches(3)))
        XCTAssertEqual(match("Hey Goo, scroll down please"), .scroll(.notches(3)))
        XCTAssertEqual(match("can you scroll down for me"), .scroll(.notches(3)))
    }

    func testPages() {
        XCTAssertEqual(match("scroll down a page"), .scroll(.pages(1)))
        XCTAssertEqual(match("scroll up two pages"), .scroll(.pages(-2)))
        XCTAssertEqual(match("go down half a page"), .scroll(.pages(0.5)))
        XCTAssertEqual(match("scroll down a full page"), .scroll(.pages(1)))
        XCTAssertEqual(match("page down"), .scroll(.pages(1)))
        XCTAssertEqual(match("page up"), .scroll(.pages(-1)))
        XCTAssertEqual(match("another page"), .scroll(.pages(1)))
    }

    func testGoDownAloneIsNotAScroll() {
        // It is as likely to be about a menu, and the model can say which.
        XCTAssertNil(match("go down"))
        XCTAssertNil(match("move up"))
    }

    func testAMisheardOrSillyAmountIsNotGuessedAt() {
        XCTAssertNil(match("scroll down 90"))
        XCTAssertNil(match("scroll down 40 pages"))
        XCTAssertNil(match("scroll down a"))
        XCTAssertNil(match("scroll down bananas"))
    }

    func testAScrollThatIsPartOfATaskGoesToTheModel() {
        XCTAssertNil(match("scroll down to the comments"))
        XCTAssertNil(match("scroll down and tell me what it says"))
        XCTAssertNil(match("how do I scroll down"))
        XCTAssertNil(match("why won't this scroll down"))
    }

    func testScrollDistances() {
        XCTAssertEqual(ScrollAmount.notches(3).points(viewportHeight: 900), 300)
        XCTAssertEqual(ScrollAmount.notches(-1).points(viewportHeight: 900), -100)
        XCTAssertEqual(ScrollAmount.pages(1).points(viewportHeight: 1000), 850)
        XCTAssertEqual(ScrollAmount.pages(-0.5).points(viewportHeight: 1000), -425)
        // Never less than a notch, and never nothing for want of a window.
        XCTAssertEqual(ScrollAmount.pages(0.5).points(viewportHeight: 50), 100)
        XCTAssertEqual(ScrollAmount.pages(1).points(viewportHeight: 0), 680)
    }

    // MARK: Again, and a little more

    func testAgainRepeatsARecentScroll() {
        let last = InstantScroll(at: Date(timeIntervalSince1970: 995), points: 300)
        XCTAssertEqual(match("again", lastScroll: last), .repeatScroll(points: 300))
        XCTAssertEqual(match("keep going", lastScroll: last), .repeatScroll(points: 300))
        XCTAssertEqual(match("a little more", lastScroll: last), .repeatScroll(points: 150))
        let up = InstantScroll(at: Date(timeIntervalSince1970: 995), points: -300)
        XCTAssertEqual(match("a bit more", lastScroll: up), .repeatScroll(points: -150))
        XCTAssertEqual(match("another page", lastScroll: up), .scroll(.pages(-1)))
    }

    func testAgainWithNoScrollBehindItIsNotAScroll() {
        // It is "say that again", which `Intent` gets to next.
        XCTAssertNil(match("again"))
        XCTAssertNil(match("a little more"))
        let stale = InstantScroll(at: Date(timeIntervalSince1970: 900), points: 300)
        XCTAssertNil(match("again", lastScroll: stale))
    }

    func testALittleMoreIsNeverLessThanALine() {
        XCTAssertEqual(InstantCommand.scaled(60, by: 0.5), 40)
        XCTAssertEqual(InstantCommand.scaled(-60, by: 0.5), -40)
        XCTAssertEqual(InstantCommand.scaled(0, by: 0.5), 0)
    }

    // MARK: Shortcuts

    func testTabsAndZoom() {
        XCTAssertEqual(match("next tab"), .shortcut(KeyChord([.control], "tab"), name: "next tab"))
        XCTAssertEqual(
            match("go to the previous tab"),
            .shortcut(KeyChord([.control, .shift], "tab"), name: "previous tab"))
        XCTAssertEqual(match("zoom in"), .shortcut(KeyChord([.command], "="), name: "zoom in"))
        XCTAssertEqual(match("zoom out", app: "Preview"),
                       .shortcut(KeyChord([.command], "-"), name: "zoom out"))
    }

    func testBrowserShortcutsOnlyInABrowser() {
        XCTAssertEqual(match("go back", app: "Safari"),
                       .shortcut(KeyChord([.command], "["), name: "back"))
        XCTAssertEqual(match("reload", app: "Google Chrome Canary"),
                       .shortcut(KeyChord([.command], "r"), name: "reload"))
        XCTAssertEqual(match("open a new tab", app: "Arc"),
                       .shortcut(KeyChord([.command], "t"), name: "new tab"))
        // ⌘R is Reply in Mail and Run in Xcode; ⌘[ outdents code.
        XCTAssertNil(match("reload", app: "Mail"))
        XCTAssertNil(match("go back", app: "Xcode"))
        XCTAssertNil(match("go back", app: nil))
        // And not as an app called "a new tab" either.
        XCTAssertNil(match("open a new tab", app: "Mail"))
    }

    func testKnowingABrowser() {
        for name in ["Safari", "Safari Technology Preview", "Google Chrome", "Firefox",
                     "Firefox Developer Edition", "Microsoft Edge Beta", "Arc", "Brave Browser"] {
            XCTAssertTrue(InstantCommand.isBrowser(name), name)
        }
        for name in ["Mail", "Xcode", "Safarium", "Finder", ""] {
            XCTAssertFalse(InstantCommand.isBrowser(name), name)
        }
    }

    func testUndoActsOnContent() {
        let undo = match("undo that")
        XCTAssertEqual(undo, .press(KeyChord([.command], "z")))
        XCTAssertEqual(undo?.actsOnContent, true)
        XCTAssertEqual(match("next tab")?.actsOnContent, false)
        XCTAssertEqual(match("scroll down")?.actsOnContent, false)
    }

    // MARK: Pressing keys

    func testSpelledOutChords() {
        XCTAssertEqual(match("press command shift t"), .press(KeyChord([.command, .shift], "t")))
        XCTAssertEqual(match("press cmd+t"), .press(KeyChord([.command], "t")))
        XCTAssertEqual(match("Press Command-T."), .press(KeyChord([.command], "t")))
        XCTAssertEqual(match("press command plus t"), .press(KeyChord([.command], "t")))
        XCTAssertEqual(match("press command plus"), .press(KeyChord([.command], "=")))
        XCTAssertEqual(match("press the escape key"), .press(KeyChord([], "escape")))
        XCTAssertEqual(match("hit return"), .press(KeyChord([], "return")))
        XCTAssertEqual(match("press down arrow"), .press(KeyChord([], "down")))
        XCTAssertEqual(match("press option page down"), .press(KeyChord([.option], "pagedown")))
    }

    func testWhatIsNotAChord() {
        XCTAssertNil(match("press command"), "a modifier is not a key")
        XCTAssertNil(match("press command command t"))
        XCTAssertNil(match("press banana"))
        XCTAssertNil(match("press it"), "that is \u{201C}click it\u{201D}, which needs a mark")
        XCTAssertNil(match("press the button that says export"))
    }

    func testChordsInMenuOrder() {
        XCTAssertEqual(KeyChord([.command, .shift], "t").symbols, "\u{21E7}\u{2318}T")
        XCTAssertEqual(KeyChord([.command, .control], "q").modifiers, [.control, .command])
        XCTAssertEqual(KeyChord([.control], "tab").symbols, "\u{2303}Tab")
        XCTAssertEqual(KeyChord([.command], "t").keyCode, 17)
        XCTAssertEqual(KeyChord([], "escape").keyCode, 53)
    }

    func testGooWillNotQuitCloseOrDeleteForYou() {
        XCTAssertTrue(KeyChord([.command], "q").isDestructive)
        XCTAssertTrue(KeyChord([.command, .shift], "q").isDestructive)
        XCTAssertTrue(KeyChord([.command], "w").isDestructive)
        XCTAssertTrue(KeyChord([.command, .option], "w").isDestructive)
        XCTAssertTrue(KeyChord([.command], "delete").isDestructive)
        XCTAssertTrue(KeyChord([.command, .shift], "delete").isDestructive)
        XCTAssertTrue(KeyChord([.command, .option], "escape").isDestructive)
        XCTAssertFalse(KeyChord([.command], "t").isDestructive)
        XCTAssertFalse(KeyChord([], "delete").isDestructive)
        XCTAssertFalse(KeyChord([], "escape").isDestructive)
    }

    // MARK: Opening apps

    func testOpeningAnApp() {
        XCTAssertEqual(match("open Safari"), .open(app: "safari"))
        XCTAssertEqual(match("launch Xcode"), .open(app: "xcode"))
        XCTAssertEqual(match("switch to Mail"), .open(app: "mail"))
        XCTAssertEqual(match("open the Photos app"), nil)
        XCTAssertEqual(match("open Photos app"), .open(app: "photos"))
        XCTAssertEqual(match("open System Settings"), .open(app: "system settings"))
    }

    func testOpeningSomethingInsideAnAppIsAQuestion() {
        XCTAssertNil(match("open the export dialog"))
        XCTAssertNil(match("open the File menu"))
        XCTAssertNil(match("open it in Preview"))
        XCTAssertNil(match("open settings"), "this app's, as often as the system's")
        XCTAssertNil(match("open a new window"))
        XCTAssertNil(match("open Safari and go to my email"))
    }

    func testSpokenNamesFindInstalledApps() {
        let installed = ["Google Chrome", "Google Chrome Canary", "Microsoft Word", "Safari",
                         "Visual Studio Code", "Xcode", "System Settings", "Mail"]
        XCTAssertEqual(AppNameMatch.best("safari", among: installed), "Safari")
        XCTAssertEqual(AppNameMatch.best("chrome", among: installed), "Google Chrome")
        XCTAssertEqual(AppNameMatch.best("word", among: installed), "Microsoft Word")
        XCTAssertEqual(AppNameMatch.best("code", among: installed), "Visual Studio Code")
        XCTAssertEqual(AppNameMatch.best("system settings", among: installed), "System Settings")
        XCTAssertNil(AppNameMatch.best("export", among: installed))
        XCTAssertNil(AppNameMatch.best("google", among: installed), "a vendor is not an app")
    }

    func testTwoAppsAnsweringToANameIsAQuestion() {
        let installed = ["Adobe Photoshop", "Affinity Photoshop"]
        XCTAssertNil(AppNameMatch.best("photoshop", among: installed))
    }

    func testTheTranscriptSaysWhatWasDone() {
        XCTAssertEqual(InstantCommand.scroll(.notches(3)).summary, "scrolled down 3 notches")
        XCTAssertEqual(InstantCommand.scroll(.pages(-0.5)).summary, "scrolled up half a page")
        XCTAssertEqual(InstantCommand.open(app: "safari").summary, "opened safari")
    }
}

/// Where instant commands sit among the things Goo answers by itself.
final class InstantIntentTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)

    private func intent(
        _ text: String, instant: Bool = true, marker: Bool = false,
        walkthrough: Bool = false, spoken: Bool = true, lastScroll: InstantScroll? = nil
    ) -> Intent {
        Intent.of(
            text, midTask: walkthrough, hasMarker: marker, walkthroughOpen: walkthrough,
            hasSpokenAnswer: spoken, agents: false,
            instant: instant
                ? InstantContext(frontmostApp: "Safari", lastScroll: lastScroll, now: now) : nil)
    }

    func testACommandIsDoneWithoutTheModel() {
        XCTAssertEqual(intent("scroll down"), .instant(.scroll(.notches(3))))
    }

    func testTurnedOffItIsAQuestionAsBefore() {
        XCTAssertEqual(intent("scroll down", instant: false), .ask)
    }

    func testAgainIsTheScrollOnlyRightAfterOne() {
        let last = InstantScroll(at: now.addingTimeInterval(-3), points: 300)
        XCTAssertEqual(intent("again", lastScroll: last), .instant(.repeatScroll(points: 300)))
        XCTAssertEqual(intent("again"), .repeatLast)
        XCTAssertEqual(intent("say that again", lastScroll: last), .repeatLast)
    }

    func testTheWalkthroughsOwnWordsComeFirst() {
        XCTAssertEqual(intent("next", walkthrough: true), .advance)
        XCTAssertEqual(intent("stop", walkthrough: true), .stop)
        XCTAssertEqual(intent("press it", marker: true), .press)
    }

    func testAQuestionIsStillAQuestion() {
        XCTAssertEqual(intent("where is the export button"), .ask)
        XCTAssertEqual(intent("open the export dialog"), .ask)
    }
}

final class InstantSettingsTests: XCTestCase {
    func testBothAreOnUntilTurnedOff() {
        let settings = Settings(defaults: UserDefaults(suiteName: "goo.tests.\(UUID().uuidString)")!)
        XCTAssertTrue(settings.instantCommands)
        XCTAssertTrue(settings.screenshotOnlyWhenChanged)
        XCTAssertFalse(settings.mayPress, "pressing keys stays off: it is the click switch")
        settings.instantCommands = false
        settings.screenshotOnlyWhenChanged = false
        XCTAssertFalse(settings.instantCommands)
        XCTAssertFalse(settings.screenshotOnlyWhenChanged)
    }
}
