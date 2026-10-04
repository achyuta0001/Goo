import XCTest
@testable import GooCore

/// A run that was stopped at the door reported itself as finished.
///
/// Measured 2026-09-16 with the agent runner's own flags, asking for a Bash
/// command `--permission-mode acceptEdits` does not cover. The CLI exited 0 in
/// 2.7s with `is_error: false` and `subtype: "success"`, the command never ran,
/// and the only record of the refusal was `permission_denials` — a field
/// `ClaudeEvent.decode` did not read. So Goo announced refused work as done.
///
/// The frame below is that run's actual result line, trimmed of usage.
final class PermissionDenialTests: XCTestCase {
    private let blockedFrame = """
    {"type":"result","subtype":"success","is_error":false,"num_turns":2,\
    "result":"Command blocked — permission denied by harness. Need approval.",\
    "permission_denials":[{"tool_name":"Bash","tool_use_id":"toolu_019rg",\
    "tool_input":{"command":"curl -s https://example.com -o out.html",\
    "description":"Fetch example.com to file"}}]}
    """

    func testARefusedToolIsReadOutOfTheResultFrame() {
        guard case .result(_, _, _, let denials) = ClaudeEvent.decode(line: blockedFrame) else {
            return XCTFail("the result frame did not decode as a result")
        }
        XCTAssertEqual(denials.count, 1)
        XCTAssertEqual(denials.first?.toolName, "Bash")
    }

    /// What was refused has to be legible, because it is what the user is being
    /// asked to allow. A tool name alone does not say what it wanted to do.
    func testTheDenialSaysWhatItWantedToDo() {
        guard case .result(_, _, _, let denials) = ClaudeEvent.decode(line: blockedFrame) else {
            return XCTFail("the result frame did not decode as a result")
        }
        XCTAssertEqual(denials.first?.detail, "curl -s https://example.com -o out.html")
        XCTAssertEqual(denials.first?.written, "Bash: curl -s https://example.com -o out.html")
        XCTAssertTrue(denials.first!.spoken.contains("Bash"))
    }

    // MARK: - What it sounds like
    //
    // This phrase is read aloud by a synthesizer. `Prompt.base` forbids the
    // model from reading URLs and shell text out, and assembling the same thing
    // from a field rather than from the model let it in by the back door.

    func testACommandIsSpokenAsTheProgramItWouldHaveRun() {
        let denial = ToolDenial(
            toolName: "Bash", detail: "curl -s https://example.com -o out.html")
        XCTAssertEqual(denial.spoken, "Bash: curl")
    }

    func testAURLIsSpokenAsItsHost() {
        let denial = ToolDenial(toolName: "WebFetch", detail: "https://example.com/deep/page.html")
        XCTAssertEqual(denial.spoken, "WebFetch: example.com")
    }

    func testAPathIsSpokenAsTheFileAtTheEndOfIt() {
        let denial = ToolDenial(toolName: "Read", detail: "/Users/someone/Secrets.swift")
        XCTAssertEqual(denial.spoken, "Read: Secrets.swift")
    }

    func testAToolWithNothingWorthRepeatingIsJustItsName() {
        XCTAssertEqual(ToolDenial(toolName: "WebSearch", detail: "").spoken, "WebSearch")
    }

    /// Three refusals of one command are one thing the user has to allow, and
    /// reading the list straight out gave "Bash: curl, Bash: curl, Bash: curl".
    func testTheSameRefusalIsNotSaidThreeTimes() {
        let denials = (1...3).map {
            ToolDenial(toolName: "Bash", detail: "curl https://example.com",
                       toolUseID: "toolu_\($0)")
        }
        XCTAssertEqual(ToolDenial.spokenList(denials), "Bash: curl")
    }


    func testNothingRefusedIsNothingSaid() {
        XCTAssertEqual(ToolDenial.spokenList([]), "")
    }

    /// The ordinary case must stay ordinary: no denials, nothing to report.
    func testARunThatWasNotBlockedHasNoDenials() {
        let clean = #"{"type":"result","subtype":"success","is_error":false,"result":"done"}"#
        guard case .result(let text, let isError, _, let denials) = ClaudeEvent.decode(line: clean) else {
            return XCTFail("did not decode")
        }
        XCTAssertEqual(text, "done")
        XCTAssertFalse(isError)
        XCTAssertTrue(denials.isEmpty)
    }

    // MARK: - Refused and stopped, against refused and recovered
    //
    // The mirror of the bug above. Reading `permission_denials` fixed refused
    // work being announced as done, and then announced finished work as
    // refused: any denial at all made the run `.blocked`, `.blocked` was a
    // failure, and the answer was read out under "That agent run failed".
    //
    // `--permission-mode acceptEdits` covers edits and not arbitrary Bash or
    // WebFetch, so an agent refused one tool and completing the task another
    // way is the common case, not the exotic one. Nothing on the result frame
    // separates the two — both come back `is_error` false, `subtype`
    // "success", exit 0. Order does: a run that gave up has the refused
    // attempt as the last thing it ever tried.

    private func denial(_ id: String?) -> ToolDenial {
        ToolDenial(toolName: "Bash", detail: "curl -s https://example.com", toolUseID: id)
    }

    /// The id has to survive decoding, or there is nothing to line up against.
    func testAToolUseCarriesTheIdARefusalWillName() {
        let frame = """
        {"type":"stream_event","event":{"type":"content_block_start",\
        "content_block":{"type":"tool_use","id":"toolu_019rg","name":"Bash","input":{}}}}
        """
        XCTAssertEqual(ClaudeEvent.decode(line: frame), .toolUse(name: "Bash", id: "toolu_019rg"))
    }

}
