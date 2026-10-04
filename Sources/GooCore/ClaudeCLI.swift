import Foundation

/// Locates the Claude Code CLI.
///
/// A menu-bar app is launched by `launchd`, not a shell, so it inherits none of
/// the user's `PATH`. The install locations are checked directly instead.
public enum ClaudeCLI {
    public static let candidatePaths: [String] = [
        "\(NSHomeDirectory())/.claude/local/claude",
        "\(NSHomeDirectory())/.local/bin/claude",
        "/opt/homebrew/bin/claude",
        "/usr/local/bin/claude",
        "/usr/bin/claude",
    ]

    /// The last answer, and when it was given.
    ///
    /// The setup window asks once a second for as long as it is open, so that
    /// somebody who installs the CLI while looking at it sees the answer
    /// change. Which is fine when the answer is a file that exists, and not
    /// fine at all when it is not: the fallback below starts a login shell, so
    /// exactly the people who have not installed Claude Code — the ones staring
    /// at that window — got one forked every second.
    private static var cached: (path: String?, at: Date)?

    /// How long a "not found" is trusted. Short enough that installing the CLI
    /// is noticed while the window is still open, long enough that asking
    /// repeatedly costs nothing.
    private static let negativeTTL: TimeInterval = 5

    public static func resolve() -> String? {
        let fm = FileManager.default

        // A path that still exists needs no rechecking, and a recent miss needs
        // no shell.
        if let cached {
            if let path = cached.path, fm.isExecutableFile(atPath: path) { return path }
            if cached.path == nil, Date().timeIntervalSince(cached.at) < negativeTTL {
                return nil
            }
        }

        for path in candidatePaths where fm.isExecutableFile(atPath: path) {
            cached = (path, Date())
            return path
        }
        // Last resort: ask a login shell, which does have the user's PATH.
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: "/bin/zsh")
        probe.arguments = ["-lc", "command -v claude"]
        let pipe = Pipe()
        probe.standardOutput = pipe
        probe.standardError = FileHandle.nullDevice
        guard (try? probe.run()) != nil else {
            cached = (nil, Date())
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        probe.waitUntilExit()
        let path = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let found = fm.isExecutableFile(atPath: path) ? path : nil
        cached = (found, Date())
        return found
    }
}
