import XCTest
@testable import GooCore

/// Reading a finished tool call off the frame that carries its arguments.
///
/// The frame below is real, captured 2026-09-18 from a `--agentwiring` run,
/// and it is the first recorded stream-json this project has. Every frame
/// asserted in this suite before it was written by hand, which is how an
/// unchecked wire format came to be asserted twice: an earlier design read the
/// arguments out of `input_json_delta` fragments keyed by block id, and the
/// capture shows those fragments carry `index` and no id at all.
final class ToolCallTests: XCTestCase {
    /// Exactly as captured, with the whitespace closed up.
    private let captured = """
    {"type":"assistant","message":{"content":[{"type":"tool_use",\
    "id":"toolu_013ipnCPDAHJwLpfrBKqy5tk","name":"Bash",\
    "input":{"command":"echo hello-trace","description":"Echo test string"}}]}}
    """

    func testACompletedCallCarriesItsNameIdAndDetail() throws {
        guard case .toolCall(let name, let id, let detail) =
                ClaudeEvent.decode(line: captured)
        else { return XCTFail("the captured assistant frame did not decode as a tool call") }

        XCTAssertEqual(name, "Bash")
        // The same id `content_block_start` gave for this attempt, and the
        // same one `permission_denials` would name if the harness refused it.
        // It is what makes this a detail arriving late rather than a new
        // event to count.
        XCTAssertEqual(id, "toolu_013ipnCPDAHJwLpfrBKqy5tk")
        // `command` before `description`, which is `ToolDenial.detail(from:)`'s
        // order — so a refusal and a call name the same thing the same way.
        XCTAssertEqual(detail, "echo hello-trace")
    }

    /// Prose arrives on this frame on every single turn, and always has.
    func testAnAssistantFrameOfTextIsStillIgnored() {
        let text = """
        {"type":"assistant","message":{"content":[\
        {"type":"text","text":"I will run that now."}]}}
        """
        XCTAssertEqual(ClaudeEvent.decode(line: text), .unknown)
    }

    func testAToolUseBlockAfterATextBlockIsStillFound() {
        // The real shape of an answer that says what it is about to do: the
        // sentence and the call arrive in one frame, in that order.
        let mixed = """
        {"type":"assistant","message":{"content":[\
        {"type":"text","text":"Reading the file."},\
        {"type":"tool_use","id":"toolu_2","name":"Read",\
        "input":{"file_path":"/tmp/notes.md"}}]}}
        """
        XCTAssertEqual(
            ClaudeEvent.decode(line: mixed),
            .toolCall(name: "Read", id: "toolu_2", detail: "/tmp/notes.md"))
    }

    func testAnInputWithNothingWorthRepeatingDecodesWithAnEmptyDetail() {
        // `TodoWrite` and friends carry inputs Goo knows no key of. The call
        // still happened, and the orb should still say so.
        let bare = """
        {"type":"assistant","message":{"content":[\
        {"type":"tool_use","id":"toolu_3","name":"TodoWrite","input":{}}]}}
        """
        XCTAssertEqual(
            ClaudeEvent.decode(line: bare),
            .toolCall(name: "TodoWrite", id: "toolu_3", detail: ""))
    }

    func testAnOlderFrameWithoutAnIdStillDecodes() {
        // The id is optional on `toolUse` for the same reason: it correlates
        // a refusal, and a run whose frames carry none is a run that cannot
        // be correlated, not a run to drop events from.
        let noID = """
        {"type":"assistant","message":{"content":[\
        {"type":"tool_use","name":"Glob","input":{"pattern":"**/*.swift"}}]}}
        """
        XCTAssertEqual(
            ClaudeEvent.decode(line: noID),
            .toolCall(name: "Glob", id: nil, detail: "**/*.swift"))
    }

    func testABlockWithNoToolNameIsNotAToolCall() {
        let nameless = """
        {"type":"assistant","message":{"content":[\
        {"type":"tool_use","id":"toolu_4","input":{"command":"ls"}}]}}
        """
        XCTAssertEqual(ClaudeEvent.decode(line: nameless), .unknown)
    }

    /// The documented limit, pinned so it cannot change unnoticed.
    ///
    /// A line decodes to one event, so a frame carrying two parallel calls
    /// reports the first. What that costs is the caption of the second, and
    /// not the step count: `toolUse` arrives once per block from
    /// `content_block_start` either way.
    func testAFrameOfTwoCallsReportsTheFirst() {
        let two = """
        {"type":"assistant","message":{"content":[\
        {"type":"tool_use","id":"toolu_5","name":"Read","input":{"file_path":"a.swift"}},\
        {"type":"tool_use","id":"toolu_6","name":"Read","input":{"file_path":"b.swift"}}]}}
        """
        XCTAssertEqual(
            ClaudeEvent.decode(line: two),
            .toolCall(name: "Read", id: "toolu_5", detail: "a.swift"))
    }

    /// The frame that opens the block still arrives, and still says only the
    /// verb. Both events describe one attempt, and this is the pair that has
    /// to keep working: the orb captions `Bash`, then `Bash · echo hello`.
    func testTheOpeningFrameIsUnchanged() {
        let start = """
        {"type":"stream_event","event":{"type":"content_block_start",\
        "index":0,"content_block":{"type":"tool_use",\
        "id":"toolu_013ipnCPDAHJwLpfrBKqy5tk","name":"Bash","input":{}}}}
        """
        XCTAssertEqual(
            ClaudeEvent.decode(line: start),
            .toolUse(name: "Bash", id: "toolu_013ipnCPDAHJwLpfrBKqy5tk"))
    }
}
