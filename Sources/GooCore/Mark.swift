import Foundation

/// A thing on screen the model wants indicated: a spot, or an area.
public struct Mark: Equatable, Sendable, Codable {
    /// How the thing is drawn, and therefore what it means.
    ///
    /// `circle` is parsed and drawn but not taught in the prompt — a model
    /// that reaches for it is served, and nothing spends prompt on it until
    /// something asks.
    public enum Shape: String, Sendable, Codable {
        case box, circle, highlight
    }

    public let x: Double
    public let y: Double
    /// Absent when the accessibility tree is expected to know how big the
    /// thing is. Present only for regions that were never in the element list.
    public let width: Double?
    public let height: Double?
    public let shape: Shape
    public let label: String

    public init(x: Double, y: Double,
                width: Double? = nil, height: Double? = nil,
                shape: Shape = .box, label: String) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.shape = shape
        self.label = label
    }

    private enum CodingKeys: String, CodingKey {
        case x, y, width, height, shape, label
    }

    /// Hand-written because `SessionLog.load` decodes behind `try?` and a
    /// guard: a field that fails to decode does not throw where anyone can
    /// see it, it silently empties the whole transcript. `encode` stays
    /// synthesised.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        x = try container.decode(Double.self, forKey: .x)
        y = try container.decode(Double.self, forKey: .y)
        width = try container.decodeIfPresent(Double.self, forKey: .width)
        height = try container.decodeIfPresent(Double.self, forKey: .height)
        shape = try container.decodeIfPresent(Shape.self, forKey: .shape) ?? .box
        label = try container.decode(String.self, forKey: .label)
    }
}

/// One piece of the model's answer, in the order it was written.
///
/// Order is the whole point: a marker belongs to the sentence in front of it,
/// and that pairing is what turns a wall of instructions into steps that can be
/// walked one at a time.
public enum Segment: Equatable {
    case text(String)
    case point(Mark)
    /// The model saying it has handed the user something to do and expects to
    /// be shown the result. Whether Goo keeps following is the model's call,
    /// not something to be guessed from how the question was phrased.
    case awaitUser
}

/// Splits the model's streamed answer into speech and screen markers.
///
/// The model marks screen targets with `<point x="12" y="34" label="Save">`.
/// Those markers must never reach the synthesizer, and they routinely arrive
/// split across two deltas, so text that could still turn into a tag is held
/// back until the next chunk settles it.
public struct ResponseStreamFilter {
    private var pending = ""

    public init() {}

    /// Feeds one streamed chunk through the filter, returning what it resolved.
    @discardableResult
    public mutating func append(_ chunk: String) -> [Segment] {
        pending += chunk
        var segments: [Segment] = []

        while true {
            guard let open = Self.nextTagStart(in: pending) else {
                // Only a trailing "<" and what follows it could still become a tag.
                if let lt = pending.range(of: "<", options: .backwards),
                   Self.couldStartTag(pending[lt.lowerBound...]) {
                    Self.appendText(String(pending[..<lt.lowerBound]), to: &segments)
                    pending = String(pending[lt.lowerBound...])
                } else {
                    Self.appendText(pending, to: &segments)
                    pending = ""
                }
                break
            }
            guard let close = pending.range(of: ">", range: open.upperBound..<pending.endIndex) else {
                // Tag has started but not finished; wait for the rest.
                Self.appendText(String(pending[..<open.lowerBound]), to: &segments)
                pending = String(pending[open.lowerBound...])
                break
            }
            Self.appendText(String(pending[..<open.lowerBound]), to: &segments)
            let raw = String(pending[open.lowerBound..<close.upperBound])
            let body = String(pending[open.upperBound..<close.lowerBound])
            if raw.hasPrefix("<next") {
                segments.append(.awaitUser)
            } else if let tag = Self.parseAttributes(body) {
                segments.append(.point(tag))
            }
            pending = String(pending[close.upperBound...])
        }

        return segments
    }

    /// Releases any held-back text once the response is over.
    public mutating func flush() -> String {
        let rest = pending
        pending = ""
        // An unterminated tag is dropped rather than spoken as markup.
        return Self.tagNames.contains(where: { rest.hasPrefix("<\($0)") }) ? "" : rest
    }

    /// The markers the model may use. Everything else stays as spoken text, so
    /// an ordinary angle bracket is never eaten.
    static let tagNames = ["mark", "point", "next"]

    private static func nextTagStart(in text: String) -> Range<String.Index>? {
        tagNames
            .compactMap { text.range(of: "<\($0)") }
            .min { $0.lowerBound < $1.lowerBound }
    }

    /// Merges consecutive text so callers see one run, not a chunk per delta.
    private static func appendText(_ text: String, to segments: inout [Segment]) {
        guard !text.isEmpty else { return }
        if case .text(let existing)? = segments.last {
            segments[segments.count - 1] = .text(existing + text)
        } else {
            segments.append(.text(text))
        }
    }

    /// True while a trailing fragment is still a viable prefix of a known tag.
    private static func couldStartTag<S: StringProtocol>(_ fragment: S) -> Bool {
        tagNames.contains { name in
            let target = "<\(name)"
            return target.hasPrefix(String(fragment.prefix(target.count)))
        }
    }

    /// Reads the attributes out of a tag body, tolerating any order.
    static func parseAttributes(_ body: String) -> Mark? {
        var attrs: [String: String] = [:]
        var scanner = body[...]
        while let eq = scanner.firstIndex(of: "=") {
            let name = scanner[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            var rest = scanner[scanner.index(after: eq)...]
            rest = rest.drop { $0.isWhitespace }
            guard let quote = rest.first, quote == "\"" || quote == "'" else { return nil }
            rest = rest.dropFirst()
            guard let end = rest.firstIndex(of: quote) else { return nil }
            attrs[name.lowercased()] = String(rest[..<end])
            scanner = rest[rest.index(after: end)...]
        }
        guard let x = attrs["x"].flatMap(Double.init),
              let y = attrs["y"].flatMap(Double.init) else { return nil }
        return Mark(
            x: x, y: y,
            width: attrs["w"].flatMap(Double.init),
            height: attrs["h"].flatMap(Double.init),
            // An unknown shape becomes a box. A mark that cannot be drawn the
            // way it asked for is still a mark; dropping it would lose the
            // one thing the model was sure about. Lowercased first: the
            // attribute name already goes through the same fold, and a model
            // that capitalises "Highlight" means the same shape as one that
            // writes it in lowercase.
            shape: attrs["shape"].flatMap { Mark.Shape(rawValue: $0.lowercased()) } ?? .box,
            label: attrs["label"] ?? "")
    }
}

/// A rectangle in screen space, measured down from the top left of the
/// primary display — the same coordinates the accessibility API reports.
public struct MarkRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// A mark with wherever it turned out to be. `rect` is nil when there was
/// neither a control to snap to nor an area given, which degrades to the
/// old behaviour: the orb flies, the pill names it, nothing is outlined.
public struct ResolvedMark: Equatable, Sendable {
    /// Where the rectangle came from, said by the code that decided it.
    ///
    /// `--marktest` used to work this out afterwards, by matching the
    /// resolved rectangle against the elements Goo had offered. That is an
    /// inference about a decision, kept somewhere other than the decision —
    /// the arrangement that made `agentTriggers` decorative for a month — and
    /// the app needs the same answer in its log, which would have been a
    /// second copy of it.
    ///
    /// It is the first thing worth knowing when a mark lands in the wrong
    /// place: a rectangle from accessibility is where the control actually
    /// is, and one from extents is where the model thought it was.
    public enum Source: String, Equatable, Sendable {
        /// Snapped to a control Goo can see. The position is the platform's.
        case accessibility
        /// The model's own measurement, off the picture it was shown.
        case extents
        /// Neither: a point that knows where it is and not how big.
        case none
    }

    public let mark: Mark
    public let rect: MarkRect?
    public let source: Source

    public init(mark: Mark, rect: MarkRect?, source: Source? = nil) {
        self.mark = mark
        self.rect = rect
        // Inferred only when a caller did not say — every caller inside Goo
        // says. A rectangle of unstated provenance is at least not claimed to
        // be a snap.
        self.source = source ?? (rect == nil ? .none : .extents)
    }
}

/// How long a set of marks stays up before it fades, which is the whole of
/// what this decides: `MarkOverlay.show` schedules its own `hide()` this many
/// seconds out, and a 200ms fade follows.
///
/// A flat four seconds was right for one two-word label and wrong for six
/// captions, so the time is bought by how much there is to read. The
/// constants are a starting guess to argue with using `--markshot`, not a
/// measurement.
///
/// What the guess has actually done, counted over the 200-turn transcript on
/// 2026-09-18: 55 turns carried marks, and 53 of them were given exactly 4.0
/// seconds — the floor. One got 4.24 and one got 4.58. The ceiling has never
/// been reached, the largest set was three marks, and the longest caption was
/// five words. The unified log agrees to the millisecond: `hold=4000ms` three
/// times, `hold=4240ms`, `hold=4580ms`. So in use this function is the
/// constant 4.0 with 580ms of lifetime variation, and the part of it anybody
/// would argue about — the slope, the ceiling, whether long captions should
/// buy time at all — has never been exercised by a real screen.
///
/// Which is why nothing here has changed. The numbers are still a guess, and
/// replacing one guess with another that fits the same 55 turns would only
/// move the guess somewhere harder to see. `MarkDwell` below is the part that
/// was missing: what a showing is allowed to say about how long the marks were
/// wanted for.
public enum MarkHold {
    public static func seconds(for marks: [ResolvedMark]) -> TimeInterval {
        let words = marks.reduce(0) {
            $0 + $1.mark.label.split(separator: " ").count
        }
        return min(12.0, max(4.0, 2.2 + 0.34 * Double(words)))
    }
}

/// What one showing of a set of marks measured, if it measured anything.
///
/// The gap `MarkHold` sits in is not that the formula is unprincipled — it is
/// that nothing records whether a mark was still on screen when the user did
/// something. Without that, the only number available is how long marks stayed
/// up, and that number is mostly the hold restating itself: a showing that
/// faded lasted exactly as long as it was told to. Average it and the answer
/// comes back 4.0 seconds, which is not a finding, it is the constant. The
/// same shape as `guidance.isFollowing` being true inside `A || B || C || D`,
/// and it cost two hundred turns last time.
///
/// So the two kinds of ending are kept apart. A showing taken away while it
/// was still up is an observation with a number in it: that is how long the
/// marks were wanted, and no longer. A showing that faded is a lower bound
/// and nothing else — the user may have been finished at one second or may
/// have gone on needing it for thirty, and the log cannot tell.
///
/// Only the first kind is evidence. Counting how many of each there are is
/// the reason to instrument this at all: mostly-faded says the hold is longer
/// than anybody needs or that nobody is acting on marks, and mostly-replaced
/// hands over a real distribution of demand to set the number from.
public enum MarkDwell {
    /// What took the marks off the screen.
    public enum Ending: String, Sendable {
        /// The hold ran out and they faded on their own.
        case faded
        /// Something else took them first: the chord, an escape, a barge-in,
        /// the next turn, or the walkthrough noticing the screen moved on.
        case replaced
    }

    /// What this showing says about how long marks are wanted for.
    public enum Reading: Equatable, Sendable {
        /// Measured. They were still there when something happened, and this
        /// is how long that took.
        case wantedFor(TimeInterval)
        /// Not measured. They went first, so the demand is at least this and
        /// there is no upper bound — and the number is the hold that was
        /// granted, because that is the only thing such a showing knows.
        case atLeast(TimeInterval)
    }

    /// - Parameters:
    ///   - shownFor: seconds from the marks going up to them coming down.
    ///   - hold: what `MarkHold.seconds` granted this showing.
    ///   - ending: which of the two ways it came down.
    public static func reading(
        shownFor: TimeInterval, hold: TimeInterval, ending: Ending
    ) -> Reading {
        // Past the hold is past the hold, whoever called. `hide()` fades for
        // 200ms with the window still visible, so a chord grabbed part way
        // through arrives here as `replaced` on marks that were already on
        // their way out; counting that as demand would fill the measured
        // column with the hold under another name.
        guard ending == .replaced, shownFor < hold else { return .atLeast(hold) }
        return .wantedFor(shownFor)
    }
}
