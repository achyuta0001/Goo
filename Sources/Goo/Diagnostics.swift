import AppKit
import GooCore

/// Writes what Goo believes about itself to a file.
///
/// The failures that are hardest to chase are the silent ones: a hotkey that
/// stops arriving because accessibility was quietly revoked, or a microphone
/// that yields nothing. From outside the process none of that is visible — a
/// permission check run from a terminal reports the terminal's grants, not the
/// app's. So the app writes down its own view.
enum Diagnostics {
    static var fileURL: URL {
        Settings.supportDirectory.appendingPathComponent("status.json")
    }

    /// Set by the parts that can only report from inside.
    static var lastHotkeyAt: Date?
    static var lastListenStartedAt: Date?
    /// How many words the last hold heard — not the words. This file is
    /// rewritten all day and read by whoever is debugging; what was said
    /// belongs in the transcript, which the dashboard discloses.
    static var lastTranscriptWords: Int?
    static var lastListenError: String?
    static var hotkeyMonitorArmed = false

    /// Records why an uncaught exception killed the app.
    ///
    /// AppKit turns an exception raised during layout into an immediate crash,
    /// and a menu-bar app dying is invisible — it simply stops answering. The
    /// reason is worth having written down before the process goes.
    static func installExceptionHandler() {
        NSSetUncaughtExceptionHandler { exception in
            let text = """
                \(ISO8601DateFormatter().string(from: Date()))
                \(exception.name.rawValue): \(exception.reason ?? "no reason")
                \(exception.callStackSymbols.prefix(12).joined(separator: "\n"))
                """
            let url = Settings.supportDirectory.appendingPathComponent("last-crash.txt")
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// What was last written, minus the timestamp, so an unchanged heartbeat
    /// does not touch the disk.
    private static var lastWritten: Data?

    static func write(state: String, sessionRunning: Bool, voice: String) {
        var payload: [String: Any] = [
            "state": state,
            "claudeSessionRunning": sessionRunning,
            "voice": voice,
            "neuralInstalled": KokoroVoice.isInstalled,
            "hotkeyMonitorArmed": hotkeyMonitorArmed,
            "talkChord": TalkChord.current.symbols,
        ]
        for permission in Permission.allCases {
            payload["permission.\(permission.rawValue)"] = permission.isGranted
        }
        if let lastHotkeyAt {
            payload["lastHotkeyAt"] = ISO8601DateFormatter().string(from: lastHotkeyAt)
        }
        if let lastListenStartedAt {
            payload["lastListenStartedAt"] = ISO8601DateFormatter().string(from: lastListenStartedAt)
        }
        if let lastTranscriptWords {
            payload["lastTranscriptWords"] = lastTranscriptWords
        }
        if let lastListenError {
            payload["lastListenError"] = lastListenError
        }

        guard let body = try? JSONSerialization.data(
            withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        else { return }

        // The heartbeat runs every twenty seconds for as long as Goo is open,
        // and almost every one of those says exactly what the last one said.
        // Writing it anyway is four thousand pointless disk writes a day, and
        // on a laptop each is a reason to spin something up.
        guard body != lastWritten else { return }
        lastWritten = body

        payload["writtenAt"] = ISO8601DateFormatter().string(from: Date())
        guard let stamped = try? JSONSerialization.data(
            withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? stamped.write(to: fileURL, options: .atomic)
    }
}
