import Foundation

/// What an agent is doing, as a caption on an orb.
///
/// `Edit · 4 steps` names the verb. `Edit · AppDelegate.swift` names the
/// object, and the object is the half that can be judged: an agent editing
/// something is unremarkable, an agent editing *that* is a thing you either
/// expected or did not.
///
/// A third rendering beside `ToolDenial.spoken` and `.written`, and different
/// from both for the reasons each of those wrote down. `spoken` cuts a command
/// back to its program, because a synthesizer handed shell text reads the
/// punctuation out loud. `written` keeps every character, because a record is
/// not a sentence and `git push` and `git clean -fd` are two things to allow.
/// A caption is a glance at a small orb: it wants the command whole, for the
/// same reason the record does, and it wants the *last component* of a path,
/// because `AppDelegate.swift` is the object while
/// `/Users/…/Sources/Goo/AppDelegate.swift` is a line of text on a 200-point
/// orb.
///
/// Length is left alone. The caption layer truncates — `--agentorbshot` draws
/// one long enough to prove it — and a cap here would be a second opinion
/// about the same pixels, decided where the pixels are not.
public enum ToolCaption {
    /// Between the tool and its object. A middle dot rather than a colon,
    /// which `spoken` and `written` already use for the same pair; the orb is
    /// glanced at rather than read, and the two halves want equal weight.
    private static let separator = " · "

    /// The tool, and what it is doing it to.
    ///
    /// The bare tool name when the input carried nothing worth repeating:
    /// `Read` says more than `Read · ` with an empty tail, and every tool has
    /// inputs Goo does not know the shape of.
    public static func text(tool: String, detail: String) -> String {
        let object = object(in: detail)
        return object.isEmpty ? tool : tool + separator + object
    }

    /// The caption a run opens with, before it has reached for anything.
    ///
    /// The task says what was asked for. The folder says where it is being
    /// done, and that is the disclosure: an agent runs with
    /// `--permission-mode acceptEdits` in a directory the user picked, for
    /// minutes, unattended — and "writing files" and "writing files *in
    /// ~/Developer/goo*" are different things to be told.
    ///
    /// Abbreviated to a tilde rather than shortened to the last component.
    /// `goo` could be anywhere; `~/Developer/goo` is a place. The home
    /// directory is also the default, so it is the one most likely to be
    /// read, and `~` is how it is read.
    public static func opening(task: String, folder: String) -> String {
        let place = abbreviated(folder)
        guard !place.isEmpty else { return task }
        return task.isEmpty ? place : task + " in " + place
    }

    /// A path with the home directory written as `~`, and an empty string
    /// left empty — a run whose folder was not recorded says nothing about
    /// where it is rather than claiming to be nowhere.
    static func abbreviated(_ folder: String) -> String {
        let trimmed = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return (trimmed as NSString).abbreviatingWithTildeInPath
    }

    /// The object, shortened only where shortening loses nothing.
    ///
    /// Which of the three shapes this is has to be read out of the string,
    /// because `ToolDenial.detail(from:)` hands back the winning value and not
    /// the key it came from — `command`, `file_path`, `path`, `url`,
    /// `pattern`, `description`, in that order. Two things separate them in
    /// practice: a URL carries a scheme, and a command carries a space.
    ///
    /// So the failure this can have is a path with a space in it, which reads
    /// as a command and is shown whole. That is a caption longer than it
    /// needed to be, not a caption naming the wrong thing, and it is the
    /// direction to fail in: a command mistaken for a path would be cut at
    /// its last slash, and `git push origin/main` would caption as `main`.
    ///
    /// If the exact shape is ever wanted, the decoder is where it lives —
    /// `ClaudeEvent.toolCall` could carry the key that won instead of only
    /// its value, and this guess would go away. The design asked for the
    /// value, so this reads the value.
    static func object(in detail: String) -> String {
        // Newlines first: a heredoc or a multi-line command would otherwise
        // put a line break through a one-line caption.
        let flattened = detail.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !flattened.isEmpty else { return "" }

        if flattened.contains("://"), let host = URL(string: flattened)?.host {
            return host
        }
        // A command, kept whole. `Bash · git push` is the disclosure; `Bash ·
        // git` is the thing `spoken` says because it is going to be heard.
        if flattened.contains(" ") { return flattened }
        // One word with slashes in it is a path, and its last component is
        // what names the file. A trailing slash is not a component, which
        // `split` already drops, so a directory captions as its own name.
        guard let tail = flattened.split(separator: "/").last.map(String.init),
              !tail.isEmpty
        else { return flattened }
        return tail
    }
}
