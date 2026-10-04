import Foundation
import GooCore

/// Replays the picture rule over every turn on record.
///
/// The rule decides whether a screenshot goes up with a turn, and a screenshot
/// is 1,800–2,300 tokens — most of what a turn costs. Whether it judges well
/// was answered twice by replaying the predicate over the transcript by hand,
/// and both times the number that came out of it went into a note as though it
/// were an observation. One of those, "it is skipped on the 10% of questions
/// that provably are not about the screen", was never observed at all: the rule
/// was inert, and `screenshotWanted` did not exist to catch it.
///
/// So this is the replay, as a command. It reads what happened from
/// `transcript.json` and what the rule says now from the code in this binary,
/// and prints the turns where they disagree — which is both a drift check on
/// the rule and the list of sentences a widening would have to justify.
enum PictureRuleTest {
    /// Judges sentences given on the command line, for tuning the rule
    /// against the ones the transcript says it gets wrong.
    static func judge(_ sentences: [String]) {
        for sentence in sentences {
            let needs = Prompt.needsTheScreen(sentence)
            print("\(needs ? "picture" : "no picture ")  \(sentence)")
        }
        exit(0)
    }

    static func run(path: String?) {
        let url = path.map { URL(fileURLWithPath: $0) } ?? Thumbnails.directory
            .deletingLastPathComponent().appendingPathComponent("transcript.json")
        guard let data = try? Data(contentsOf: url) else {
            print("no transcript at \(url.path)")
            exit(1)
        }
        guard let turns = decodeTurns(data) else {
            print("could not read \(url.path)")
            exit(1)
        }

        // Only turns carrying the rule's own verdict. The rest predate the
        // field and say nothing about the rule, and counting them as "no"
        // is how the 10% figure was invented.
        let judged = turns.filter { $0.screenshotWanted != nil }
        print("\(turns.count) turns on file, \(judged.count) with a rule verdict recorded\n")

        var wouldWithhold: [Turn] = []
        var drifted: [(Turn, Bool, Bool)] = []
        for turn in judged {
            let now = Prompt.needsTheScreen(turn.heard)
            if let then = turn.screenshotWanted, then != now {
                drifted.append((turn, then, now))
            }
            if turn.screenshotSent == true, !now { wouldWithhold.append(turn) }
        }

        let sent = judged.filter { $0.screenshotSent == true }
        print("pictures sent: \(sent.count) of \(judged.count)")
        print("the rule as it stands now would withhold \(wouldWithhold.count) of them:")
        for turn in wouldWithhold { print("    \(turn.heard)") }

        if !drifted.isEmpty {
            print("\nthe rule has changed its mind since these turns were recorded:")
            for (turn, then, now) in drifted {
                print("    was \(then ? "yes" : "no") → now \(now ? "yes" : "no")  \(turn.heard)")
            }
        }

        // What the sent ones cost, at the measured size of a screenshot. Said
        // as a range because that is what was measured; a single number here
        // would be a figure nobody took.
        let saved = wouldWithhold.count
        print("""

            \(saved) fewer pictures is roughly \(saved * 1_800)–\(saved * 2_300) tokens \
            across \(judged.count) turns
            """)

        // The other direction, which is the one that costs an answer rather
        // than tokens: a turn the rule would withhold today and that was
        // answered using the screen.
        print("\nturns the rule withheld, in its own words:")
        for turn in judged where turn.screenshotWanted == false {
            let guardTook = turn.screenshotSent == true
            print("    \(guardTook ? "a guard overruled it — " : "")\(turn.heard)")
        }
        exit(0)
    }

    private static func decodeTurns(_ data: Data) -> [Turn]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let turns = try? decoder.decode([Turn].self, from: data) { return turns }
        struct Wrapper: Decodable { let turns: [Turn] }
        return try? decoder.decode(Wrapper.self, from: data).turns
    }
}
