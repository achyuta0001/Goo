import Foundation

/// Screenshots the Claude CLI kept on Goo's behalf before Goo told it not to.
///
/// Until `--no-session-persistence`, every talk turn — picture included — was
/// written by the CLI into a session file under `~/.claude/projects`, named
/// after the working directory, and never deleted. Those files are of no use
/// to anyone: Goo never resumes the talk session. They are also the one copy
/// of the user's screen that the dashboard's "the newest 40 are kept" did not
/// count. Sweeping them is what makes that line true for people who used Goo
/// before the flag.
///
/// Only session transcripts (`.jsonl`) in the one folder that belongs to
/// Goo's own support directory. Nothing the user made, and no other project.
public enum SessionLeftovers {
    /// The folder the CLI keeps sessions in for a given working directory:
    /// its path with every character that is not a letter or a digit turned
    /// into a dash. From the real path, as the CLI's own working directory
    /// is: a symlinked support folder would otherwise be swept under a name
    /// the CLI never used.
    public static func folder(for workingDirectory: URL, configDirectory: URL) -> URL {
        let name = String(RealPath.of(workingDirectory).map {
            $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-"
        })
        return configDirectory
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    /// Where the CLI keeps its state: `CLAUDE_CONFIG_DIR` when it is set,
    /// `~/.claude` otherwise.
    public static func configDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let custom = environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return home.appendingPathComponent(".claude", isDirectory: true)
    }

    /// Deletes the session transcripts in `folder` and returns how many went.
    @discardableResult
    public static func sweep(_ folder: URL, fileManager: FileManager = .default) -> Int {
        let files = (try? fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for file in files where file.pathExtension == "jsonl" {
            if (try? fileManager.removeItem(at: file)) != nil { removed += 1 }
        }
        return removed
    }
}
