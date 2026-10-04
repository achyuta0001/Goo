import Foundation

/// One line of `--output-format stream-json` from the Claude Code CLI.
///
/// The frames are decoded leniently: the CLI adds fields between releases, and
/// an unfamiliar frame should be ignored rather than kill the conversation.
/// What one turn cost, as the CLI reports it on the result frame.
///
/// Goo runs on a subscription, so tokens are not billed but are spent out of
/// the same allowance the user works in — and until this was read, nothing
/// anywhere knew what a turn cost. The cache fields are the interesting half:
/// a persistent session re-reads the whole conversation every turn, so the
/// split between `cacheRead` and `input` says whether that history is being
/// re-read cheaply or paid for again.
///
/// The money and the timings are here rather than in a second type because
/// they arrive on the same frame and describe the same turn.
///
/// Two of them are named `session` because that is what they are, which the
/// first six recorded turns settled: `total_cost_usd` and `duration_api_ms`
/// come back as running totals for the conversation, not figures for the
/// turn — 0.0169, 0.0305, 0.0445, 0.0600 across four turns, dropping back
/// only where the session was replaced. A turn's own cost is the difference
/// from the turn before it in the same session. Read either as a per-turn
/// number and every conclusion drawn from it is wrong by the length of the
/// conversation, so they are not called `cost` and `duration`.
///
/// The token counts are per turn, and `ttftMilliseconds` is too: cache
/// creation holds steady near 2,500 a turn while cache reads climb, which is
/// the conversation being re-read rather than a counter accumulating.
///
/// `ttftMilliseconds` is the CLI's own measurement of the model call. It was
/// recorded here on the theory that subtracting it from Goo's
/// `firstTokenSeconds` would leave everything Goo adds locally — the one part
/// of a turn nothing else measures. That theory is wrong: the difference
/// comes out **negative**, a median of −778ms before the context switches and
/// −607ms after, so Goo sees its first delta before the CLI reports its time
/// to first token and the two clocks plainly do not share an origin. Useful
/// for comparing turns against each other; not a figure to subtract from
/// anything. What Goo adds locally is still unmeasured.
public struct TurnCost: Equatable, Sendable, Codable {
    public let input: Int
    public let output: Int
    public let cacheCreation: Int
    public let cacheRead: Int
    public let sessionCostUSD: Double?
    public let sessionAPIMilliseconds: Int?
    public let ttftMilliseconds: Int?

    public init(
        input: Int, output: Int, cacheCreation: Int, cacheRead: Int,
        sessionCostUSD: Double? = nil, sessionAPIMilliseconds: Int? = nil,
        ttftMilliseconds: Int? = nil
    ) {
        self.input = input
        self.output = output
        self.cacheCreation = cacheCreation
        self.cacheRead = cacheRead
        self.sessionCostUSD = sessionCostUSD
        self.sessionAPIMilliseconds = sessionAPIMilliseconds
        self.ttftMilliseconds = ttftMilliseconds
    }

    /// Everything that had to be read to answer, however it was counted.
    public var totalInput: Int { input + cacheCreation + cacheRead }

    /// Reads the `usage` object off a decoded result frame.
    ///
    /// Absent rather than zero when the frame carries no usage at all: a turn
    /// that reported nothing and a turn that genuinely cost nothing are not
    /// the same fact, and averaging the second into a profile would quietly
    /// understate every number in it.
    /// - Parameter frame: the whole decoded result object, not just its
    ///   `usage` — the money and the timings sit beside it, not inside it.
    static func from(frame: [String: Any]) -> TurnCost? {
        guard let usage = frame["usage"] as? [String: Any] else { return nil }
        let input = usage["input_tokens"] as? Int
        let output = usage["output_tokens"] as? Int
        let creation = usage["cache_creation_input_tokens"] as? Int
        let read = usage["cache_read_input_tokens"] as? Int
        guard input != nil || output != nil || creation != nil || read != nil else { return nil }
        return TurnCost(
            input: input ?? 0, output: output ?? 0,
            cacheCreation: creation ?? 0, cacheRead: read ?? 0,
            sessionCostUSD: frame["total_cost_usd"] as? Double,
            sessionAPIMilliseconds: frame["duration_api_ms"] as? Int,
            ttftMilliseconds: frame["ttft_ms"] as? Int)
    }
}

/// A tool the harness refused to let the agent use.
///
/// Read from the result frame's `permission_denials`, which was measured
/// carrying the whole story of a run that reported success and did nothing:
/// `is_error` false, `subtype` "success", and the command never executed. A
/// refusal is not an error as far as the CLI is concerned — it is a thing that
/// did not happen, and only this field says so.
public struct ToolDenial: Equatable, Sendable {
    /// The tool that was refused: `Bash`, `WebFetch`, and so on.
    public let toolName: String
    /// What it wanted to do, in its own words — the command, the path, the URL.
    /// Empty when the input carried nothing worth repeating.
    public let detail: String
    /// Which attempt this refers to, matching the `id` on the `tool_use` block
    /// the agent emitted for it.
    ///
    /// Read because it is the only thing that puts a refusal in sequence with
    /// the rest of the run. The result frame says *that* a tool was refused and
    /// never says *when*; lining this up against the ids the stream carried
    /// says whether the agent reached for anything afterwards, which is the
    /// difference between a run that stopped at the refusal and one that found
    /// another way. Optional because an older CLI may not carry it.
    public let toolUseID: String?

    public init(toolName: String, detail: String, toolUseID: String? = nil) {
        self.toolName = toolName
        self.detail = detail
        self.toolUseID = toolUseID
    }

    /// One phrase, for saying out loud or captioning an orb.
    ///
    /// Built from `speakableDetail`, not from `detail`. The raw field is a
    /// curl line with its flags or a whole absolute path, and a synthesizer
    /// given one reads the punctuation — the exact thing `Prompt.base` forbids
    /// the model from doing, arriving by the back door because this string was
    /// assembled rather than written.
    public var spoken: String {
        let short = speakableDetail
        return short.isEmpty ? toolName : "\(toolName): \(short)"
    }

    /// The same phrase with the detail intact, for anywhere it is read rather
    /// than heard.
    public var written: String {
        detail.isEmpty ? toolName : "\(toolName): \(detail)"
    }

    /// The least of the detail that still says what the tool wanted.
    ///
    /// A URL becomes its host, a path becomes its last component, and a command
    /// becomes the program it would have run. Enough to decide whether to allow
    /// it, and short enough that hearing it is not a punishment.
    var speakableDetail: String {
        guard let first = detail.split(separator: " ").first.map(String.init) else { return "" }
        if let host = URL(string: first)?.host, first.contains("://") { return host }
        guard let tail = first.split(separator: "/").last.map(String.init), !tail.isEmpty else {
            return first
        }
        return tail
    }

    /// Every distinct refusal in a run, as one phrase to say out loud.
    ///
    /// Deduplicated, because an agent refused the same command three times has
    /// been refused one thing: the list is one entry per attempt, and reading
    /// it straight out gave "Bash: curl, Bash: curl, Bash: curl". The
    /// duplicates are kept in the list itself, where the ids they carry are
    /// what put the refusals in order — this is a sentence, not the record.
    public static func spokenList(_ denials: [ToolDenial]) -> String {
        list(denials, by: \.spoken)
    }

    /// The same list with every detail intact, for the log and the dashboard.
    ///
    /// Deduplicated on the whole phrase rather than on the spoken one, which is
    /// the difference the record exists for: `git push` and `git clean -fd` are
    /// one entry to the ear — "Bash: git" — and two separate things to allow.
    /// Collapsing them in the record left the user granting permission for
    /// something the app had stopped naming.
    public static func writtenList(_ denials: [ToolDenial]) -> String {
        list(denials, by: \.written)
    }

    private static func list(_ denials: [ToolDenial], by phrase: (ToolDenial) -> String) -> String {
        var seen: Set<String> = []
        return denials.map(phrase).filter { seen.insert($0).inserted }
            .joined(separator: ", ")
    }

    /// The most useful thing in a tool's input, whatever shape it has.
    /// Ordered by how much it tells somebody deciding whether to allow it.
    static func detail(from input: [String: Any]) -> String {
        for key in ["command", "file_path", "path", "url", "pattern", "description"] {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        return ""
    }

    static func list(from frame: [String: Any]) -> [ToolDenial] {
        guard let raw = frame["permission_denials"] as? [[String: Any]] else { return [] }
        return raw.compactMap { entry in
            guard let name = entry["tool_name"] as? String else { return nil }
            let input = entry["tool_input"] as? [String: Any] ?? [:]
            return ToolDenial(
                toolName: name, detail: detail(from: input),
                toolUseID: entry["tool_use_id"] as? String)
        }
    }
}

public enum ClaudeEvent: Equatable, Sendable {
    case sessionStarted(id: String)
    case textDelta(String)
    /// The agent reached for a tool. The id is the one `permission_denials`
    /// names when the harness refuses that attempt, so carrying it is what
    /// lets a refusal be placed in the order the run happened.
    case toolUse(name: String, id: String?)
    /// The same attempt once the CLI has finished streaming it, carrying the
    /// arguments `toolUse` cannot.
    ///
    /// `content_block_start` arrives with `input` always `{}`, and the
    /// arguments follow as `input_json_delta` fragments that carry `index`
    /// and no id at all — so nothing keyed by id can accumulate them, and
    /// `decode` is static and stateless besides. The complete `assistant`
    /// frame the CLI emits when the block closes carries the whole
    /// `tool_use`: its own id, and the input entire. Captured 2026-09-18,
    /// from the first recorded stream-json this project has.
    ///
    /// The id ties it back to the `toolUse` already reported, and is the same
    /// id `permission_denials` names. So this is **a detail arriving late for
    /// an attempt already counted, not another step**: anything counting what
    /// an agent has done counts `toolUse` and must not count this as well.
    ///
    /// One frame can carry several `tool_use` blocks, and only the first is
    /// reported — a line decodes to one event. That costs the caption of a
    /// parallel second call and nothing else, because the step count comes
    /// from `toolUse`, which arrives once per block either way.
    case toolCall(name: String, id: String?, detail: String)
    case result(text: String, isError: Bool, usage: TurnCost?, denials: [ToolDenial])
    case unknown

    public static func decode(line: String) -> ClaudeEvent {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = obj["type"] as? String
        else { return .unknown }

        switch type {
        case "system":
            // Every system frame carries the session id; only the init frame
            // means the session actually just opened.
            guard obj["subtype"] as? String == "init",
                  let id = obj["session_id"] as? String else { return .unknown }
            return .sessionStarted(id: id)

        case "stream_event":
            guard let event = obj["event"] as? [String: Any] else { return .unknown }
            if event["type"] as? String == "content_block_delta",
               let delta = event["delta"] as? [String: Any],
               delta["type"] as? String == "text_delta",
               let text = delta["text"] as? String {
                return .textDelta(text)
            }
            if event["type"] as? String == "content_block_start",
               let block = event["content_block"] as? [String: Any],
               block["type"] as? String == "tool_use",
               let name = block["name"] as? String {
                return .toolUse(name: name, id: block["id"] as? String)
            }
            return .unknown

        case "assistant":
            // Read for its tool calls alone. Every turn's prose arrives on
            // this frame too, as text blocks, and a frame carrying none of
            // either stays ignored rather than fatal — which
            // `testUnrecognisedFramesAreIgnoredNotFatal` has asserted since
            // before there was a case here to match.
            guard let message = obj["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]]
            else { return .unknown }
            for block in content where block["type"] as? String == "tool_use" {
                guard let name = block["name"] as? String else { continue }
                let input = block["input"] as? [String: Any] ?? [:]
                return .toolCall(
                    name: name, id: block["id"] as? String,
                    detail: ToolDenial.detail(from: input))
            }
            return .unknown

        case "result":
            let text = obj["result"] as? String ?? ""
            let isError = obj["is_error"] as? Bool ?? false
            return .result(
                text: text, isError: isError, usage: TurnCost.from(frame: obj),
                denials: ToolDenial.list(from: obj))

        default:
            return .unknown
        }
    }
}

/// Builds the `--input-format stream-json` line for one user turn.
public enum UserTurn {
    /// - Parameters:
    ///   - text: what the user said, plus any context the app is attaching.
    ///   - imageData: an optional screenshot, sent inline so the model can answer
    ///     in a single turn instead of reaching for the `Read` tool.
    public static func encode(text: String, imageData: Data? = nil) -> String? {
        var content: [[String: Any]] = []
        if let imageData {
            content.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/jpeg",
                    "data": imageData.base64EncodedString(),
                ],
            ])
        }
        content.append(["type": "text", "text": text])

        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": content],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
