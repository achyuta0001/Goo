import Foundation

/// What went wrong, read from the error text Claude Code puts in a failed
/// result.
///
/// Every failure used to be said the same way, and the sentence it was said
/// with — restart the session — fixes only a crash. Somebody out of their
/// usage allowance, signed out, or offline was told to do the one thing that
/// would not help.
///
/// Deliberately narrow. The phrases matched are the CLI's own, checked
/// against the strings in the shipped binary, and the CLI has many other
/// messages that share words with them — "Subagent nesting limit reached",
/// "Context limit reached", "Budget limit reached" — which are not a usage
/// allowance and must keep their own text. So is an agent's ordinary prose
/// about a flaky network. Anything not recognised falls back to the text's
/// own first sentence, which is what was said for everything before.
public enum ClaudeFailure: Equatable {
    case notSignedIn
    /// `resets` is the when, with its preposition: "at 3pm", "in 2 hours".
    case usageLimit(resets: String?)
    case offline
    case overloaded
    case other

    /// Longer than this is prose, not one of the CLI's one-line errors.
    static let longestError = 300

    public init(errorText: String) {
        let text = errorText.lowercased()
        guard errorText.count <= Self.longestError else {
            self = .other
            return
        }
        if text.contains("please run /login") || text.contains("invalid api key")
            || text.contains("not logged in") {
            self = .notSignedIn
        } else if text.contains("usage limit") || text.contains("5-hour limit")
                    || text.contains("weekly limit") || text.contains("hit your limit") {
            self = .usageLimit(resets: Self.resetTime(in: errorText))
        } else if text.contains("overloaded_error") || text.hasPrefix("api error: 529") {
            self = .overloaded
        } else if text.hasPrefix("api error: connection error")
                    || text.hasPrefix("request timed out")
                    || (text.hasPrefix("api error") && (text.contains("enotfound")
                        || text.contains("econnrefused") || text.contains("econnreset"))) {
            self = .offline
        } else {
            self = .other
        }
    }

    /// The sentence to say.
    ///
    /// - Parameter errorText: the original text, for `.other`, which says its
    ///   own first sentence.
    public func spoken(from errorText: String) -> String {
        switch self {
        case .notSignedIn:
            return "Claude Code is not signed in. Open Goo's setup window to sign in."
        case .usageLimit(let resets?):
            return "You have reached your Claude usage limit. It resets \(resets)."
        case .usageLimit(nil):
            return "You have reached your Claude usage limit for now."
        case .offline:
            return "I can't reach Claude. Check your internet connection."
        case .overloaded:
            return "Claude is overloaded right now. Try again in a minute."
        case .other:
            return SpeechText.spokenFailure(errorText)
        }
    }

    /// When the limit resets, as a phrase that follows "It resets": "at 3pm"
    /// out of "resets 3pm", "at 3pm" out of "resets at 3pm", "in 2 hours" out
    /// of "resets in 2 hours", "at Oct 3, 2pm" out of "resets Oct 3, 2pm".
    /// Everything up to a bracket, a full stop, a bar or the end.
    static func resetTime(in text: String) -> String? {
        guard let range = text.range(of: "resets ", options: .caseInsensitive) else { return nil }
        var when = text[range.upperBound...]
            .prefix { $0 != "(" && $0 != "|" && $0 != "\n" }
            .trimmingCharacters(in: .whitespaces)
        if when.hasSuffix(".") { when.removeLast() }
        guard !when.isEmpty else { return nil }
        let lower = when.lowercased()
        if lower.hasPrefix("at ") || lower.hasPrefix("in ") || lower.hasPrefix("on ") {
            return when
        }
        return "at " + when
    }
}
