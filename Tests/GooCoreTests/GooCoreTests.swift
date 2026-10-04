import XCTest
@testable import GooCore

final class SentenceBufferTests: XCTestCase {
    func testReleasesEachCompletedSentence() {
        var buffer = SentenceBuffer()
        XCTAssertEqual(buffer.append("Hello there. "), ["Hello there."])
        XCTAssertEqual(buffer.append("How are you? Fine"), ["How are you?"])
        XCTAssertEqual(buffer.flush(), "Fine")
    }

    func testHoldsBackASentenceUntilItIsProvablyOver() {
        var buffer = SentenceBuffer()
        // No trailing whitespace yet, so the period could still be mid-token.
        XCTAssertEqual(buffer.append("Save the file."), [])
        XCTAssertEqual(buffer.append(" Then quit."), ["Save the file."])
    }

    func testDoesNotSplitOnAbbreviationsOrInitials() {
        var buffer = SentenceBuffer()
        XCTAssertEqual(buffer.append("Ask Dr. Smith about it. "), ["Ask Dr. Smith about it."])
        var other = SentenceBuffer()
        XCTAssertEqual(other.append("Use a wrench, e.g. a spanner. "), ["Use a wrench, e.g. a spanner."])
    }

    func testSplitsOnNewline() {
        var buffer = SentenceBuffer()
        XCTAssertEqual(buffer.append("First line\nsecond"), ["First line"])
    }

    func testFlushesLongRunOnWhichNoBoundaryArrives() {
        var buffer = SentenceBuffer(softLimit: 20)
        let released = buffer.append("one two three four five six seven eight")
        XCTAssertFalse(released.isEmpty)
        XCTAssertTrue(released[0].hasPrefix("one two"))
    }

    func testFlushReturnsNilWhenEmpty() {
        var buffer = SentenceBuffer()
        XCTAssertNil(buffer.flush())
    }
}

final class ResponseStreamFilterTests: XCTestCase {
    private func drain(_ chunks: [String]) -> [Segment] {
        var filter = ResponseStreamFilter()
        var segments: [Segment] = []
        for chunk in chunks { segments += filter.append(chunk) }
        let tail = filter.flush()
        if !tail.isEmpty { segments.append(.text(tail)) }
        return segments
    }

    func testKeepsMarkersOutOfSpeechAndInOrder() {
        let segments = drain(["It is here. <point x=\"12\" y=\"34\" label=\"Save\"> Click it."])
        XCTAssertEqual(segments, [
            .text("It is here. "),
            .point(Mark(x: 12, y: 34, label: "Save")),
            .text(" Click it."),
        ])
    }

    func testHandlesATagSplitAcrossChunks() {
        let segments = drain(["Look ", "<poi", "nt x=\"5\" ", "y=\"6\" label=\"OK\">", " there."])
        XCTAssertEqual(segments, [
            .text("Look "),
            .point(Mark(x: 5, y: 6, label: "OK")),
            .text(" there."),
        ])
    }

    func testPassesThroughAngleBracketsThatAreNotTags() {
        XCTAssertEqual(drain(["Use a < b for that. "]), [.text("Use a < b for that. ")])
    }

    func testDropsAnUnterminatedTagInsteadOfSpeakingMarkup() {
        var filter = ResponseStreamFilter()
        _ = filter.append("Here <point x=\"1\" y=\"2\"")
        XCTAssertEqual(filter.flush(), "")
    }

    func testTextSplitAcrossDeltasIsOneRunPerCallAndOneStepOverall() {
        // Each call returns what it resolved, so words split across deltas come
        // back as separate runs; joining them is the step builder's job.
        var filter = ResponseStreamFilter()
        XCTAssertEqual(filter.append("Hello there, "), [.text("Hello there, ")])
        XCTAssertEqual(filter.append("friend."), [.text("friend.")])

        let steps = Walkthrough.steps(from: drain(["Hello ", "there ", "friend"]))
        XCTAssertEqual(steps.map(\.spoken), ["Hello there friend"])
    }

    func testAttributesMayArriveInAnyOrder() {
        let tag = ResponseStreamFilter.parseAttributes(" label=\"Go\" y=\"9\" x=\"8\" ")
        XCTAssertEqual(tag, Mark(x: 8, y: 9, label: "Go"))
    }

    func testRejectsTagWithoutCoordinates() {
        XCTAssertNil(ResponseStreamFilter.parseAttributes(" label=\"Go\" "))
    }

    func testAMarkCarriesItsShapeAndExtents() {
        var filter = ResponseStreamFilter()
        let out = filter.append(
            "Here. <mark shape=\"highlight\" x=\"10\" y=\"20\" w=\"80\" h=\"14\" label=\"The setting\">")
        XCTAssertEqual(out, [
            .text("Here. "),
            .point(Mark(x: 10, y: 20, width: 80, height: 14, shape: .highlight, label: "The setting")),
        ])
    }

    func testAMarkWithoutExtentsIsJustAPoint() {
        var filter = ResponseStreamFilter()
        let out = filter.append("<mark x=\"4\" y=\"6\" label=\"Save\">")
        XCTAssertEqual(out, [.point(Mark(x: 4, y: 6, label: "Save"))])
    }

    func testAnUnknownShapeFallsBackToABoxRatherThanBeingDropped() {
        var filter = ResponseStreamFilter()
        let out = filter.append("<mark shape=\"hexagon\" x=\"4\" y=\"6\" label=\"Save\">")
        XCTAssertEqual(out, [.point(Mark(x: 4, y: 6, shape: .box, label: "Save"))])
    }

    func testACapitalisedShapeValueStillResolves() {
        var filter = ResponseStreamFilter()
        let out = filter.append("<mark shape=\"Highlight\" x=\"4\" y=\"6\" label=\"Save\">")
        XCTAssertEqual(out, [.point(Mark(x: 4, y: 6, shape: .highlight, label: "Save"))])
    }

    func testAMarkTagSplitAcrossChunksIsNeverSpokenAsMarkup() {
        var filter = ResponseStreamFilter()
        XCTAssertEqual(filter.append("Click it. <ma"), [.text("Click it. ")])
        XCTAssertEqual(filter.append("rk x=\"1\" y=\"2\" label=\"Go\">"),
                       [.point(Mark(x: 1, y: 2, label: "Go"))])
    }

    func testThePlainPointTagStillWorks() {
        var filter = ResponseStreamFilter()
        let out = filter.append("<point x=\"9\" y=\"9\" label=\"Old\">")
        XCTAssertEqual(out, [.point(Mark(x: 9, y: 9, label: "Old"))])
    }
}

final class ClaudeEventTests: XCTestCase {
    func testDecodesTextDelta() {
        let line = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"hi"}}}"#
        XCTAssertEqual(ClaudeEvent.decode(line: line), .textDelta("hi"))
    }

    func testDecodesResult() {
        let line = #"{"type":"result","subtype":"success","result":"done","is_error":false}"#
        XCTAssertEqual(
            ClaudeEvent.decode(line: line),
            .result(text: "done", isError: false, usage: nil, denials: []))
    }

    func testReadsWhatTheTurnCost() {
        // The money and the timings sit beside `usage` on the frame, not
        // inside it — checked against a real result frame, not assumed.
        let line = #"{"type":"result","subtype":"success","result":"done","is_error":false,"total_cost_usd":0.0123,"duration_api_ms":1800,"ttft_ms":900,"usage":{"input_tokens":12,"output_tokens":34,"cache_creation_input_tokens":56,"cache_read_input_tokens":78}}"#
        guard case .result(_, _, let usage, _) = ClaudeEvent.decode(line: line) else {
            return XCTFail("not a result")
        }
        XCTAssertEqual(
            usage,
            TurnCost(input: 12, output: 34, cacheCreation: 56, cacheRead: 78,
                     sessionCostUSD: 0.0123, sessionAPIMilliseconds: 1800, ttftMilliseconds: 900))
        // The whole conversation is re-read every turn, so what was read
        // matters more than what was new, and one number hides the other.
        XCTAssertEqual(usage?.totalInput, 146)
    }

    func testAPartialUsageBlockIsStillWorthHaving() {
        // Not every result carries all four. Three zeroes and a real number
        // is a fact; discarding the frame for want of a field is not.
        let line = #"{"type":"result","result":"done","is_error":false,"usage":{"output_tokens":9}}"#
        guard case .result(_, _, let usage, _) = ClaudeEvent.decode(line: line) else {
            return XCTFail("not a result")
        }
        XCTAssertEqual(usage, TurnCost(input: 0, output: 9, cacheCreation: 0, cacheRead: 0))
    }

    func testAResultWithNoUsageRecordsNoneRatherThanZero() {
        // A turn that reported nothing and a turn that cost nothing are
        // different facts, and averaging the second into a profile would
        // understate every number in it.
        let line = #"{"type":"result","result":"done","is_error":false,"usage":{}}"#
        guard case .result(_, _, let usage, _) = ClaudeEvent.decode(line: line) else {
            return XCTFail("not a result")
        }
        XCTAssertNil(usage)
    }

    func testDecodesSessionStart() {
        let line = #"{"type":"system","subtype":"init","session_id":"abc"}"#
        XCTAssertEqual(ClaudeEvent.decode(line: line), .sessionStarted(id: "abc"))
    }

    func testLaterSystemFramesDoNotLookLikeANewSession() {
        let line = #"{"type":"system","subtype":"status","session_id":"abc"}"#
        XCTAssertEqual(ClaudeEvent.decode(line: line), .unknown)
    }

    func testUnrecognisedFramesAreIgnoredNotFatal() {
        XCTAssertEqual(ClaudeEvent.decode(line: "not json"), .unknown)
        XCTAssertEqual(ClaudeEvent.decode(line: ""), .unknown)
        XCTAssertEqual(ClaudeEvent.decode(line: #"{"type":"assistant"}"#), .unknown)
    }
}

final class UserTurnTests: XCTestCase {
    func testEncodesTextOnlyTurn() throws {
        let line = try XCTUnwrap(UserTurn.encode(text: "hello"))
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(obj["type"] as? String, "user")
        let message = try XCTUnwrap(obj["message"] as? [String: Any])
        let content = try XCTUnwrap(message["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 1)
        XCTAssertEqual(content[0]["text"] as? String, "hello")
    }

    func testPutsTheImageBeforeTheText() throws {
        let line = try XCTUnwrap(UserTurn.encode(text: "what is this", imageData: Data([1, 2, 3])))
        let obj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let message = try XCTUnwrap(obj["message"] as? [String: Any])
        let content = try XCTUnwrap(message["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[0]["type"] as? String, "image")
        let source = try XCTUnwrap(content[0]["source"] as? [String: Any])
        XCTAssertEqual(source["data"] as? String, Data([1, 2, 3]).base64EncodedString())
        XCTAssertEqual(content[1]["type"] as? String, "text")
    }
}

final class UIElementListTests: XCTestCase {
    private func element(
        _ role: String, _ label: String, _ x: Double = 0, _ y: Double = 0,
        _ w: Double = 100, _ h: Double = 20
    ) -> UIElement {
        UIElement(role: role, label: label, x: x, y: y, width: w, height: h)
    }

    func testDropsUnnamedDecorativeAndDuplicateElements() {
        let pruned = UIElementList.prune([
            element("AXButton", "Save"),
            element("AXStaticText", "Just a label"),
            element("AXButton", ""),
            element("AXButton", "Tiny", 0, 0, 2, 2),
            element("AXButton", "Save"),
        ])
        XCTAssertEqual(pruned.map(\.label), ["Save"])
    }

    func testRespectsTheLimit() {
        let many = (0..<100).map { element("AXButton", "b\($0)", 0, Double($0)) }
        XCTAssertEqual(UIElementList.prune(many, limit: 10).count, 10)
    }

    func testRendersCentresSoTheOverlayHasSomethingToAimAt() {
        let text = UIElementList.render([element("AXButton", "Save", 100, 200, 40, 20)])
        XCTAssertEqual(text, "Button \"Save\" at 120,210")
    }
}

final class PromptTests: XCTestCase {


    func testComposedTurnEndsWithTheSpeechReminder() {
        let turn = Prompt.compose(context: "FRONTMOST APP: Safari", transcript: "what is this")
        XCTAssertTrue(turn.contains("FRONTMOST APP: Safari"))
        XCTAssertTrue(turn.contains("The user said: what is this"))
        // Last position is the point: it must outrank injected house styles.
        XCTAssertTrue(turn.hasSuffix(Prompt.turnReminder))
    }

}

final class ContinuationTagTests: XCTestCase {
    private func drain(_ chunks: [String]) -> [Segment] {
        var filter = ResponseStreamFilter()
        var segments: [Segment] = []
        for chunk in chunks { segments += filter.append(chunk) }
        let tail = filter.flush()
        if !tail.isEmpty { segments.append(.text(tail)) }
        return segments
    }

    func testTheModelCanSayItIsWaitingOnTheUser() {
        let segments = drain(["Click the razor tool. <point x=\"40\" y=\"90\" label=\"Razor\"> <next>"])
        XCTAssertTrue(Walkthrough.awaitsUser(segments))
    }

    func testAnAnswerWithoutTheTagIsNotWaiting() {
        XCTAssertFalse(Walkthrough.awaitsUser(drain(["That is the razor tool."])))
    }

    func testTheTagIsNeverSpoken() {
        let segments = drain(["Do that. <next> Then stop."])
        let spoken = segments.compactMap { segment -> String? in
            if case .text(let text) = segment { return text }
            return nil
        }.joined()
        XCTAssertFalse(spoken.contains("next"))
        XCTAssertFalse(spoken.contains("<"))
    }

    func testTheTagSurvivesArrivingInPieces() {
        XCTAssertTrue(Walkthrough.awaitsUser(drain(["Do it. <ne", "xt>"])))
    }

    func testTheTagDoesNotBecomeAStepOfItsOwn() {
        let steps = Walkthrough.steps(from: drain([
            "Click here. <point x=\"1\" y=\"2\" label=\"Razor\"> <next>",
        ]))
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps[0].spoken, "Click here.")
    }
}

/// The strip beside the notch, which was a fixed 560 points whatever it held.
final class NotchStripTests: XCTestCase {
    func testAnEmptyStripIsTheSmallestItCanBe() {
        XCTAssertEqual(NotchStrip.wing(forTextWidth: 0), NotchStrip.minWing)
    }

    func testShortTextDoesNotBuyAWideStrip() {
        // "Thinking…" is about 55 points at caption size.
        let card = NotchStrip.cardWidth(notchWidth: 185, textWidth: 55)
        XCTAssertLessThan(card, 380)
        XCTAssertGreaterThan(card, 185)
    }

    func testLongTextIsCappedRatherThanSpanningTheDisplay() {
        let card = NotchStrip.cardWidth(notchWidth: 185, textWidth: 4000)
        XCTAssertEqual(card, 185 + 2 * NotchStrip.maxWing)
    }

    func testWidthIsQuantisedSoDictationDoesNotMakeItBreathe() {
        // A caption growing a character at a time must not resize the strip on
        // every syllable.
        let widths = Set((60...78).map { NotchStrip.wing(forTextWidth: CGFloat($0)) })
        XCTAssertEqual(widths.count, 1)
    }

    func testTheTailOfALongCaptionIsWhatIsKept() {
        let caption = NotchStrip.caption(String(repeating: "a", count: 60) + " the newest words")
        XCTAssertTrue(caption.hasSuffix("the newest words"))
        XCTAssertTrue(caption.hasPrefix("…"))
    }

    func testAShortCaptionIsLeftAlone() {
        XCTAssertEqual(NotchStrip.caption("  Thinking…  "), "Thinking…")
    }
}

/// Reciting the rest of an answer at a screen it was not written for is what
/// Goo repeating itself looked like from the outside.
final class WalkthroughStalenessTests: XCTestCase {
    private func walk(builtFor app: String) -> Walkthrough {
        Walkthrough(
            steps: [
                WalkStep(spoken: "Open the File menu.", target: nil),
                WalkStep(spoken: "Choose Export.", target: nil),
            ],
            builtFor: ScreenContext(app: app, windowTitle: "Untitled"))
    }

    func testStepsStillApplyInTheAppTheyWereWrittenFor() {
        XCTAssertTrue(walk(builtFor: "Final Cut Pro")
            .stillApplies(in: ScreenContext(app: "Final Cut Pro", windowTitle: "Something else")))
    }

    func testStepsDoNotSurviveTheUserGoingSomewhereElse() {
        XCTAssertFalse(walk(builtFor: "Final Cut Pro")
            .stillApplies(in: ScreenContext(app: "Safari", windowTitle: nil)))
    }

    func testAWalkthroughWithNoRecordedScreenIsNeverStale() {
        let steps = [WalkStep(spoken: "Do it.", target: nil)]
        XCTAssertTrue(Walkthrough(steps: steps)
            .stillApplies(in: ScreenContext(app: "Anything", windowTitle: nil)))
    }
}

/// Whether a step still has anything to point at.
final class StepStillOnScreenTests: XCTestCase {
    private func step(_ labels: [String]) -> WalkStep {
        WalkStep(spoken: "do it", targets: labels.map {
            Mark(x: 0, y: 0, label: $0)
        })
    }

    func testAStepWithNothingToPointAtIsAlwaysStillValid() {
        XCTAssertTrue(WalkStep(spoken: "keep going", targets: [])
            .stillOnScreen(givenLabels: []))
    }

    func testOneSurvivingTargetIsEnough() {
        // The bug this replaces: a set of three was judged on whichever mark
        // the model happened to write first, so a screen that had not
        // meaningfully changed could end the walkthrough.
        let three = step(["Tools", "Preview", "Your clip"])
        XCTAssertTrue(three.stillOnScreen(givenLabels: ["Preview"]))
        XCTAssertTrue(three.stillOnScreen(givenLabels: ["Your clip", "Something else"]))
    }

    func testOnlyEveryTargetGoingEndsIt() {
        // Abandoning tears down the walkthrough, stops the watcher and
        // spends a follow-up, so it takes all of them.
        let three = step(["Tools", "Preview", "Your clip"])
        XCTAssertFalse(three.stillOnScreen(givenLabels: ["Inspector", "Timeline"]))
        XCTAssertFalse(three.stillOnScreen(givenLabels: []))
    }

    func testLabelsMatchWithoutRegardToCase() {
        XCTAssertTrue(step(["Save"]).stillOnScreen(givenLabels: ["save"]))
    }
}

/// Whether a turn needs a picture of the screen.
///
/// Every line here is one the user actually said, taken out of the recorded
/// transcript. A predicate about real speech invented at a desk is a
/// predicate about imagined speech.
final class NeedsTheScreenTests: XCTestCase {
    func testQuestionsAboutTheScreenKeepTheirPicture() {
        for said in [
            "Show me where the new note button is please",
            "Help me close the terminal, please",
            "Can you see",
            "Can you see it right now",
            "Can you hover over please",
            "Let's try to fix that wallpaper again please",
            "How do I create a new note in obsidian you're gonna point me with your order please",
            "What's up what I'm missing?",
            "Is there any other way where I just go to the status bar and click on the Claude logo",
            "No so you're gonna point things out and how I can open up you're gonna do that now",
        ] {
            XCTAssertTrue(Prompt.needsTheScreen(said), said)
        }
    }

    func testTheFewThatCannotBeAboutItDoNot() {
        for said in [
            "What time is it Q?",
            "IQ what time of the day is it in Japan right now?",
            "What's the time in Japan right now",
            "It's 723 right now in India what time would it be in the UK right now?",
            "We're good thanks",
            "Yeah",
            "Thank you",
            "Hi",
        ] {
            XCTAssertFalse(Prompt.needsTheScreen(said), said)
        }
    }

    func testAnythingUnrecognisedKeepsItsPicture() {
        // The default is not neutral. An unfamiliar question is far more
        // likely to be about the screen than to be one of the two families
        // above, and the cost of being wrong runs one way.
        for said in [
            "Do you know how to edit videos on Premier Pro?",
            "Give me an idea of how the network works",
            "Thought you would interrupt me and walk me through this tell me",
            "",
            "   ",
        ] {
            XCTAssertTrue(Prompt.needsTheScreen(said), "[\(said)]")
        }
    }

    func testCourtesyWrappedRoundAnInstructionIsNotCourtesy() {
        // Whole-utterance, not "contains": one content word is enough to
        // make an utterance worth looking for.
        XCTAssertTrue(Prompt.needsTheScreen("thanks, now close that tab"))
        XCTAssertTrue(Prompt.needsTheScreen("ok show me"))
    }

    // MARK: - Widened 2026-09-17, on the evidence that it never fired
    //
    // Across 200 recorded turns and 36 with the decision logged, the rule
    // withheld a picture exactly zero times. Every line below is one the user
    // actually said and paid roughly 1,500 tokens for a photograph of.

    /// The time carve-out's neighbour. A question about the weather somewhere
    /// is answered — badly, with "I can't check live weather from here" — and
    /// the screen has never once been part of that answer.
    func testWorldFactsDoNotNeedAPicture() {
        for said in [
            "How's the weather today in Bangalore?",
            "Let's say in Bangalore, what's the weather today?",
            "what's the temperature outside",
            "is it raining in london",
            "what's the forecast for tomorrow",
        ] {
            XCTAssertFalse(Prompt.needsTheScreen(said), said)
        }
    }

    /// Courtesy with one ordinary verb in it. `allSatisfy` needs every word to
    /// be a pleasantry, so "manage", "figure" and "let" each cost a picture of
    /// a screen nobody was talking about.
    func testSigningOffDoesNotNeedAPicture() {
        for said in [
            "It's fine I'll manage thanks",
            "And that's fine. I'll figure it out. Thank you.",
            "Yeah I just was testing things out and the test has ended thanks",
            "Cute I just wanna test things out we're done thanks",
            "no worries, take it from here",
        ] {
            XCTAssertFalse(Prompt.needsTheScreen(said), said)
        }
    }

    /// A sign-off is told from an instruction by what else is in it, and
    /// "that" alone is not enough — "that's fine" is an idiom, not a deixis.
    func testSigningOffStopsBeingOneAsSoonAsItPointsAtSomething() {
        for said in [
            "that's fine, now close this window",
            "never mind, show me the export button",
            "all good — what's that icon in the menu bar",
        ] {
            XCTAssertTrue(Prompt.needsTheScreen(said), said)
        }
    }

    /// Anything still naming an agent by the time this is asked is a request
    /// Goo is about to decline: `Prompt.agentTask` has already routed the real
    /// ones away, and the answer is about Goo itself rather than the screen.
    /// Eight turns in one day, one of them photographing an empty desktop to
    /// explain where the word "agent" has to go in a sentence.
    func testAnAgentRequestThatMissedItsTriggerDoesNotNeedAPicture() {
        for said in [
            "Call an agent to do the needful thanks",
            "Create an agent to do that",
            "Thank you I want you to spawn a agent which will update my Claude code",
            "Can we get an agent to update cloud code?",
        ] {
            XCTAssertFalse(Prompt.needsTheScreen(said), said)
        }
    }

}

/// Which system prompt the session asks for.
final class SystemPromptFlagTests: XCTestCase {
    private func configuration(lean: Bool?) -> ClaudeSession.Configuration {
        guard let lean else {
            return ClaudeSession.Configuration(
                cliPath: "/usr/bin/true",
                workingDirectory: URL(fileURLWithPath: "/tmp"),
                systemPrompt: "PROMPT")
        }
        return ClaudeSession.Configuration(
            cliPath: "/usr/bin/true",
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            systemPrompt: "PROMPT",
            replacesSystemPrompt: lean)
    }

    func testAppendingIsStillTheDefault() {
        // The saving is certain and the behaviour is not, so the flag that
        // changes how the model is briefed does not change on its own.
        let args = configuration(lean: nil).arguments
        XCTAssertTrue(args.contains("--append-system-prompt"))
        XCTAssertFalse(args.contains("--system-prompt"))
    }

    func testTheLeanPromptReplacesRatherThanAdds() {
        let args = configuration(lean: true).arguments
        XCTAssertTrue(args.contains("--system-prompt"))
        XCTAssertFalse(args.contains("--append-system-prompt"))
    }

    func testToolsAreDeniedByDefaultRatherThanSwitchedOff() {
        let args = configuration(lean: nil).arguments
        XCTAssertTrue(args.contains("--disallowedTools"))
        XCTAssertFalse(args.contains("--tools"))
    }

    func testSwitchingToolsOffReplacesDenyingThem() {
        // Denying a tool stops it being used; it does not stop its schema
        // being sent, which is the ~6,856 tokens a turn this is for. Naming
        // the denied ones as well would be noise — there is nothing left to
        // deny.
        let args = ClaudeSession.Configuration(
            cliPath: "/usr/bin/true",
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            systemPrompt: "PROMPT",
            disablesTools: true).arguments
        XCTAssertFalse(args.contains("--disallowedTools"))
        guard let tools = args.firstIndex(of: "--tools") else {
            return XCTFail("tools flag missing")
        }
        XCTAssertEqual(args[tools + 1], "")
    }

    func testThePromptItselfIsPassedEitherWay() {
        for lean in [true, false] {
            let args = configuration(lean: lean).arguments
            guard let flag = args.firstIndex(where: { $0.hasSuffix("system-prompt") }) else {
                return XCTFail("no system prompt flag, lean: \(lean)")
            }
            // Immediately after the flag, not merely somewhere in the list: a
            // prompt in the wrong argument position is a prompt the model
            // never sees.
            XCTAssertEqual(args[flag + 1], "PROMPT", "lean: \(lean)")
        }
    }
}

/// The menu list, which is the largest block in the text and the one that
/// repeats unchanged.
final class MenuRepetitionTests: XCTestCase {
    private func menus(_ count: Int) -> [UIElement] {
        (1...count).map {
            UIElement(role: "AXMenuItem", label: "Item \($0)", x: 0, y: 0, width: 0, height: 0)
        }
    }

    private func briefing(repeatMenus: Bool, count: Int = 30) -> String {
        ScreenBriefing.build(
            appName: "Terminal", windowTitle: nil, frame: nil,
            elements: [], menus: menus(count), repeatMenus: repeatMenus)
    }

    func testTheListIsWrittenOutWhenItIsAsked() {
        let text = briefing(repeatMenus: true)
        XCTAssertTrue(text.contains("Item 1"))
        XCTAssertTrue(text.contains("Item 30"))
    }

    func testOtherwiseItIsPointedAtRatherThanRepeated() {
        let text = briefing(repeatMenus: false)
        XCTAssertFalse(text.contains("Item 1"))
        // Saying nothing would read as "this app has no menus", which is the
        // one thing that is never true, and the model would stop offering
        // shortcuts it offered a turn earlier.
        XCTAssertTrue(text.contains("MENUS:"))
        XCTAssertTrue(text.contains("30"))
        XCTAssertTrue(text.contains("Terminal"))
    }

    func testAnAppWithNoMenusSaysNothingEitherWay() {
        for repeating in [true, false] {
            let text = ScreenBriefing.build(
                appName: "Terminal", windowTitle: nil, frame: nil,
                elements: [], menus: [], repeatMenus: repeating)
            XCTAssertFalse(text.contains("MENUS"), "repeatMenus: \(repeating)")
        }
    }

    /// Named for what it measures. Bytes are all a test here can see, and
    /// the decision to land this was not made on bytes: it was made on the
    /// instrument's own per-turn figures — roughly 400 tokens of menus
    /// against a freshly composed per-turn context of about 2,400 — which
    /// no assertion in this file has a tokeniser to reach. What is checkable
    /// is the shape of that claim, which is that the block is a large share
    /// of the text and that not repeating it takes nearly all of the share
    /// away.
    func testTheListIsALargeShareOfTheBriefingsBytes() {
        let full = briefing(repeatMenus: true).utf8.count
        let short = briefing(repeatMenus: false).utf8.count
        XCTAssertLessThan(short, full)
        // A fraction rather than a byte count, because a byte count is a
        // test of the wording: thirty short labels come to 313 bytes of an
        // 815-byte briefing, and the assertion it replaces asserted 300.
        XCTAssertGreaterThan(Double(full - short) / Double(full), 0.3)
    }

    func testTheShareGrowsWithTheMenuBar() {
        // Thirty items is half a real menu bar and the labels here are
        // short; the cap is ninety, with longer names and their shortcuts.
        // So the saving grows with the app rather than shrinking, which is
        // what makes it worth the state this feature has to keep.
        let savedAtThirty = briefing(repeatMenus: true, count: 30).utf8.count
            - briefing(repeatMenus: false, count: 30).utf8.count
        let savedAtNinety = briefing(repeatMenus: true, count: 90).utf8.count
            - briefing(repeatMenus: false, count: 90).utf8.count
        XCTAssertGreaterThan(savedAtNinety, savedAtThirty * 2)
    }
}

/// What the model is told about where the user was a moment ago.
final class PreviousAppTests: XCTestCase {
    private func briefing(previous: String?, now: String) -> String {
        ScreenBriefing.build(
            appName: now, windowTitle: nil, frame: nil,
            elements: [], menus: [], previousApp: previous)
    }

    func testAMoveBetweenApplicationsIsSaidOutLoud() {
        let text = briefing(previous: "Finder", now: "Safari")
        XCTAssertTrue(text.contains("THEY WERE IN Finder"))
        XCTAssertTrue(text.contains("never repeat an instruction about Finder"))
    }

    func testStayingPutSaysNothing() {
        XCTAssertFalse(briefing(previous: "Safari", now: "Safari").contains("THEY WERE IN"))
    }

    func testTheFirstTurnHasNowhereToHaveComeFrom() {
        XCTAssertFalse(briefing(previous: nil, now: "Safari").contains("THEY WERE IN"))
    }
}

/// The ledger is the only memory that survives the session being recycled.
final class LedgerDepthTests: XCTestCase {
    func testALessonKeepsMoreThanSixSteps() {
        var ledger = TaskLedger()
        ledger.begin(goal: "export this video")
        for step in 1...12 {
            ledger.record(spoken: "step \(step)")
        }
        let briefing = ledger.briefing ?? ""
        XCTAssertTrue(briefing.contains("step 1"), "the start of the lesson fell off")
        XCTAssertTrue(briefing.contains("step 12"))
    }
}
