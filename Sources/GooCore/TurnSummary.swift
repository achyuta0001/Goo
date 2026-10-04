import Foundation

/// What went up with a turn, in a line.
///
/// The dashboard shows what Goo said. It does not show what Goo *sent*, and
/// that is the half with the consequences in it: a photograph of the screen
/// either went to a model or it did not, and when it did not, one of two
/// judgements said so.
///
/// Which one matters more than whether. `screenshotWanted` is what the
/// language rule made of the question; `screenshotSent` is what happened once
/// four guards had their say. The two disagreeing is exactly a guard
/// overruling the rule — and until 2026-09-17 that disagreement was every
/// single turn, invisibly, because only the outcome was written down. A line
/// that collapsed them back into "picture: yes" would rebuild the hole the
/// second field was added to close.
///
/// A pure function over a `Turn`, so the wording is testable and only the view
/// is not.
public enum TurnSummary {
    /// The picture verdict alone, which a view may want to colour or weight
    /// differently from the rest of the line.
    ///
    /// Six outcomes, and the two that look like mistakes are the two worth
    /// reading:
    ///
    /// - **the rule said no and a picture went anyway** — a guard overruled
    ///   it. Ordinary mid-walkthrough, where anything said is about the
    ///   screen by definition; worth reading twice anywhere else.
    /// - **the rule asked for one and none arrived** — screen recording is
    ///   off, or the capture failed, and an answer was composed blind about a
    ///   question the rule read as being about the screen.
    ///
    /// Written as conditions rather than a switch over two optionals: the
    /// combinations are the point of the function, and each one should be
    /// legible on its own line.
    public static func picture(for turn: Turn) -> String {
        // No outcome recorded at all. Not "no picture" — the transcript is a
        // ring buffer holding turns written before these fields existed, and
        // "no picture" would be a claim about them that nothing recorded.
        guard let sent = turn.screenshotSent else { return "picture not recorded" }

        // An outcome with no rule verdict beside it: stated plainly, with
        // nothing attributed to a judgement that was not written down.
        guard let wanted = turn.screenshotWanted else {
            return sent ? "picture sent" : "no picture"
        }

        if sent {
            return wanted
                ? "picture sent"
                : "picture sent — the rule said no, a guard took one anyway"
        }
        return wanted
            ? "no picture — the rule asked for one and none arrived"
            : "no picture — withheld by the rule"
    }

    /// The whole line: the picture, then what was described to the model in
    /// its place and beside it.
    ///
    /// The counts are the other half of the disclosure. A turn with no
    /// picture still sent the accessibility tree of whatever was in front of
    /// the user, and ninety menu items is not a small thing to have sent
    /// about the application they are working in.
    public static func line(for turn: Turn) -> String {
        var parts = [picture(for: turn)]

        if let elements = turn.elementCount {
            // Nothing readable is a fact about the turn rather than an
            // absence of one: it is what the briefing says out loud, and it
            // is why the answer could not point at anything.
            parts.append(elements == 0
                ? "no controls readable"
                : count(elements, "control", "controls"))
        }

        if let menus = turn.menuCount {
            if menus == 0 {
                parts.append("no menus")
            } else {
                parts.append(count(menus, "menu", "menus") + listing(turn.menusListed))
            }
        }

        return parts.joined(separator: " · ")
    }

    /// Whether the menus were spelled out or pointed back at an earlier copy,
    /// and nothing at all when no verdict was recorded.
    private static func listing(_ menusListed: Bool?) -> String {
        guard let menusListed else { return "" }
        return menusListed ? ", listed" : ", pointed back at"
    }

    /// "1 control", "12 controls". Written out because "1 controls" in a line
    /// about what was disclosed reads as a line nobody checked.
    private static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
    }
}
