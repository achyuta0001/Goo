import Foundation

/// Rewrites model output into something a synthesizer reads well.
///
/// Even with a good voice, the robotic feel mostly comes from reading text that
/// was written to be seen: asterisks, arrows, slashes, and abbreviations that
/// get spelled out letter by letter.
public enum SpeechText {
    /// Modifier symbols and their names. A synthesizer given "⌘N" says nothing
    /// useful at all, and "Cmd+N" comes out as "cmd plus en".
    private static let keySymbols: [(String, String)] = [
        ("\u{2318}", "command "), ("\u{2325}", "option "), ("\u{2303}", "control "),
        ("\u{21E7}", "shift "), ("\u{232B}", "delete "), ("\u{21A9}", "return "),
        ("\u{21E5}", "tab "), ("\u{238B}", "escape "),
    ]

    private static let keyWords: [(String, String)] = [
        ("cmd", "command"), ("opt", "option"), ("ctrl", "control"),
        ("alt", "option"), ("esc", "escape"),
    ]

    private static let expansions: [(String, String)] = [
        ("e.g.", "for example"),
        ("i.e.", "that is"),
        ("etc.", "and so on"),
        ("vs.", "versus"),
        ("&", " and "),
        ("->", " to "),
        ("=>", " to "),
        ("...", "…"),
    ]

    /// Characters that are decoration in writing and noise out loud.
    private static let strippable = CharacterSet(charactersIn: "*_`#|~<>[]{}")

    public static func normalize(_ text: String) -> String {
        var result = text

        result = spellKeyboardShortcuts(in: result)

        // A spoken path is unlistenable, and the leading directories are never
        // the point. Say the last component and let the dashboard show the rest.
        result = result.replacingOccurrences(
            of: #"(?:~|\.{1,2})?(?:/[\w.\-]+){2,}/?"#,
            with: "$0", options: .regularExpression)
        result = Self.shortenPaths(in: result)

        for (from, to) in expansions {
            result = result.replacingOccurrences(of: from, with: to)
        }

        result = String(String.UnicodeScalarView(
            result.unicodeScalars.filter { !strippable.contains($0) }))

        // Any slash left is a lone one, as in "and/or", where the word helps.
        result = result.replacingOccurrences(of: "/", with: " slash ")

        result = result.replacingOccurrences(
            of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Turns keyboard shortcuts into the words a person would say.
    ///
    /// "⌘N" becomes "command N", "Cmd+Shift+4" becomes "command shift 4". The
    /// plus signs go: nobody says "plus" when reading a shortcut aloud.
    /// A failure, said in a sentence rather than read out in full.
    ///
    /// The model's error text is written for a log: it can be a paragraph, a
    /// JSON fragment, a stack. Reading one aloud is worse than useless — it is
    /// long, it is unintelligible by ear, and it arrives when something has
    /// already gone wrong. The first sentence usually carries the whole of what
    /// a listener can act on, and the rest is for the transcript.
    public static func spokenFailure(_ text: String) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "Something went wrong on Claude's side." }

        // Anything that looks like machine output is not worth attempting.
        guard !cleaned.hasPrefix("{"), !cleaned.hasPrefix("[") else {
            return "Something went wrong on Claude's side."
        }

        let firstSentence = cleaned.prefix(while: { $0 != "." })
        let candidate = firstSentence.count < cleaned.count
            ? String(firstSentence) + "."
            : cleaned
        guard candidate.count <= 160 else {
            return "Something went wrong on Claude's side."
        }
        return candidate
    }

    static func spellKeyboardShortcuts(in text: String) -> String {
        var result = text
        for (symbol, word) in keySymbols {
            result = result.replacingOccurrences(of: symbol, with: word)
        }

        // Only touch a "+" that actually joins two key names, so "2 + 2" and
        // "C++" are left alone.
        let pattern = #"\b([A-Za-z][A-Za-z0-9]{0,6})\s*\+\s*(?=[A-Za-z0-9\u2318\u2325\u2303\u21E7])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }

        var previous = ""
        // A three-part shortcut needs more than one pass.
        while previous != result {
            previous = result
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result, range: range, withTemplate: "$1 ")
        }

        for (short, long) in keyWords {
            result = result.replacingOccurrences(
                of: "\\b\(short)\\b", with: long,
                options: [.regularExpression, .caseInsensitive])
        }
        return result
    }

    /// Replaces each multi-segment path with its final component.
    private static func shortenPaths(in text: String) -> String {
        let pattern = #"(?:~|\.{1,2})?(?:/[\w.\-]+){2,}/?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let full = NSRange(text.startIndex..., in: text)

        var result = text
        for match in regex.matches(in: text, range: full).reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            let path = String(text[range])
            let last = path.split(separator: "/").last.map(String.init) ?? path
            guard let replaceRange = Range(match.range, in: result) else { continue }
            result.replaceSubrange(replaceRange, with: last)
        }
        return result
    }

    /// How long to hold before the next sentence, so answers breathe instead of
    /// running together at a constant clip.
    public static func pause(after sentence: String) -> TimeInterval {
        guard let last = sentence.last else { return 0.12 }
        switch last {
        case "?": return 0.34
        case "!": return 0.28
        case ".", "…": return 0.24
        case ",", ";", ":": return 0.14
        default: return 0.12
        }
    }
}
