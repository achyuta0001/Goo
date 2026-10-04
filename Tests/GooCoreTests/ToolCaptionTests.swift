import XCTest
@testable import GooCore

/// What the orb says an agent is doing.
///
/// The four shapes the design names, and then the two cases the shortening
/// rule has to get right in the direction it fails.
final class ToolCaptionTests: XCTestCase {
    func testAPathIsItsLastComponent() {
        XCTAssertEqual(
            ToolCaption.text(tool: "Edit", detail: "/Users/me/Sources/Goo/AppDelegate.swift"),
            "Edit · AppDelegate.swift")
    }

    func testACommandIsKeptWhole() {
        // Where `spoken` says `Bash: git`, because it is about to be read out
        // loud by a synthesizer. A caption is looked at, and `git push` and
        // `git clean -fd` are two different things to watch happen.
        XCTAssertEqual(
            ToolCaption.text(tool: "Bash", detail: "git push"),
            "Bash · git push")
        XCTAssertEqual(ToolDenial(toolName: "Bash", detail: "git push").spoken, "Bash: git")
    }

    func testAURLIsItsHost() {
        XCTAssertEqual(
            ToolCaption.text(tool: "WebFetch", detail: "https://example.com/docs/page"),
            "WebFetch · example.com")
    }

    func testAnEmptyDetailIsJustTheToolName() {
        XCTAssertEqual(ToolCaption.text(tool: "Read", detail: ""), "Read")
        // Whitespace is empty too: a caption ending in a separator and
        // nothing looks like a caption that failed to load.
        XCTAssertEqual(ToolCaption.text(tool: "Read", detail: "   \n "), "Read")
    }

    // MARK: - The shortening rule, and which way it fails

    func testACommandWithASlashInItIsNotCutAtTheSlash() {
        // The failure being avoided. Read as a path, this captions as `main`,
        // which names neither the branch operation nor the repository.
        XCTAssertEqual(
            ToolCaption.text(tool: "Bash", detail: "git push origin/main"),
            "Bash · git push origin/main")
    }

    func testAPathWithASpaceInItIsShownWhole() {
        // The failure accepted instead: read as a command, so it is longer
        // than it needed to be. Longer is recoverable — the caption still
        // names the file, and the layer that draws it truncates.
        XCTAssertEqual(
            ToolCaption.text(tool: "Read", detail: "/Users/me/My Notes/today.md"),
            "Read · /Users/me/My Notes/today.md")
    }

    func testABareFilenameIsAlreadyItsOwnLastComponent() {
        XCTAssertEqual(ToolCaption.text(tool: "Read", detail: "index.ts"), "Read · index.ts")
    }

    func testADirectoryIsNamedByItsOwnLastComponent() {
        // A trailing slash is not a component of its own, so the caption says
        // the folder rather than an empty tail.
        XCTAssertEqual(ToolCaption.text(tool: "Glob", detail: "/tmp/build/"), "Glob · build")
    }

    func testAMultiLineCommandBecomesOneLine() {
        // A heredoc would otherwise put a line break through a caption that
        // is one line high.
        XCTAssertEqual(
            ToolCaption.text(tool: "Bash", detail: "swift test \\\n  --filter Menu"),
            "Bash · swift test \\ --filter Menu")
    }

    func testAPatternIsLeftAlone() {
        XCTAssertEqual(
            ToolCaption.text(tool: "Grep", detail: "func decode"),
            "Grep · func decode")
    }

    // MARK: - The caption a run opens with

    func testTheOpeningCaptionNamesTheFolderAsWellAsTheTask() {
        // Built from the real home directory so the assertion does not
        // depend on whose machine it runs on.
        let folder = NSHomeDirectory() + "/Developer/goo"
        XCTAssertEqual(
            ToolCaption.opening(task: "tidy the imports", folder: folder),
            "tidy the imports in ~/Developer/goo")
    }

    func testAFolderOutsideHomeIsLeftAbsolute() {
        XCTAssertEqual(
            ToolCaption.opening(task: "build it", folder: "/tmp/build"),
            "build it in /tmp/build")
    }

    func testHomeItselfIsJustTheTilde() {
        // The default, and so the one most likely to be read.
        XCTAssertEqual(
            ToolCaption.opening(task: "look around", folder: NSHomeDirectory()),
            "look around in ~")
    }

    func testAnUnrecordedFolderSaysNothingAboutWhere() {
        // Rather than "in", followed by nothing. A run whose folder was not
        // recorded is not a run happening nowhere.
        XCTAssertEqual(ToolCaption.opening(task: "tidy the imports", folder: ""),
                       "tidy the imports")
        XCTAssertEqual(ToolCaption.opening(task: "tidy the imports", folder: "   "),
                       "tidy the imports")
    }

    func testAFolderWithNoTaskIsStillWorthSaying() {
        XCTAssertEqual(ToolCaption.opening(task: "", folder: "/tmp/build"), "/tmp/build")
    }

    /// The two-stage caption the design accepts: the same attempt, named
    /// twice, and the second naming is strictly more than the first.
    func testTheDetailIsWhatTheOpeningFrameCouldNotSay() {
        let opening = ToolCaption.text(tool: "Bash", detail: "")
        let closing = ToolCaption.text(tool: "Bash", detail: "echo hello-trace")
        XCTAssertEqual(opening, "Bash")
        XCTAssertEqual(closing, "Bash · echo hello-trace")
        XCTAssertTrue(closing.hasPrefix(opening), "the caption grows rather than changing")
    }
}
