import Foundation

/// Reading the difference between two fingerprints of the screen.
///
/// The fingerprint is five fields joined by slashes — app, window title,
/// control count, a hash of the controls, and the focused element's state —
/// and what matters is not only *that* it changed but *which* field did. A
/// control appearing inside the same window is worth confirming before acting
/// on; the frontmost application changing is not something that happens by
/// accident.
public enum ScreenSignature {
    public static let fields = ["app", "window", "control count", "controls", "focus"]

    /// Names the fields that differ, so a diagnostic can say what was noticed.
    public static func describeDifference(_ before: String, _ after: String) -> String {
        let old = before.split(separator: "/", omittingEmptySubsequences: false)
        let new = after.split(separator: "/", omittingEmptySubsequences: false)
        var changed: [String] = []
        for (index, name) in fields.enumerated() where index < min(old.count, new.count) {
            if old[index] != new[index] { changed.append(name) }
        }
        return changed.isEmpty ? "screen" : changed.joined(separator: " + ")
    }

    /// Whether the user has plainly gone somewhere else.
    ///
    /// Control lists flicker: a menu opens under the pointer, a toolbar
    /// repopulates, a row is redrawn. Those are worth a second sample before
    /// believing. The application in front does not flicker — when it changes,
    /// the user did it, and waiting another half second to be sure is time
    /// spent describing a screen they have already left.
    ///
    /// The window title is not in here, though it once was. Titles rewrite
    /// themselves constantly and for reasons that are nobody's doing: a
    /// terminal restates its command on every prompt, a browser follows a page,
    /// an editor tracks the file. Watching one Terminal window for five minutes
    /// produced two hundred and eight title changes, every one of which would
    /// have been Goo deciding the user had moved on and going to look.
    public static func isStrongChange(_ before: String, _ after: String) -> Bool {
        let old = before.split(separator: "/", omittingEmptySubsequences: false)
        let new = after.split(separator: "/", omittingEmptySubsequences: false)
        guard let first = old.first, let second = new.first else { return false }
        return first != second
    }
}

/// What the screen was when a picture of it was taken.
public struct ScreenContext: Equatable, Sendable {
    public let app: String
    public let windowTitle: String?

    public init(app: String, windowTitle: String?) {
        self.app = app
        self.windowTitle = windowTitle
    }
}

/// Whether an answer is about a screen the user has already left.
///
/// Every answer describes a photograph. Between the shutter and the first
/// spoken word there is a capture, a round trip to the model, and however long
/// the model took to think — comfortably a second or two, and much longer when
/// the answer is a paragraph. Somebody following instructions is often quicker
/// than that: told to press command-space they press it, type the name and
/// press return before the sentence about typing the name has begun.
///
/// Reading that sentence out anyway is worse than saying nothing. It is not
/// merely late, it is wrong — it describes a window that has gone, and it
/// tells the user to do something they have finished doing.
public enum Staleness {
    /// - Parameters:
    ///   - captured: the screen at the moment the picture was taken.
    ///   - now: the screen as the answer starts coming back.
    ///   - retriesUsed: how many times this question has already been abandoned.
    /// - Returns: whether to drop this answer and take a fresh look instead.
    public static func hasMovedOn(
        from captured: ScreenContext, to now: ScreenContext, retriesUsed: Int
    ) -> Bool {
        // Once. Twice would mean a user moving faster than Goo can ever answer,
        // and the right response to that is to answer, not to keep quiet.
        guard retriesUsed < 1 else { return false }

        // Only the application. A window title changes for reasons that have
        // nothing to do with the user going anywhere — a document renaming
        // itself, a tab loading, a terminal writing its own title bar — and
        // throwing away a good answer over one would leave Goo mute.
        return captured.app != now.app
    }
}
