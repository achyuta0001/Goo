import Foundation

/// What Goo keeps, in words.
///
/// Two facts the interface has never stated. Goo keeps the newest forty
/// pictures of the user's screen on disk, pruned after each turn that
/// captured one; and the transcript holds two hundred turns of what was sent
/// with each of them.
///
/// Stating that is disclosure. The control question was first answered "tell
/// me, don't ask me"; on 2026-09-26 the owner reversed it, and the dashboard
/// now has "Delete history…" beside "Reveal in Finder" (see
/// `SessionLog.forgetHistory`). This type still only says what is kept.
public enum Retention {
    /// The count, the size and the path, in one line.
    ///
    /// Read off the folder rather than off the log, by whoever calls this.
    /// The log knows which turns have a thumbnail; the folder knows what is
    /// actually on the disk, and a disclosure should be read from the disk.
    public static func line(pictures: Int, bytes: Int, path: String) -> String {
        var parts: [String] = []
        switch pictures {
        case 0:
            // Said rather than left out. "Nothing is kept" is as much a fact
            // about Goo as a number is, and a line that disappears when the
            // count is zero is a line nobody can trust when it reappears.
            parts.append("No pictures kept")
        case 1:
            parts.append("1 picture of your screen")
        default:
            parts.append("\(pictures) pictures of your screen")
        }
        if pictures > 0 {
            parts.append(size(bytes))
        }
        let place = ToolCaption.abbreviated(path)
        if !place.isEmpty { parts.append(place) }
        return parts.joined(separator: " · ")
    }

    /// The policy, in a sentence: how many survive, and when the rest go.
    ///
    /// Separate from the line because they answer different questions — "what
    /// is there" against "what will happen to it" — and because the number in
    /// it has to come from whatever the pruning actually passes, not from a
    /// second copy of it written out here.
    public static func policy(keepingNewest count: Int) -> String {
        count == 1
            ? "The newest one is kept. Older pictures are deleted after each turn."
            : "The newest \(count) are kept. Older pictures are deleted after each turn."
    }

    /// Bytes as somebody would say them: file-style units, so a megabyte is
    /// the megabyte written on a disk rather than the one in a header.
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
