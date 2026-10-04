import XCTest
@testable import GooCore

final class SessionLeftoversTests: XCTestCase {
    func testTheFolderIsNamedTheWayTheCLINamesIt() {
        // Read off a real Mac: the support directory, space and all.
        let folder = SessionLeftovers.folder(
            for: URL(fileURLWithPath: "/Users/someone/Library/Application Support/Goo"),
            configDirectory: URL(fileURLWithPath: "/Users/someone/.claude"))
        XCTAssertEqual(
            folder.path,
            "/Users/someone/.claude/projects/-Users-someone-Library-Application-Support-Goo")
    }

    func testTheConfigDirectoryFollowsClaudeConfigDir() {
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertEqual(
            SessionLeftovers.configDirectory(environment: [:], home: home).path,
            "/Users/someone/.claude")
        XCTAssertEqual(
            SessionLeftovers.configDirectory(
                environment: ["CLAUDE_CONFIG_DIR": "/elsewhere/claude"], home: home).path,
            "/elsewhere/claude")
    }

    func testTheSweepTakesSessionsAndLeavesEverythingElse() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("memory"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.jsonl", "b.jsonl", "notes.md"] {
            FileManager.default.createFile(
                atPath: folder.appendingPathComponent(name).path, contents: Data("x".utf8))
        }

        XCTAssertEqual(SessionLeftovers.sweep(folder), 2)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(left, ["memory", "notes.md"])
    }

    func testASweepOfAFolderThatIsNotThereDoesNothing() {
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)")
        XCTAssertEqual(SessionLeftovers.sweep(missing), 0)
    }

    func testTheTalkSessionIsNotWrittenToDisk() {
        let configuration = ClaudeSession.Configuration(
            cliPath: "/usr/bin/true",
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            systemPrompt: "x")
        XCTAssertTrue(configuration.arguments.contains("--no-session-persistence"))
    }
}

extension SessionLeftoversTests {
    func testASymlinkedFolderIsNamedByWhereItReallyIs() {
        // /tmp is a symlink to /private/tmp on every Mac.
        let folder = SessionLeftovers.folder(
            for: URL(fileURLWithPath: "/tmp"),
            configDirectory: URL(fileURLWithPath: "/c"))
        XCTAssertEqual(folder.lastPathComponent, "-private-tmp")
    }
}
