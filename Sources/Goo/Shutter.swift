import AppKit

/// Photographs the real screen for the harnesses that need to show what they
/// drew.
///
/// `screencapture` rather than an offscreen render, and the same reasoning
/// everywhere it is used: every overlay Goo draws is a click-through window
/// composited over other applications, and a view asked to draw itself into a
/// bitmap shows the view, not the composite — the exact thing under test.
///
/// A shot that did not get written must never be counted as one that did, so
/// this reports rather than returning quietly: `--markshot` was built around
/// that rule and the two harnesses written since each grew their own copy of
/// it. One copy now.
enum Shutter {
    /// - Returns: whether the frame reached disk.
    @discardableResult
    static func shoot(_ name: String, into folder: String, announce: Bool = true) -> Bool {
        guard let screen = NSScreen.main else {
            if announce { print("    no main screen — \(name).png not written") }
            return false
        }
        let bounds = screen.frame
        let path = "\(folder)/\(name).png"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x",
                          "-R0,0,\(Int(bounds.width)),\(Int(bounds.height))",
                          path]
        do { try task.run() } catch {
            if announce { print("    could not write \(path): \(error.localizedDescription)") }
            return false
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            if announce { print("    screencapture failed for \(path)") }
            return false
        }
        if announce { print("    \(path)") }
        return true
    }

    /// Makes the folder, and says so when it cannot — a harness writing frames
    /// into a directory that does not exist reports success and leaves nothing.
    static func prepare(_ folder: String) {
        try? FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true)
    }
}
