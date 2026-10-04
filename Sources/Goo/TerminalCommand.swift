import AppKit

/// Runs a shell line in a new Terminal window.
///
/// Through a `.command` file, which is what Terminal opens by double-click,
/// rather than by scripting Terminal: AppleScript would need Automation
/// permission, one more prompt standing between a button and what it does.
enum TerminalCommand {
    static func run(_ command: String) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("goo-\(UUID().uuidString.prefix(8)).command")
        // A login shell, so the user's PATH — where `claude` was installed —
        // is the one the line runs with.
        let script = "#!/bin/zsh -l\n\(command)\n"
        // Created with its permissions rather than chmod'ed after, so it is
        // never briefly readable by anyone else.
        guard FileManager.default.createFile(
            atPath: url.path, contents: Data(script.utf8),
            attributes: [.posixPermissions: 0o700])
        else {
            Log.ui.error("could not write a Terminal script at \(url.path)")
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// A path made safe to paste into a shell line: single-quoted, with any
    /// single quote inside it closed, escaped and reopened.
    static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
