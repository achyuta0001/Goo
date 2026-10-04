import XCTest
@testable import GooCore

final class SpeechTextTests: XCTestCase {
    func testStripsMarkupThatWouldBeReadAloud() {
        XCTAssertEqual(
            SpeechText.normalize("Click the **Save** button in `Settings`."),
            "Click the Save button in Settings.")
    }

    func testExpandsAbbreviationsThatGetSpelledOut() {
        XCTAssertEqual(
            SpeechText.normalize("Use a browser, e.g. Safari."),
            "Use a browser, for example Safari.")
        XCTAssertEqual(SpeechText.normalize("Files & folders"), "Files and folders")
    }

    func testSpeaksOnlyTheLastPartOfAPath() {
        // "Users slash me slash Documents" is unlistenable, and the leading
        // directories are never what the listener needed.
        XCTAssertEqual(
            SpeechText.normalize("It is in /Users/me/Documents"), "It is in Documents")
    }

    func testALoneSlashIsStillSpoken() {
        XCTAssertEqual(SpeechText.normalize("and/or"), "and slash or")
    }

    func testLongerPauseAfterAQuestionThanAComma() {
        XCTAssertGreaterThan(
            SpeechText.pause(after: "Which one?"), SpeechText.pause(after: "First,"))
    }
}

final class SessionLogTests: XCTestCase {
    private func makeLog(limit: Int = 200) -> SessionLog {
        SessionLog(fileURL: nil, turnLimit: limit)
    }

    func testNewestTurnComesFirst() {
        let log = makeLog()
        log.startTurn(heard: "one", appName: "Safari", windowTitle: nil)
        log.startTurn(heard: "two", appName: "Safari", windowTitle: nil)
        XCTAssertEqual(log.latestTurn?.heard, "two")
    }

    func testTurnsAreCappped() {
        let log = makeLog(limit: 3)
        for index in 0..<10 {
            log.startTurn(heard: "\(index)", appName: "Safari", windowTitle: nil)
        }
        XCTAssertEqual(log.turns.count, 3)
        XCTAssertEqual(log.turns.first?.heard, "9")
    }

    func testUpdatingATurnRecordsTheAnswerAndTiming() {
        let log = makeLog()
        let id = log.startTurn(heard: "hi", appName: "Safari", windowTitle: "Start")
        log.update(id) { turn in
            turn.answer = "hello"
            turn.firstTokenSeconds = 1.2
        }
        XCTAssertEqual(log.latestTurn?.answer, "hello")
        XCTAssertEqual(log.latestTurn?.firstTokenSeconds, 1.2)
    }

    func testMedianFirstTokenIgnoresTurnsThatNeverAnswered() {
        let log = makeLog()
        for value in [3.0, 1.0, 2.0] {
            let id = log.startTurn(heard: "q", appName: "Safari", windowTitle: nil)
            log.update(id) { $0.firstTokenSeconds = value }
        }
        log.startTurn(heard: "unanswered", appName: "Safari", windowTitle: nil)
        XCTAssertEqual(log.medianFirstToken, 2.0)
    }

    func testEveryHoldContinuesTheSameConversation() {
        let log = makeLog()
        log.startTurn(heard: "one", appName: "Safari", windowTitle: nil)
        log.startTurn(heard: "two", appName: "Safari", windowTitle: nil)
        let groups = log.conversations()
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].turns.map(\.heard), ["two", "one"])
    }

    func testOnlyAnExplicitResetStartsANewConversation() {
        let log = makeLog()
        log.startTurn(heard: "one", appName: "Safari", windowTitle: nil)
        log.startNewConversation()
        log.startTurn(heard: "two", appName: "Safari", windowTitle: nil)

        let groups = log.conversations()
        XCTAssertEqual(groups.count, 2)
        // Newest conversation first, so the live one is at the top.
        XCTAssertEqual(groups[0].turns.map(\.heard), ["two"])
        XCTAssertEqual(groups[1].turns.map(\.heard), ["one"])
    }

    /// A follow-up Goo sent itself when the screen changed, and that got no
    /// answer, is not something anybody said or heard. Seven of them sat in
    /// a real conversation list as rows with a heading and nothing under it.
    func testASilentScreenChangeFollowUpIsLeftOutOfTheList() {
        let log = makeLog()
        log.startTurn(heard: "walk me through exporting", appName: "Final Cut Pro", windowTitle: nil)
        log.startTurn(heard: Turn.screenChangedHeard, appName: "Final Cut Pro", windowTitle: nil)
        let groups = log.conversations()
        XCTAssertEqual(groups.first?.turns.map(\.heard), ["walk me through exporting"])
    }

    func testAScreenChangeFollowUpThatAnsweredStays() {
        let log = makeLog()
        let id = log.startTurn(heard: Turn.screenChangedHeard, appName: "Final Cut Pro", windowTitle: nil)
        log.update(id) { $0.answer = "Now choose Export." }
        XCTAssertEqual(log.conversations().first?.turns.count, 1)
    }

    /// A conversation made of nothing but silent follow-ups is not listed at
    /// all, rather than listed empty.
    func testAConversationOfOnlySilentFollowUpsIsNotListed() {
        let log = makeLog()
        log.startTurn(heard: "one", appName: "Safari", windowTitle: nil)
        log.startNewConversation()
        log.startTurn(heard: Turn.screenChangedHeard, appName: "Safari", windowTitle: nil)
        XCTAssertEqual(log.conversations().map { $0.turns.map(\.heard) }, [["one"]])
    }

    /// A question the user asked that got no answer still shows: that is a
    /// failure they should be able to see.
    func testAnUnansweredQuestionFromTheUserStays() {
        let log = makeLog()
        log.startTurn(heard: "mark the close button", appName: "Terminal", windowTitle: nil)
        XCTAssertEqual(log.conversations().first?.turns.count, 1)
    }

    func testTurnsFromBeforeConversationsExistedGroupTogether() {
        let log = makeLog()
        log.startTurn(heard: "new", appName: "Safari", windowTitle: nil)
        // A transcript written by an older build has no conversation id.
        let legacy = Turn(conversationID: nil, heard: "old", appName: "Safari")
        XCTAssertNil(legacy.conversationID)
        XCTAssertEqual(log.conversations().count, 1)
    }

    func testAgentRunsTrackRunningAndFinishedState() {
        let log = makeLog()
        let id = log.startAgentRun(task: "build a thing", folder: "/tmp")
        XCTAssertEqual(log.runningAgentCount, 1)
        log.finishAgentRun(id, output: "done", failed: false)
        XCTAssertEqual(log.runningAgentCount, 0)
        XCTAssertEqual(log.agentRuns.first?.output, "done")
        XCTAssertNotNil(log.agentRuns.first?.finishedAt)
    }

    func testOnlyTheNewestScreenshotsAreWorthKeeping() {
        let log = makeLog()
        for index in 0..<5 {
            let id = log.startTurn(heard: "q", appName: "Safari", windowTitle: nil)
            log.update(id) { $0.screenshotFile = "shot\(index).jpg" }
        }
        let orphans = log.orphanedScreenshots(keepingNewest: 2)
        XCTAssertEqual(Set(orphans), ["shot0.jpg", "shot1.jpg", "shot2.jpg"])
    }

    func testARunLeftInFlightByAQuitComesBackMarkedInterrupted() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("goo-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let first = SessionLog(fileURL: url)
        first.startAgentRun(task: "long job", folder: "/tmp")
        // Writes are coalesced now, so a quit — which is what this test is
        // about — flushes them. Reading the file without that is reading it
        // before it exists.
        first.flush()

        let reopened = SessionLog(fileURL: url)
        XCTAssertEqual(reopened.runningAgentCount, 0)
        XCTAssertTrue(try XCTUnwrap(reopened.agentRuns.first).failed)
    }

    func testAnAgentRunRecordsTheConversationItBelongsTo() {
        let log = SessionLog(fileURL: nil)
        let session = UUID()
        let id = log.startAgentRun(task: "tidy the imports", folder: "/tmp", sessionID: session)
        XCTAssertEqual(log.agentRuns.first(where: { $0.id == id })?.sessionID, session)
    }

    /// The parameter is optional, so every existing caller keeps working and old
    /// records decode with no session. Asserted rather than assumed, because an
    /// optional that silently defaults is how a run ends up unresumable with
    /// nothing to say why.
    func testARunStartedWithoutASessionHasNone() {
        let log = SessionLog(fileURL: nil)
        let id = log.startAgentRun(task: "tidy the imports", folder: "/tmp")
        XCTAssertNil(log.agentRuns.first(where: { $0.id == id })?.sessionID)
    }
}

final class WalkthroughTests: XCTestCase {
    private let first = Mark(x: 10, y: 20, label: "Apple menu")
    private let second = Mark(x: 30, y: 40, label: "System Settings")

    func testEachMarkerClosesTheStepDescribingIt() {
        let steps = Walkthrough.steps(from: [
            .text("Open the Apple menu. "),
            .point(first),
            .text(" Then choose System Settings. "),
            .point(second),
        ])
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].spoken, "Open the Apple menu.")
        XCTAssertEqual(steps[0].target, first)
        XCTAssertEqual(steps[1].spoken, "Then choose System Settings.")
        XCTAssertEqual(steps[1].target, second)
    }

    func testTrailingWordsBecomeAFinalStepWithNothingToPointAt() {
        let steps = Walkthrough.steps(from: [
            .text("Click here. "), .point(first), .text(" That's it."),
        ])
        XCTAssertEqual(steps.count, 2)
        XCTAssertNil(steps[1].target)
        XCTAssertEqual(steps[1].spoken, "That's it.")
    }

    func testAMarkerWithNothingSaidAboutItFallsBackToItsLabel() {
        let steps = Walkthrough.steps(from: [.point(first)])
        XCTAssertEqual(steps[0].spoken, "Apple menu")
    }

    func testAnAnswerWithNoMarkersIsASingleStep() {
        let steps = Walkthrough.steps(from: [.text("It's already enabled.")])
        XCTAssertEqual(steps, [WalkStep(spoken: "It's already enabled.", target: nil)])
    }

    func testAdvancingWalksToTheEndAndStops() {
        let walk = Walkthrough(steps: [
            WalkStep(spoken: "one", target: nil), WalkStep(spoken: "two", target: nil),
        ])
        XCTAssertEqual(walk.current?.spoken, "one")
        XCTAssertEqual(walk.advance()?.spoken, "two")
        XCTAssertNil(walk.advance())
        XCTAssertTrue(walk.isFinished)
    }

    func testKeepingPaceIsNotAQuestion() {
        XCTAssertTrue(Walkthrough.isAdvanceRequest("next"))
        XCTAssertTrue(Walkthrough.isAdvanceRequest("Got it."))
        XCTAssertTrue(Walkthrough.isAdvanceRequest("okay"))
        XCTAssertFalse(Walkthrough.isAdvanceRequest("what is this window"))
        XCTAssertFalse(Walkthrough.isAdvanceRequest("next, how do I export"))
    }

    func testMarksWithNothingSaidBetweenThemAreOneStep() {
        let segments: [Segment] = [
            .text("Here are the three parts. "),
            .point(Mark(x: 1, y: 1, label: "Tools")),
            .point(Mark(x: 2, y: 2, label: "Preview")),
            .point(Mark(x: 3, y: 3, label: "Your clip")),
        ]
        let steps = Walkthrough.steps(from: segments)
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps[0].targets.count, 3)
        XCTAssertEqual(steps[0].spoken, "Here are the three parts.")
        XCTAssertEqual(steps[0].target?.label, "Tools")
    }

    func testASentenceBetweenTwoMarksStillMakesTwoSteps() {
        let segments: [Segment] = [
            .text("Open the menu. "),
            .point(Mark(x: 1, y: 1, label: "File")),
            .text("Then choose Export. "),
            .point(Mark(x: 2, y: 2, label: "Export")),
        ]
        let steps = Walkthrough.steps(from: segments)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].targets.map(\.label), ["File"])
        XCTAssertEqual(steps[1].targets.map(\.label), ["Export"])
    }

    func testMarksSeparatedOnlyByWhitespaceAreStillOneStep() {
        // A model writing one marker per line — Prompt.swift's own example —
        // puts a bare newline between adjacent markers. That newline is not
        // words starting again, so it must not split the set in two.
        let segments: [Segment] = [
            .text("Here are the three parts. "),
            .point(Mark(x: 1, y: 1, label: "Tools")),
            .text("\n"),
            .point(Mark(x: 2, y: 2, label: "Preview")),
            .text("\n"),
            .point(Mark(x: 3, y: 3, label: "Your clip")),
        ]
        let steps = Walkthrough.steps(from: segments)
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps[0].targets.map(\.label), ["Tools", "Preview", "Your clip"])
        XCTAssertEqual(steps[0].spoken, "Here are the three parts.")
    }

    func testAwaitUserClosesTheRunSoMarksOnEitherSideAreSeparateSteps() {
        // <mark A><next><mark B>: the model is waiting to see what the user
        // did before the second mark applies, so this must stay two steps
        // rather than becoming one set.
        let segments: [Segment] = [
            .point(Mark(x: 1, y: 1, label: "Tools")),
            .awaitUser,
            .point(Mark(x: 2, y: 2, label: "Preview")),
        ]
        let steps = Walkthrough.steps(from: segments)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].targets.map(\.label), ["Tools"])
        XCTAssertEqual(steps[1].targets.map(\.label), ["Preview"])
    }
}

final class ProsodyTests: XCTestCase {
    func testPitchFallsAcrossAStatement() {
        let chunks = Prosody.chunks(
            for: "You can change that in settings, but you have to restart it first.")
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertGreaterThan(chunks.first!.pitch, chunks.last!.pitch)
    }

    func testPitchRisesAtTheEndOfAQuestion() {
        let statement = Prosody.chunks(
            for: "That is the button you wanted, over on the right side.")
        let question = Prosody.chunks(
            for: "Is that the button you wanted, over on the right side?")
        XCTAssertGreaterThan(question.last!.pitch, statement.last!.pitch)
    }

    func testTheLastWordsAreSlower() {
        let chunks = Prosody.chunks(
            for: "Open the menu at the top, then choose the second option.")
        XCTAssertLessThan(chunks.last!.rateOffset, chunks.first!.rateOffset)
    }

    func testPausesLandInsideTheSentenceNotOnlyAtItsEnd() {
        let chunks = Prosody.chunks(
            for: "Click the red button, and the window will close.")
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertGreaterThan(chunks.first!.pauseAfter, 0)
    }

    func testAnAcknowledgementGetsABeatAfterIt() {
        let chunks = Prosody.chunks(for: "Yeah, that one closes the window for you.")
        XCTAssertEqual(chunks.first?.text, "Yeah,")
        XCTAssertGreaterThan(chunks.first!.pauseAfter, 0.2)
        // It also sits above the sentence that follows it.
        XCTAssertGreaterThan(chunks.first!.pitch, chunks.last!.pitch)
    }

    func testShortSentencesAreLeftWhole() {
        // Splitting these produces a stutter, not expression.
        XCTAssertEqual(Prosody.chunks(for: "It is already on.").count, 1)
        XCTAssertEqual(Prosody.chunks(for: "Top left, the red one.").count, 1)
    }

    func testNoStubIsLeftInFrontOfABreathWord() {
        let chunks = Prosody.chunks(for: "Do that but slowly and carefully please now")
        XCTAssertTrue(chunks.allSatisfy { $0.text.split(separator: " ").count >= 2 })
    }

    func testEmptyInputProducesNothingToSay() {
        XCTAssertTrue(Prosody.chunks(for: "   ").isEmpty)
    }

    func testEveryChunkKeepsItsWords() {
        let sentence = "Open the Apple menu, then choose System Settings, and look for Sound."
        let rejoined = Prosody.chunks(for: sentence).map(\.text).joined(separator: " ")
        XCTAssertEqual(rejoined, sentence)
    }
}

final class HumanProsodyTests: XCTestCase {
    func testAYesNoQuestionRisesButAWhQuestionFalls() {
        // "Where is it?" going up is the most obviously wrong thing a
        // synthesizer can do with a question mark.
        XCTAssertEqual(Prosody.ending(of: "Is that the one you wanted?"), .rising)
        XCTAssertEqual(Prosody.ending(of: "Where is the save button?"), .falling)
        XCTAssertEqual(Prosody.ending(of: "How do I close this?"), .falling)
        XCTAssertEqual(Prosody.ending(of: "That is the one."), .falling)
    }

    func testAWhQuestionEndsLowerThanAYesNoQuestion() {
        let wh = Prosody.chunks(for: "Where is the button you were looking for?")
        let polar = Prosody.chunks(for: "Is this the button you were looking for?")
        XCTAssertLessThan(wh.last!.pitch, polar.last!.pitch)
    }

    func testEachBreathGroupStartsAboveWhereTheLastOneEnded() {
        // Downstep with reset: without it, a long sentence slides away like a
        // whistle running out of air.
        let chunks = Prosody.chunks(
            for: "Open the menu at the top, then pick the second item, "
                + "and the window will close on its own.")
        XCTAssertGreaterThan(chunks.count, 2)
        let middle = chunks[1].pitch
        let straightLineAtThatPoint = Float(
            1.035 - 0.085 * (1.0 / Double(chunks.count - 1)))
        XCTAssertGreaterThan(middle, straightLineAtThatPoint)
        // The trend is still downward overall.
        XCTAssertGreaterThan(chunks.first!.pitch, chunks.last!.pitch)
    }

    func testTheVoiceTapersOffTowardsTheEnd() {
        let chunks = Prosody.chunks(
            for: "Click the red button, and then the window closes.")
        XCTAssertGreaterThan(chunks.first!.volume, chunks.last!.volume)
    }

    func testConsecutiveSentencesDoNotStartOnTheSameNote() {
        let first = Prosody.chunks(for: "That opens the settings window.", sentenceIndex: 0)
        let second = Prosody.chunks(for: "That opens the settings window.", sentenceIndex: 1)
        XCTAssertNotEqual(first.first!.pitch, second.first!.pitch)
    }

    func testUnusuallyLongWordsGetALittleMoreRoom() {
        let plain = Prosody.chunks(for: "Open the new tab and then close it.")
        let heavy = Prosody.chunks(for: "Open the accessibility preferences and then close it.")
        XCTAssertLessThan(heavy.first!.rateOffset, plain.first!.rateOffset)
    }

    func testTheBeatBeforeTheLastItemOfAListIsLonger() {
        let chunks = Prosody.chunks(for: "Check the name, the size, and the date.")
        guard chunks.count >= 3 else { return XCTFail("expected a list to split") }
        XCTAssertGreaterThan(chunks[chunks.count - 2].pauseAfter, chunks[0].pauseAfter)
    }
}

final class KeyboardShortcutSpeechTests: XCTestCase {
    func testSymbolsBecomeWords() {
        XCTAssertEqual(SpeechText.normalize("Press \u{2318}N"), "Press command N")
        XCTAssertEqual(
            SpeechText.normalize("Press \u{2303}\u{2325}Space"),
            "Press control option Space")
    }

    func testPlusJoinedShortcutsLoseThePlus() {
        // Nobody says "cmd plus shift plus four" out loud.
        XCTAssertEqual(SpeechText.normalize("Press Cmd+N"), "Press command N")
        XCTAssertEqual(
            SpeechText.normalize("Press Cmd+Shift+4"), "Press command Shift 4")
    }

    func testAbbreviationsAreSpokenInFull() {
        XCTAssertEqual(SpeechText.normalize("Hit Esc to cancel"), "Hit escape to cancel")
        XCTAssertEqual(SpeechText.normalize("Hold Opt"), "Hold option")
    }

    func testArithmeticIsNotMistakenForAShortcut() {
        XCTAssertEqual(SpeechText.normalize("It is 2 + 2"), "It is 2 + 2")
    }
}

final class FastStartSplitTests: XCTestCase {
    // Mirrors KokoroVoice.splitForFastStart, which lives in the app target.
    // The rules are the interesting part, so they are pinned here.
    private func split(_ text: String, minimumLength: Int = 45) -> (String, String)? {
        guard text.count >= minimumLength else { return nil }
        let breaks: [Character] = [",", ";", ":", "\u{2014}", "\u{2013}"]
        let head = text.prefix(text.count * 2 / 3)
        guard let index = head.lastIndex(where: { breaks.contains($0) }) else { return nil }
        let first = String(text[..<text.index(after: index)]).trimmingCharacters(in: .whitespaces)
        let rest = String(text[text.index(after: index)...]).trimmingCharacters(in: .whitespaces)
        guard first.count >= 12, rest.count >= 12 else { return nil }
        return (first, rest)
    }

    func testALongOpeningSentenceIsCutAtItsFirstBoundary() {
        let result = split("Yeah, that's the one you want, over on the right hand side.")
        XCTAssertEqual(result?.0, "Yeah, that's the one you want,")
        XCTAssertEqual(result?.1, "over on the right hand side.")
    }

    func testShortSentencesAreNotSplit() {
        XCTAssertNil(split("Top left, the red one."))
    }

    func testNoSplitLeavesAStub() {
        // The only comma sits too early to make a sensible first clip.
        XCTAssertNil(split("Yes, the preferences window is already open for you."))
    }

    func testASentenceWithNoBoundaryIsLeftAlone() {
        XCTAssertNil(split("You will have to restart the application before that takes effect"))
    }
}

final class GuidanceTests: XCTestCase {
    private func follow(
        _ g: inout Guidance, awaits: Bool = false, target: Bool = true, steps: Bool = true
    ) -> Bool {
        g.shouldFollowUp(
            modelAwaitsUser: awaits, answerHadTarget: target, userAskedForSteps: steps)
    }

    func testTheModelSayingItIsWaitingBeatsHowTheQuestionWasPhrased() {
        // "Okay, I'm going to do this now" contains none of the guidance
        // phrases, and is exactly when following along is wanted.
        var guidance = Guidance()
        XCTAssertTrue(follow(&guidance, awaits: true, target: false, steps: false))
    }

    func testPointingAtSomethingIsItselfAHandOver() {
        // Recorded from a real session: "I was able to do that, I wanna click
        // on all artists." Nothing in that phrasing asks to be walked through
        // anything, and the model — thirty turns deep — had stopped emitting
        // <next>. The answer still pointed at a control, which is Goo telling
        // the user to go and do something. That is the moment to keep watching.
        var guidance = Guidance()
        XCTAssertTrue(follow(&guidance, awaits: false, target: true, steps: false))
    }

    func testTheModelSayingItIsWaitingSurvivesASilentAnswer() {
        // <next> is decisive: an answer that says "go and do this" without a
        // marker is still mid-task, however many silent ones came before.
        var guidance = Guidance()
        XCTAssertTrue(follow(&guidance, target: false))
        XCTAssertTrue(follow(&guidance, awaits: true, target: false))
        XCTAssertTrue(follow(&guidance, target: false))
    }

    func testALongLessonDoesNotRunOutPrematurely() {
        // Learning an application is dozens of steps, not a handful.
        var guidance = Guidance()
        for _ in 0..<40 {
            XCTAssertTrue(follow(&guidance, awaits: true))
            guidance.spendFollowUp()
        }
    }

    func testGooKeepsWatchingAfterAGuidanceRequestThatPointedSomewhere() {
        var guidance = Guidance()
        XCTAssertTrue(follow(&guidance))
    }

    func testGooDoesNotFollowAroundAfterAPlainQuestion() {
        // "What is this window?" is answered, not walked through: nothing was
        // asked for and the answer has nothing to point at.
        var guidance = Guidance()
        XCTAssertFalse(follow(&guidance, target: false, steps: false))
    }

    func testOneAnswerWithNothingToPointAtIsAnOrdinaryStep() {
        // A video editor's timeline is a canvas, so "drag the clip onto track
        // two" carries no marker while leaving plenty to do.
        var guidance = Guidance()
        XCTAssertTrue(follow(&guidance, target: false))
    }

    func testTwoAnswersWithNothingToPointAtEndTheGuidance() {
        // How the end of a task looks: "that's it, you're all set", then a
        // look at the screen that finds nothing left to say.
        var guidance = Guidance()
        XCTAssertTrue(follow(&guidance, target: false))
        XCTAssertFalse(follow(&guidance, target: false))
        XCTAssertFalse(guidance.isFollowing)
        XCTAssertFalse(follow(&guidance))
    }

    func testPointingAgainClearsTheRunOfSilentAnswers() {
        // A lesson that goes quiet for a step and then points again is still
        // a lesson, and must not be counted towards giving up.
        var guidance = Guidance()
        for _ in 0..<4 {
            XCTAssertTrue(follow(&guidance, target: false))
            XCTAssertTrue(follow(&guidance, target: true))
        }
    }

    func testFollowingIsBoundedSoItCannotLoop() {
        var guidance = Guidance(budget: 3)
        for _ in 0..<3 {
            XCTAssertTrue(follow(&guidance))
            guidance.spendFollowUp()
        }
        XCTAssertFalse(follow(&guidance))
    }

    func testReturningToTheSameControlIsAllowedButNotForever() {
        // An editor has the user come back to the same control repeatedly, so
        // two in a row is legitimate. Three means nothing is moving.
        var guidance = Guidance()
        let save = Mark(x: 100, y: 200, label: "Save")
        guidance.noteTarget(save)
        guidance.noteTarget(Mark(x: 104, y: 203, label: "Save"))
        XCTAssertTrue(follow(&guidance, awaits: true))
        guidance.noteTarget(save)
        guidance.noteTarget(save)
        XCTAssertFalse(follow(&guidance, awaits: true))
    }

    func testMovingOnToADifferentControlKeepsItGoing() {
        var guidance = Guidance()
        guidance.noteTarget(Mark(x: 100, y: 200, label: "Save"))
        guidance.noteTarget(Mark(x: 640, y: 480, label: "Export"))
        XCTAssertTrue(follow(&guidance))
    }

    func testANewQuestionRestoresTheBudget() {
        var guidance = Guidance(budget: 2)
        guidance.spendFollowUp()
        guidance.spendFollowUp()
        XCTAssertFalse(guidance.isFollowing)
        guidance.reset()
        XCTAssertTrue(follow(&guidance))
    }

    func testAskingToBeWalkedThroughSomethingIsRecognised() {
        for asked in ["how do I change my wallpaper", "walk me through this",
                      "show me how to export", "what do I do next",
                      "help me set this up", "I want to add an account"] {
            XCTAssertTrue(Prompt.wantsGuidance(asked), asked)
        }
    }

    func testPlainQuestionsAreNotGuidanceRequests() {
        for asked in ["what is on my screen", "what does this button do",
                      "read me the error", "who wrote this file"] {
            XCTAssertFalse(Prompt.wantsGuidance(asked), asked)
        }
    }

    func testThePromptTeachesMarksAndWhenToLeaveExtentsOff() {
        let prompt = Prompt.talk()
        XCTAssertTrue(prompt.contains("<mark shape=\"box\""))
        XCTAssertTrue(prompt.contains("Leave w and h off"))
        // Stated as a permission, the rule was read as one: a live run marked
        // a terminal's text pane — not a control, not in the list — with no
        // w and h, and nothing could be outlined. The consequence has to be
        // in the prompt, not only in the code that copes with it.
        XCTAssertTrue(prompt.contains("cannot be outlined at all"))
        // Which corner x and y name was never stated, and the model's answer
        // and Goo's reading of it disagreed by half the mark's height.
        XCTAssertTrue(prompt.contains("top-left corner of the area"))
        // Circle is parsed and drawn but deliberately not taught.
        XCTAssertFalse(prompt.contains("shape=\"circle\""))
    }

    func testAWithheldPictureSaysSoDifferentlyFromABrokenOne() {
        let withheld = ScreenBriefing.build(
            appName: "Terminal", windowTitle: nil, frame: nil,
            elements: [], menus: [], pictureWithheld: true)
        let failed = ScreenBriefing.build(
            appName: "Terminal", windowTitle: nil, frame: nil,
            elements: [], menus: [], pictureWithheld: false)

        // Both must stop the model describing a screen it was never shown.
        XCTAssertTrue(withheld.contains("NO PICTURE"))
        XCTAssertTrue(failed.contains("NO PICTURE"))

        // A capture that failed is something wrong the user may need to hear
        // about. A withheld one is Goo's own choice, and getting it wrong is
        // recoverable only if the model says it did not look.
        XCTAssertTrue(failed.contains("capture failed"))
        XCTAssertFalse(withheld.contains("capture failed"))
        XCTAssertTrue(withheld.contains("did not look"))
    }

    func testAFinishedAgentRunStopsSayingWhatItIsDoing() {
        let log = SessionLog(fileURL: URL(fileURLWithPath: "/dev/null"))
        let id = log.startAgentRun(task: "tidy the repo", folder: "/tmp")

        log.update(agentRun: id) { $0.activity = "Bash · 3 steps" }
        XCTAssertEqual(log.agentRuns.first?.activity, "Bash · 3 steps")

        // A finished run still showing what it was doing four minutes ago
        // reads as one that is still doing it.
        log.finishAgentRun(id, output: "done", failed: false)
        XCTAssertNil(log.agentRuns.first?.activity)
        XCTAssertFalse(log.agentRuns.first?.isRunning ?? true)
    }

    func testTheUserTakingOverStopsIt() {
        var guidance = Guidance()
        guidance.stop()
        XCTAssertFalse(follow(&guidance))
    }
}

final class ScreenSignatureTests: XCTestCase {
    private func signature(app: String, window: String, controls: String) -> String {
        [app, window, "12", controls, "focus"].joined(separator: "/")
    }

    func testSwitchingApplicationIsWorthActingOnAtOnce() {
        let before = signature(app: "Spotlight", window: "", controls: "a")
        let after = signature(app: "Obsidian", window: "Vault", controls: "b")
        XCTAssertTrue(ScreenSignature.isStrongChange(before, after))
    }

    func testARenamedWindowIsNot() {
        // A terminal restates its command on every prompt. Acting on that is
        // Goo going to look two hundred times in five minutes.
        let before = signature(app: "Terminal", window: "goo — swift build", controls: "a")
        let after = signature(app: "Terminal", window: "goo — git push", controls: "a")
        XCTAssertFalse(ScreenSignature.isStrongChange(before, after))
    }

    func testAControlAppearingIsNot() {
        // A menu opening under the pointer looks like this, and closes again
        // before the next sample.
        let before = signature(app: "Finder", window: "Downloads", controls: "a")
        let after = signature(app: "Finder", window: "Downloads", controls: "b")
        XCTAssertFalse(ScreenSignature.isStrongChange(before, after))
    }

    func testTheDifferenceIsNamed() {
        let before = signature(app: "Finder", window: "Downloads", controls: "a")
        let after = signature(app: "Finder", window: "Documents", controls: "a")
        XCTAssertEqual(ScreenSignature.describeDifference(before, after), "window")
    }
}

final class StalenessTests: XCTestCase {
    private let spotlight = ScreenContext(app: "Spotlight", windowTitle: nil)

    func testAnAnswerAboutAWindowTheUserHasLeftIsDropped() {
        // Recorded from a real session: told to press command-space, the user
        // pressed it, typed "obsidian" and was already in the app by the time
        // the answer saying "now type obsidian" came back.
        let now = ScreenContext(app: "Obsidian", windowTitle: "main")
        XCTAssertTrue(Staleness.hasMovedOn(from: spotlight, to: now, retriesUsed: 0))
    }

    func testStayingPutKeepsTheAnswer() {
        XCTAssertFalse(Staleness.hasMovedOn(from: spotlight, to: spotlight, retriesUsed: 0))
    }

    func testARenamedWindowIsNotLeaving() {
        let before = ScreenContext(app: "Obsidian", windowTitle: "Untitled")
        let after = ScreenContext(app: "Obsidian", windowTitle: "goo notes")
        XCTAssertFalse(Staleness.hasMovedOn(from: before, to: after, retriesUsed: 0))
    }

    func testItGivesUpAfterOneGo() {
        // Someone moving faster than Goo can answer is better served by a late
        // answer than by silence.
        let now = ScreenContext(app: "Obsidian", windowTitle: "main")
        XCTAssertFalse(Staleness.hasMovedOn(from: spotlight, to: now, retriesUsed: 1))
    }
}

final class WebUIElementTests: XCTestCase {
    private func element(
        _ role: String, _ label: String, named: Bool = true, x: Double = 100, y: Double = 100
    ) -> UIElement {
        UIElement(role: role, label: label, x: x, y: y, width: 24, height: 24, isNamed: named)
    }

    func testAControlInAWebUISurvives() {
        // Obsidian's sidebar, read from the real accessibility tree: every
        // control the user can press is an AXGroup carrying its name in
        // AXDescription. Nothing in the window is an AXButton except the three
        // traffic lights, so a role allowlist alone leaves Goo with nothing to
        // point at and it falls back to reading instructions aloud.
        let kept = UIElementList.prune([
            element("AXGroup", "Open command palette"),
            element("AXGroup", "Create new canvas", x: 140),
        ])
        XCTAssertEqual(kept.count, 2)
    }

    func testLayoutBoxesAreStillDropped() {
        // The same window holds thirty-odd unnamed groups. They are the page's
        // scaffolding, and listing them would bury the real controls.
        XCTAssertTrue(UIElementList.prune([
            element("AXGroup", "", named: false),
            element("AXImage", "", named: false, x: 200),
        ]).isEmpty)
    }

    func testProseIsNotAControl() {
        // Static text carries its own words as its value, so admitting it on
        // the strength of having a label would put the whole document in the
        // list one paragraph at a time.
        XCTAssertTrue(UIElementList.prune([
            element("AXStaticText", "6 backlinks", named: false),
        ]).isEmpty)
    }

    func testAButtonWithNoNameIsStillDropped() {
        XCTAssertTrue(UIElementList.prune([element("AXButton", "", named: false)]).isEmpty)
    }

    func testTheSameControlIsNotListedTwice() {
        // A named group usually wraps a named image at the same spot. Both are
        // the button, and saying it twice spends tokens and confuses the count.
        let kept = UIElementList.prune([
            element("AXGroup", "New note"),
            element("AXImage", "New note", x: 103, y: 102),
        ])
        XCTAssertEqual(kept.count, 1)
    }
}

extension WebUIElementTests {
    func testAControlTheSizeOfTheWindowIsNotAControl() {
        // A web view names its outermost group after the window. Pointing at
        // its centre looks deliberate and is nowhere.
        let page = UIElement(
            role: "AXGroup", label: "decisions - main - Obsidian",
            x: 0, y: 0, width: 1400, height: 900)
        let button = UIElement(
            role: "AXGroup", label: "Open command palette",
            x: 243, y: 314, width: 22, height: 22)
        let kept = UIElementList.prune(
            [page, button],
            window: Bounds(x: 0, y: 0, width: 1400, height: 900))
        XCTAssertEqual(kept.map(\.label), ["Open command palette"])
    }

    func testWithoutAWindowSizeNothingIsJudgedOnItsSize() {
        let page = UIElement(
            role: "AXGroup", label: "decisions", x: 0, y: 0, width: 1400, height: 900)
        XCTAssertEqual(UIElementList.prune([page]).count, 1)
    }
}

final class TaskLedgerTests: XCTestCase {
    func testTheGoalAndTheRoadTravelledBothReachTheModel() {
        var ledger = TaskLedger()
        ledger.begin(goal: "open obsidian and make a note")
        ledger.record(spoken: "Press command-space.", target: "Spotlight")
        ledger.record(spoken: "Type obsidian and hit return.")
        let briefing = try! XCTUnwrap(ledger.briefing)
        XCTAssertTrue(briefing.contains("open obsidian and make a note"))
        XCTAssertTrue(briefing.contains("1. Press command-space. [pointed at: Spotlight]"))
        XCTAssertTrue(briefing.contains("2. Type obsidian and hit return."))
    }

    func testTheFirstStepSaysSoRatherThanListingNothing() {
        var ledger = TaskLedger()
        ledger.begin(goal: "open obsidian")
        XCTAssertTrue(try XCTUnwrap(ledger.briefing).contains("NOTHING DONE YET"))
    }

    func testNoTaskMeansNoBriefing() {
        XCTAssertNil(TaskLedger().briefing)
    }

    func testANewQuestionStartsAgain() {
        var ledger = TaskLedger()
        ledger.begin(goal: "open obsidian")
        ledger.record(spoken: "Press command-space.")
        ledger.begin(goal: "what is the time in Japan")
        XCTAssertEqual(ledger.done, [])
        XCTAssertTrue(try XCTUnwrap(ledger.briefing).contains("Japan"))
    }

    func testRestatingTheSameStepDoesNotCountTwice() {
        // The model repeats itself when a screen change turns out to be
        // nothing. Two identical entries would then read as progress.
        var ledger = TaskLedger()
        ledger.begin(goal: "open obsidian")
        ledger.record(spoken: "Press command-space.")
        ledger.record(spoken: "Press command-space.")
        XCTAssertEqual(ledger.done.count, 1)
    }

    func testALongLessonKeepsOnlyTheRecentPast() {
        var ledger = TaskLedger(depth: 3)
        ledger.begin(goal: "learn the editor")
        for step in 1...6 { ledger.record(spoken: "step \(step)") }
        XCTAssertEqual(ledger.done, ["step 4", "step 5", "step 6"])
    }
}

final class PointSnapTests: XCTestCase {
    private let palette = UIElement(
        role: "AXGroup", label: "Open command palette",
        x: 232, y: 303, width: 22, height: 22)
    private let graph = UIElement(
        role: "AXGroup", label: "Open graph view",
        x: 232, y: 175, width: 22, height: 22)

    func testWhatTheModelCalledItBeatsWhereItPutIt() {
        // The label is copied from the list Goo supplied, so it identifies a
        // row exactly. The coordinates are retyped, and digits go missing.
        let asked = Mark(x: 243, y: 260, label: "Open command palette")
        let got = PointSnap.resolve(asked, to: [graph, palette])
        XCTAssertEqual(got.mark.x, 243, accuracy: 0.01)
        XCTAssertEqual(got.mark.y, 314, accuracy: 0.01)
    }

    func testAMarkerInsideAControlIsCentredOnIt() {
        let asked = Mark(x: 236, y: 306, label: "the palette button")
        let got = PointSnap.resolve(asked, to: [graph, palette])
        XCTAssertEqual(got.mark.y, 314, accuracy: 0.01)
    }

    func testAMarkerJustOutsideIsPulledIn() {
        let asked = Mark(x: 243, y: 330, label: "that one")
        XCTAssertEqual(PointSnap.resolve(asked, to: [palette]).mark.y, 314, accuracy: 0.01)
    }

    func testAMarkerOnEmptyCanvasIsLeftAlone() {
        // A video timeline has nothing to snap to, and dragging the marker
        // across the window to the nearest button would be worse than the aim
        // the model had.
        let asked = Mark(x: 900, y: 700, label: "the clip")
        let got = PointSnap.resolve(asked, to: [graph, palette])
        XCTAssertEqual(got.mark.x, 900, accuracy: 0.01)
        XCTAssertEqual(got.mark.y, 700, accuracy: 0.01)
    }

    func testWithNothingToSnapToTheMarkerStands() {
        let asked = Mark(x: 12, y: 34, label: "anything")
        XCTAssertEqual(PointSnap.resolve(asked, to: []).mark.x, 12, accuracy: 0.01)
    }

    func testASnappedMarkTakesTheControlsOwnBounds() {
        let button = UIElement(role: "AXButton", label: "Save",
                               x: 100, y: 200, width: 60, height: 24, isNamed: true)
        // Model put it a few points off and gave extents of its own.
        let asked = Mark(x: 126, y: 210, width: 200, height: 200, label: "Save")
        let got = PointSnap.resolve(asked, to: [button])
        XCTAssertEqual(got.rect, MarkRect(x: 100, y: 200, width: 60, height: 24))
        XCTAssertEqual(got.mark.x, 130, accuracy: 0.001)
        XCTAssertEqual(got.mark.y, 212, accuracy: 0.001)
    }

    func testAMarkOnEmptyCanvasKeepsTheModelsOwnArea() {
        let asked = Mark(x: 400, y: 400, width: 120, height: 60, label: "The timeline")
        let got = PointSnap.resolve(asked, to: [])
        XCTAssertEqual(got.rect, MarkRect(x: 340, y: 370, width: 120, height: 60))
    }

    func testAMarkWithNothingToSnapToAndNoAreaHasNoRectangle() {
        let got = PointSnap.resolve(Mark(x: 400, y: 400, label: "Somewhere"), to: [])
        XCTAssertNil(got.rect)
        XCTAssertEqual(got.mark.x, 400, accuracy: 0.001)
    }

    func testAZeroSizedAreaIsTreatedAsNoAreaAtAll() {
        let got = PointSnap.resolve(
            Mark(x: 10, y: 10, width: 0, height: 40, label: "Nothing"), to: [])
        XCTAssertNil(got.rect)
    }

    func testTheShapeAndLabelSurviveResolution() {
        // resolve builds its own Mark rather than delegating to moved(_:to:),
        // which drops shape — this must be checked on the branch that
        // reconstructs a Mark from a snapped element, not the passthrough
        // branch, where an untouched mark would carry its shape and label
        // regardless of whether resolve remembered to.
        let element = UIElement(role: "AXButton", label: "Read this",
                                x: 96, y: 96, width: 8, height: 8, isNamed: true)
        let asked = Mark(x: 10, y: 10, width: 4, height: 4, shape: .highlight, label: "Read this")
        let got = PointSnap.resolve(asked, to: [element])
        XCTAssertEqual(got.mark.shape, .highlight)
        XCTAssertEqual(got.mark.label, "Read this")
        XCTAssertEqual(got.rect, MarkRect(x: 96, y: 96, width: 8, height: 8))

        // The passthrough branch, kept as a companion check.
        let untouched = PointSnap.resolve(asked, to: [])
        XCTAssertEqual(untouched.mark.shape, .highlight)
        XCTAssertEqual(untouched.mark.label, "Read this")
    }
}

final class MarkHoldTests: XCTestCase {
    private func marks(_ labels: [String]) -> [ResolvedMark] {
        labels.map { ResolvedMark(mark: Mark(x: 0, y: 0, label: $0), rect: nil) }
    }

    func testAShortLabelGetsTheFourSecondsItAlwaysGot() {
        XCTAssertEqual(MarkHold.seconds(for: marks(["Save button"])), 4.0, accuracy: 0.001)
    }

    func testMoreToReadBuysMoreTime() {
        // 3 + 3 + 4 = 10 words.
        let three = marks(["The razor tool", "Your preview here", "The clip you cut"])
        XCTAssertEqual(MarkHold.seconds(for: three), 2.2 + 0.34 * 10, accuracy: 0.001)
    }

    func testNothingOverstaysTwelveSeconds() {
        let many = marks(Array(repeating: "one two three four five", count: 20))
        XCTAssertEqual(MarkHold.seconds(for: many), 12.0, accuracy: 0.001)
    }
}

/// What one showing of a set of marks is allowed to say about how long marks
/// should stay up.
///
/// `MarkHold.seconds` is a guess — 53 of the 55 recorded turns with marks got
/// exactly the 4-second floor, so the formula's slope has moved the number
/// twice in 55 turns and its ceiling has never been reached. Settling it needs
/// the one thing nothing records: whether a mark was still there when the user
/// did something, or had already gone.
///
/// The trap these tests exist for is the one a raw average walks into. Most
/// showings end because the hold ran out, and a showing that ended that way
/// lasted exactly as long as the hold — so averaging how long marks stayed up
/// measures the constant and reports it as a finding. That is the same shape
/// as `guidance.isFollowing` being a constant inside `A || B || C || D`: a
/// number that looks like evidence and is the thing you set.
final class MarkDwellTests: XCTestCase {
    func testMarksTakenAwayWhileStillUpMeasureHowLongTheyWereWanted() {
        // Something happened at 1.84s — the chord, an escape, a barge-in, the
        // next turn — and the marks were still on screen when it did. That is
        // an observation: they were needed for 1.84 seconds and no longer.
        XCTAssertEqual(
            MarkDwell.reading(shownFor: 1.84, hold: 4.0, ending: .replaced),
            .wantedFor(1.84))
    }

    func testMarksThatFadedOnTheirOwnMeasureNothingButTheHold() {
        // They ran out. Nobody had done anything yet, so the demand is at
        // least the hold and there is no upper bound on it at all. The number
        // carried is the hold, not the 4.01 seconds the clock happened to
        // read, because the clock reading here is a restatement of the hold.
        XCTAssertEqual(
            MarkDwell.reading(shownFor: 4.013, hold: 4.0, ending: .faded),
            .atLeast(4.0))
    }

    func testBeingTakenAwayDuringTheFadeIsNotAMeasurement() {
        // `hide()` runs a 200ms fade, and the window is still visible through
        // it, so a chord grabbed 100ms in arrives as `replaced` on marks that
        // were already going. Counting that as "wanted for 4.1 seconds" would
        // quietly fill the uncensored column with rows that are the hold
        // again. Past the hold is past the hold, whoever called.
        XCTAssertEqual(
            MarkDwell.reading(shownFor: 4.1, hold: 4.0, ending: .replaced),
            .atLeast(4.0))
    }
}

final class CaptureFrameTests: XCTestCase {
    // A window 1200 points wide sitting a little in from the top left, sent at
    // 1100 pixels across: the shape of nearly every capture Goo takes.
    private let frame = CaptureFrame(
        originX: 220, originY: 100, scale: 1100.0 / 1200.0, width: 1100, height: 733)

    func testAControlIsDescribedWhereItAppearsInThePicture() {
        let (x, y) = frame.toPicture(x: 460, y: 340)
        XCTAssertEqual(x, 220, accuracy: 0.5)
        XCTAssertEqual(y, 220, accuracy: 0.5)
    }

    func testAMarkerComesBackToTheRightPlaceOnScreen() {
        let (x, y) = frame.toScreen(x: 220, y: 220)
        XCTAssertEqual(x, 460, accuracy: 0.5)
        XCTAssertEqual(y, 340, accuracy: 0.5)
    }

    func testTheRoundTripIsLossless() {
        let (px, py) = frame.toPicture(x: 900, y: 612)
        let (sx, sy) = frame.toScreen(x: px, y: py)
        XCTAssertEqual(sx, 900, accuracy: 0.01)
        XCTAssertEqual(sy, 612, accuracy: 0.01)
    }

    func testAMarkerOutsideThePictureIsReadAsScreenCoordinates() {
        // The model answering in the old space. 2400 is past the right edge of
        // an 1100 pixel picture, so it cannot be a picture coordinate.
        let (x, y) = frame.screenPoint(fromModel: 2400, 900)
        XCTAssertEqual(x, 2400, accuracy: 0.01)
        XCTAssertEqual(y, 900, accuracy: 0.01)
    }

    func testAMarkerInsideThePictureIsReadAsPictureCoordinates() {
        let (x, y) = frame.screenPoint(fromModel: 220, 220)
        XCTAssertEqual(x, 460, accuracy: 0.5)
        XCTAssertEqual(y, 340, accuracy: 0.5)
    }

    func testAnAreaComesBackAtTheRightSizeOnScreen() {
        // A window at 100,50 on screen, captured at half scale.
        let frame = CaptureFrame(originX: 100, originY: 50, scale: 0.5,
                                 width: 400, height: 300, showsWholeDisplay: false)
        let rect = frame.screenRect(fromModel: 200, 150, 80, 40)
        // The corner 200,150 in the picture is 100 + 200/0.5 = 500,
        // 50 + 150/0.5 = 350. Extents double, so 160 x 80 hanging down and
        // right of it — not centred on it, which is what the model means and
        // what this used to get wrong by half the height.
        XCTAssertEqual(rect.x, 500, accuracy: 0.001)
        XCTAssertEqual(rect.y, 350, accuracy: 0.001)
        XCTAssertEqual(rect.width, 160, accuracy: 0.001)
        XCTAssertEqual(rect.height, 80, accuracy: 0.001)
    }

    func testAnAreaLargerThanTheCaptureIsClampedToIt() {
        let frame = CaptureFrame(originX: 100, originY: 50, scale: 0.5,
                                 width: 400, height: 300, showsWholeDisplay: false)
        // The whole picture is 800 x 600 on screen, from 100,50 to 900,650.
        // The corner stays where it was asked for; only the far edge is
        // pulled in, so an over-measured region still starts in the right
        // place instead of collapsing onto the top-left of the capture.
        let rect = frame.screenRect(fromModel: 200, 150, 4000, 4000)
        XCTAssertEqual(rect.x, 500, accuracy: 0.001)
        XCTAssertEqual(rect.y, 350, accuracy: 0.001)
        XCTAssertEqual(rect.width, 400, accuracy: 0.001)
        XCTAssertEqual(rect.height, 300, accuracy: 0.001)
    }

    func testATallRegionKeepsTheTopTheModelAskedFor() {
        // The live --marktest that found this, in the shape it arrived in: a
        // 935x490 region at 150,55 of an 1100-wide picture, being the
        // terminal's output area. Read as a centre its top landed 267 points
        // above the picture and clamped flat against the edge, so the outline
        // covered the wrong half of the screen. Read as a corner it stays
        // where it was asked for, and nothing needs clamping at all.
        let rect = frame.screenRect(fromModel: 150, 55, 935, 490)
        XCTAssertEqual(rect.x, 383.6, accuracy: 0.5)
        XCTAssertEqual(rect.y, 160, accuracy: 0.5)
        XCTAssertEqual(rect.width, 1020, accuracy: 0.5)
        XCTAssertEqual(rect.height, 534.5, accuracy: 0.5)
    }

    func testAnAreaOutsideThePictureKeepsItsExtentsInScreenUnits() {
        // Same out-of-picture reading as testAMarkerOutsideThePictureIsRead-
        // AsScreenCoordinates: 2400 cannot be a picture coordinate, so the
        // corner passes through raw. Its extents must too — they were never
        // picture pixels to begin with, so scaling them by 1/scale would
        // inflate a rectangle that is already sized in screen units.
        let rect = frame.screenRect(fromModel: 2400, 900, 80, 40)
        XCTAssertEqual(rect.x, 2400, accuracy: 0.001)
        XCTAssertEqual(rect.y, 900, accuracy: 0.001)
        XCTAssertEqual(rect.width, 80, accuracy: 0.001)
        XCTAssertEqual(rect.height, 40, accuracy: 0.001)
    }
}

final class ThinTreeTests: XCTestCase {
    private func control(_ x: Double, _ y: Double, _ w: Double = 80, _ h: Double = 28) -> UIElement {
        UIElement(role: "AXButton", label: "b", x: x, y: y, width: w, height: h)
    }

    func testAToolbarAroundAnEmptyMiddleIsACanvas() {
        // A video editor: eight buttons along the top, and a timeline the
        // accessibility tree cannot see. Counting them says Goo is well
        // informed; it is looking at almost none of the window.
        let toolbar = (0..<8).map { control(Double($0) * 90, 10) }
        XCTAssertTrue(UIElementList.isThin(toolbar, windowArea: 1400 * 900))
    }

    func testAFormIsNotACanvas() {
        let rows = (0..<20).map { control(20, Double($0) * 40, 600, 34) }
        XCTAssertFalse(UIElementList.isThin(rows, windowArea: 700 * 900))
    }

    func testWithNoWindowSizeItFallsBackToCounting() {
        XCTAssertTrue(UIElementList.isThin([control(0, 0)], windowArea: 0))
        XCTAssertFalse(UIElementList.isThin(
            (0..<6).map { control(Double($0) * 10, 0) }, windowArea: 0))
    }
}

final class OpenAIProtocolTests: XCTestCase {
    func testAScreenshotTravelsAsADataURI() throws {
        let body = OpenAIProtocol.body(
            model: "llava", system: "you are Goo", history: [],
            text: "what is this", image: Data([1, 2, 3]))
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        let url = try XCTUnwrap(
            (parts.last?["image_url"] as? [String: Any])?["url"] as? String)
        XCTAssertTrue(url.hasPrefix("data:image/jpeg;base64,"))
    }

    func testATextOnlyTurnIsNotWrappedInParts() throws {
        let body = OpenAIProtocol.body(
            model: "llama3", system: "s", history: [], text: "hello", image: nil)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.last?["content"] as? String, "hello")
    }

    func testHistoryIsSentBetweenTheSystemPromptAndTheQuestion() throws {
        let body = OpenAIProtocol.body(
            model: "m", system: "s",
            history: [(role: "user", text: "first"), (role: "assistant", text: "reply")],
            text: "second", image: nil)
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String },
                       ["system", "user", "assistant", "user"])
    }

    func testADeltaIsRead() {
        let line = #"data: {"choices":[{"delta":{"content":"Yeah"}}]}"#
        XCTAssertEqual(OpenAIProtocol.chunk(from: line), .delta("Yeah"))
    }

    func testTheEndOfTheStreamIsRecognised() {
        XCTAssertEqual(OpenAIProtocol.chunk(from: "data: [DONE]"), .done)
    }

    func testAnythingElseIsIgnoredRatherThanFailing() {
        // Keep-alives, comments, the role-only opening chunk. A stream that
        // stops at the first unfamiliar line breaks when a server adds a field.
        XCTAssertEqual(OpenAIProtocol.chunk(from: ""), .ignored)
        XCTAssertEqual(OpenAIProtocol.chunk(from: ": ping"), .ignored)
        XCTAssertEqual(
            OpenAIProtocol.chunk(from: #"data: {"choices":[{"delta":{"role":"assistant"}}]}"#),
            .ignored)
    }

    func testAnAddressIsCompletedHoweverItWasTyped() {
        for typed in ["localhost:11434", "http://localhost:11434", "http://localhost:11434/v1"] {
            XCTAssertEqual(
                OpenAIProtocol.endpoint(from: typed)?.absoluteString,
                "http://localhost:11434/v1/chat/completions", "for \(typed)")
        }
    }

    func testAFullPathIsLeftAlone() {
        XCTAssertEqual(
            OpenAIProtocol.endpoint(from: "https://api.example.com/v1/chat/completions")?
                .absoluteString,
            "https://api.example.com/v1/chat/completions")
    }
}

final class KeyEquivalentTests: XCTestCase {
    func testAPlainCommandShortcut() {
        XCTAssertEqual(KeyEquivalent.describe(character: "s", modifiers: 0), "⌘S")
    }

    func testCommandShift() {
        // Written the way a Mac menu writes it: control, option, shift,
        // command, in that order, whatever order the bits arrive in.
        XCTAssertEqual(KeyEquivalent.describe(character: "e", modifiers: 1), "⇧⌘E")
    }

    func testTheOrderIsTheOneKeyboardsAreLabelledIn() {
        XCTAssertEqual(KeyEquivalent.describe(character: "p", modifiers: 1 | 2 | 4), "⌃⌥⇧⌘P")
    }

    func testTheCommandBitIsAbsence() {
        // Eight means no command, because a menu shortcut has it by default.
        XCTAssertEqual(KeyEquivalent.describe(character: "f", modifiers: 8 | 4), "⌃F")
    }

    func testAnItemWithoutAShortcutSaysNothing() {
        XCTAssertNil(KeyEquivalent.describe(character: nil, modifiers: 0))
        XCTAssertNil(KeyEquivalent.describe(character: "s", modifiers: nil))
        XCTAssertNil(KeyEquivalent.describe(character: "", modifiers: 0))
    }

    func testAShortcutWithNoModifiersAtAllIsNotOne() {
        // A lone key is a menu quirk, not something to tell somebody to press.
        XCTAssertNil(KeyEquivalent.describe(character: "x", modifiers: 8))
    }
}

final class ScreenBriefingTests: XCTestCase {
    private let frame = CaptureFrame(
        originX: 220, originY: 100, scale: 0.5, width: 600, height: 400)
    private let button = UIElement(
        role: "AXButton", label: "Export", x: 420, y: 300, width: 60, height: 24)

    func testControlsAreGivenWhereTheyAppearInThePicture() {
        let text = ScreenBriefing.build(
            appName: "Final Cut", windowTitle: "timeline", frame: frame,
            elements: [button], menus: [])
        // Centre is 450,312 on screen; a hundred and fifteen, a hundred and six
        // in a picture starting at 220,100 and shown at half size.
        XCTAssertTrue(text.contains("at 115,106"), text)
    }

    func testAWindowWithNothingReadableSaysSoOutright() {
        let text = ScreenBriefing.build(
            appName: "Final Cut", windowTitle: nil, frame: frame,
            elements: [], menus: [])
        // Case-insensitively: the sentence now follows a full stop, and what
        // is being asserted is the instruction, not its first letter.
        XCTAssertTrue(text.lowercased().contains("do not emit a point marker"), text)
        XCTAssertFalse(text.contains("UI ELEMENTS, positioned"))
    }

    func testMenusAreNamedWithoutCoordinates() {
        let menu = UIElement(
            role: "AXMenuItem", label: "File > Export  ⇧⌘E", x: 0, y: 0, width: 0, height: 0)
        let text = ScreenBriefing.build(
            appName: "Final Cut", windowTitle: nil, frame: frame,
            elements: [button], menus: [menu])
        XCTAssertTrue(text.contains("File > Export  ⇧⌘E"))
        XCTAssertFalse(text.contains("File > Export  ⇧⌘E at"))
    }

    func testTheWindowTitleIsSkippedWhenThereIsNotOne() {
        let text = ScreenBriefing.build(
            appName: "Finder", windowTitle: "", frame: nil, elements: [], menus: [])
        XCTAssertFalse(text.contains("WINDOW:"))
        XCTAssertFalse(text.contains("PICTURE:"))
    }
}

extension KeyEquivalentTests {
    func testAnAnswerTellingYouToPressSomethingCounts() {
        // Guidance judges whether an answer handed over an action. A shortcut
        // does, and it places no marker, so without this the follow-through
        // stops on exactly the instructions Goo now gives most readily.
        XCTAssertTrue(KeyEquivalent.appears(in: "Press ⇧⌘E to export."))
        XCTAssertTrue(KeyEquivalent.appears(in: "That is ⌘, for settings."))
    }

    func testAnOrdinaryAnswerDoesNot() {
        XCTAssertFalse(KeyEquivalent.appears(in: "You are looking at the timeline."))
    }

    func testAShortcutIsReadAloudInWords() {
        XCTAssertEqual(
            SpeechText.spellKeyboardShortcuts(in: "Press ⇧⌘E"),
            "Press shift command E")
    }
}

extension WebUIElementTests {
    func testAGridOfCellsCannotCrowdOutTheNavigation() {
        // A GitHub profile puts a contribution graph on screen: three hundred
        // and sixty-five labelled cells. A plain cap filled with them and the
        // navigation never made the list.
        let graph = (0..<200).map {
            UIElement(role: "AXCell", label: "No contributions on day \($0)",
                      x: Double($0), y: 233, width: 8, height: 8)
        }
        let nav = UIElement(
            role: "AXButton", label: "Repositories", x: 400, y: 90, width: 90, height: 24)
        let kept = UIElementList.prune(graph + [nav])
        XCTAssertTrue(kept.contains { $0.label == "Repositories" })
        XCTAssertEqual(kept.filter { $0.role == "AXCell" }.count,
                       UIElementList.secondaryLimit)
    }

    func testARealTableStillComesThrough() {
        let rows = (0..<5).map {
            UIElement(role: "AXCell", label: "Row \($0)",
                      x: 20, y: Double($0) * 30, width: 300, height: 24)
        }
        XCTAssertEqual(UIElementList.prune(rows).count, 5)
    }
}

extension WebUIElementTests {
    func testALabelThatOnlyNamesTheKindOfThingIsDropped() {
        // Web views produce these in quantity: a table of cells each labelled
        // "cell". Impossible to refer to, impossible to point at, and they
        // spend the cap.
        XCTAssertTrue(UIElementList.prune([
            UIElement(role: "AXCell", label: "cell", x: 1, y: 1, width: 20, height: 20),
            UIElement(role: "AXButton", label: "Button", x: 40, y: 1, width: 20, height: 20),
        ]).isEmpty)
    }

    func testARealLabelThatHappensToBeOneWordSurvives() {
        XCTAssertEqual(UIElementList.prune([
            UIElement(role: "AXButton", label: "Export", x: 1, y: 1, width: 20, height: 20),
        ]).count, 1)
    }
}

extension TaskLedgerTests {
    func testInterruptingIsNotStartingAgain() {
        // "Wait, which one is the export button?" is part of exporting.
        var ledger = TaskLedger()
        ledger.begin(goal: "export this at full resolution")
        ledger.record(spoken: "Open the File menu.")
        ledger.aside("which one is the export button")
        let briefing = try! XCTUnwrap(ledger.briefing)
        XCTAssertTrue(briefing.contains("export this at full resolution"))
        XCTAssertTrue(briefing.contains("they interrupted to ask: which one"))
    }

    func testAnAsideWithNoTaskIsNothing() {
        var ledger = TaskLedger()
        ledger.aside("what time is it")
        XCTAssertNil(ledger.briefing)
    }
}

final class StopRequestTests: XCTestCase {
    func testCallingItOff() {
        for phrase in ["stop", "Never mind.", "that's all", "You can stop", "forget it"] {
            XCTAssertTrue(Walkthrough.isStopRequest(phrase), phrase)
        }
    }

    func testAQuestionAboutStoppingIsNotAnInstructionToStop() {
        // Going quiet here is going quiet exactly when help was asked for.
        for phrase in ["how do I stop the server", "can you stop the build",
                       "what stops it from running"] {
            XCTAssertFalse(Walkthrough.isStopRequest(phrase), phrase)
        }
    }

    func testKeepingPaceIsNotStopping() {
        XCTAssertFalse(Walkthrough.isStopRequest("next"))
        XCTAssertTrue(Walkthrough.isAdvanceRequest("next"))
    }
}

extension WebUIElementTests {
    func testSomethingScrolledOutOfViewIsNotPointedAt() {
        // The accessibility tree keeps reporting a position for a row that has
        // scrolled above the top of its list. Pointing at one puts the marker
        // somewhere the user cannot see, over whatever else is there.
        let window = Bounds(x: 100, y: 80, width: 800, height: 600)
        let visible = UIElement(
            role: "AXCell", label: "Inbox", x: 120, y: 200, width: 200, height: 24)
        let scrolledAway = UIElement(
            role: "AXCell", label: "Archive", x: 120, y: -400, width: 200, height: 24)
        XCTAssertEqual(
            UIElementList.prune([visible, scrolledAway], window: window).map(\.label),
            ["Inbox"])
    }

    func testSomethingPartlyVisibleIsKept() {
        // A row half off the bottom is still a row somebody can be sent to.
        let window = Bounds(x: 0, y: 0, width: 800, height: 600)
        let edge = UIElement(
            role: "AXButton", label: "Save", x: 20, y: 590, width: 80, height: 30)
        XCTAssertEqual(UIElementList.prune([edge], window: window).count, 1)
    }
}

extension StopRequestTests {
    func testAskingGooToDoIt() {
        for phrase in ["click it", "Press it for me", "go ahead", "do it"] {
            XCTAssertTrue(Walkthrough.isPressRequest(phrase), phrase)
        }
    }

    func testTalkingAboutClickingIsNotAskingForIt() {
        // Pressing something on somebody's behalf is not a thing to infer.
        for phrase in ["what happens if I click it", "should I click it",
                       "where do I click"] {
            XCTAssertFalse(Walkthrough.isPressRequest(phrase), phrase)
        }
    }
}

extension ScreenBriefingTests {
    func testOtherWindowsAreNamedButNotDescribed() {
        let text = ScreenBriefing.build(
            appName: "Obsidian", windowTitle: "decisions", frame: nil,
            elements: [], menus: [], otherWindows: ["runbook", "voice"])
        XCTAssertTrue(text.contains("runbook"))
        XCTAssertTrue(text.contains("must not describe"))
    }

    func testASingleWindowSaysNothingAboutOthers() {
        let text = ScreenBriefing.build(
            appName: "Obsidian", windowTitle: "decisions", frame: nil,
            elements: [], menus: [], otherWindows: [])
        XCTAssertFalse(text.contains("OTHER WINDOWS"))
    }
}

final class IntentTests: XCTestCase {
    private func intent(
        _ text: String, midTask: Bool = false, marker: Bool = false, walkthrough: Bool = false
    ) -> Intent {
        // Pro, the edition with agents: the routing these tests guard only
        // exists there. `FreeEditionAgentTests` covers the free build.
        Intent.of(text, midTask: midTask, hasMarker: marker, walkthroughOpen: walkthrough,
                  agents: true)
    }

    func testAnOrdinaryQuestionGoesToTheModel() {
        XCTAssertEqual(intent("what am I looking at"), .ask)
    }

    func testStoppingOnlyMeansSomethingWhenThereIsSomethingToStop() {
        // "Stop" said into a quiet room is a question like any other.
        XCTAssertEqual(intent("stop"), .ask)
        XCTAssertEqual(intent("stop", midTask: true), .stop)
    }

    func testPressingNeedsSomethingToPress() {
        XCTAssertEqual(intent("click it"), .ask)
        XCTAssertEqual(intent("click it", marker: true), .press)
    }

    func testKeepingPaceNeedsAWalkthroughToKeepPaceWith() {
        XCTAssertEqual(intent("next"), .ask)
        XCTAssertEqual(intent("next", walkthrough: true), .advance)
    }


    func testAQuestionAboutClickingIsStillAQuestion() {
        XCTAssertEqual(intent("should I click it", marker: true), .ask)
    }
}

extension WebUIElementTests {
    func testSomethingScrolledAwayIsStillNameable() {
        // Dropping it outright was half a fix. It must not be pointed at, but
        // it is still the answer to "where is the export button", and saying
        // nothing leaves the user scrolling blind or told it is not there.
        let window = Bounds(x: 0, y: 0, width: 800, height: 600)
        let away = UIElement(
            role: "AXButton", label: "Export", x: 20, y: -300, width: 80, height: 30)
        let visible = UIElement(
            role: "AXButton", label: "Save", x: 20, y: 100, width: 80, height: 30)
        let hidden = UIElementList.outOfView([away, visible], window: window)
        XCTAssertEqual(hidden.map(\.label), ["Export"])
        // With no size, so nothing downstream will place a marker on it.
        XCTAssertEqual(hidden.first?.width, 0)
        XCTAssertEqual(PointSnap.resolve(
            Mark(x: 500, y: 400, label: "Export"), to: hidden).mark.x, 500, accuracy: 0.01)
    }
}

extension IntentTests {
    func testAskingToHearItAgain() {
        for phrase in ["what was that", "say that again", "sorry", "pardon"] {
            XCTAssertEqual(
                Intent.of(phrase, midTask: false, hasMarker: false,
                          walkthroughOpen: false, hasSpokenAnswer: true),
                .repeatLast, phrase)
        }
    }

    func testThereHasToBeSomethingToRepeat() {
        // "What" with nothing said yet is a question, not a request to repeat.
        XCTAssertEqual(
            Intent.of("what", midTask: false, hasMarker: false,
                      walkthroughOpen: false, hasSpokenAnswer: false),
            .ask)
    }

    func testARealQuestionBeginningWithWhatIsNotARepeat() {
        XCTAssertEqual(
            Intent.of("what is this window", midTask: false, hasMarker: false,
                      walkthroughOpen: false, hasSpokenAnswer: true),
            .ask)
    }
}

extension ScreenBriefingTests {
    func testThePictureIsDescribedForWhatItIs() {
        let window = CaptureFrame(
            originX: 0, originY: 0, scale: 1, width: 600, height: 400)
        let screen = CaptureFrame(
            originX: 0, originY: 0, scale: 1, width: 600, height: 400,
            showsWholeDisplay: true)
        func text(_ frame: CaptureFrame) -> String {
            ScreenBriefing.build(
                appName: "Finder", windowTitle: nil, frame: frame,
                elements: [], menus: [])
        }
        XCTAssertTrue(text(window).contains("the window in front"))
        XCTAssertTrue(text(screen).contains("the whole screen"))
        XCTAssertFalse(text(screen).contains("the window in front"))
    }
}

final class SettingsDefaultTests: XCTestCase {
    private func freshSettings() -> Settings {
        let suite = "goo.tests.\(UUID().uuidString)"
        return Settings(defaults: UserDefaults(suiteName: suite)!)
    }

    func testEffortStartsLow() {
        // Registered defaults are returned by string(forKey:), so a default
        // expressed only as a fallback in the getter never fires. This asserts
        // what a new install actually gets, not what the getter says.
        XCTAssertEqual(freshSettings().effort, "low")
    }

    func testTheOtherDefaultsAreWhatTheyClaim() {
        let settings = freshSettings()
        XCTAssertEqual(settings.model, "sonnet")
        XCTAssertEqual(settings.screenshotScope, .focusedWindow)
        XCTAssertEqual(settings.provider, .claudeCode)
        XCTAssertTrue(settings.autoFollow)
        XCTAssertFalse(settings.mayPress)
    }

    func testBargeInIsOnForAFreshInstall() {
        XCTAssertTrue(freshSettings().bargeInEnabled)
    }

    /// Full size. It started at 0.6 while the drops sat in a lens; without
    /// the lens the drops are the whole orb, and at 0.6 they were too small
    /// to see.
    func testTheOrbStartsAtFullSize() {
        XCTAssertEqual(freshSettings().orbScale.factor, 1.0, accuracy: 0.0001)
    }

    /// The orb is drawn in a window sized from this, so a nonsense value is a
    /// nonsense window — zero makes it invisible with no way back from the
    /// interface it is part of, and a large one paints a dinner plate over
    /// whatever the user is doing.
    func testAnAbsurdOrbScaleIsClampedRatherThanDrawn() {
        let settings = freshSettings()
        settings.orbScale = OrbGeometry.Scale(0)
        XCTAssertEqual(settings.orbScale.factor, 0.4, accuracy: 0.0001)
        settings.orbScale = OrbGeometry.Scale(12)
        XCTAssertEqual(settings.orbScale.factor, 1.5, accuracy: 0.0001)
    }

    /// The width every picture is scaled to before it goes up. Unchanged by
    /// default — 1100 is what every recorded turn was taken at — and a
    /// setting so that a smaller one can be tried without a rebuild.
    func testPicturesGoUpAtTheWidthTheyAlwaysHave() {
        XCTAssertEqual(freshSettings().screenshotMaxWidth, 1100)
    }

    /// Below 640 a menu item stops being legible to anybody; above 1568 the
    /// model scales the picture down itself, so every extra pixel is upload
    /// time bought for nothing.
    func testAnAbsurdPictureWidthIsClampedRatherThanSent() {
        let settings = freshSettings()
        settings.screenshotMaxWidth = 10
        XCTAssertEqual(settings.screenshotMaxWidth, 640)
        settings.screenshotMaxWidth = 5000
        XCTAssertEqual(settings.screenshotMaxWidth, 1568)
        settings.screenshotMaxWidth = 800
        XCTAssertEqual(settings.screenshotMaxWidth, 800)
    }

    /// A display nobody has ever dropped an orb on has no entry, and
    /// `.default` is what answers for it — the same place orbs have always
    /// been, on a display that has never been told otherwise.
    func testAnUnknownDisplayGetsTheDefaultAnchor() {
        XCTAssertEqual(freshSettings().orbAnchor(forDisplay: "9999"), .default)
    }

    /// What is stored is a string, and a string can be anything: written by
    /// hand with `defaults write`, left behind by a version that spelled it
    /// differently, or half-written. `OrbAnchor.init(stored:)` is tested
    /// against rubbish on its own; this is the getter every orb on screen
    /// actually asks, and the one whose fallback decides whether a bad value
    /// puts orbs where nobody can find them.
    func testARubbishStoredAnchorFallsBackToTheDefault() {
        let suite = "goo.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = Settings(defaults: defaults)
        // The key's spelling is pinned by asking `setOrbAnchor` for it rather
        // than written down twice: a renamed prefix fails here, instead of
        // leaving the assertion below writing rubbish into a key nobody reads
        // and passing for the wrong reason.
        settings.setOrbAnchor(OrbAnchor(edge: .left, fraction: 0.25), forDisplay: "42")
        XCTAssertEqual(defaults.string(forKey: "goo.orb.anchor.42"), "left:0.25")

        defaults.set("halfway up the bottom", forKey: "goo.orb.anchor.42")
        XCTAssertEqual(settings.orbAnchor(forDisplay: "42"), .default)
    }

    func testASetAnchorIsReadBackForThatDisplay() {
        let settings = freshSettings()
        settings.setOrbAnchor(OrbAnchor(edge: .left, fraction: 0.25), forDisplay: "1")
        XCTAssertEqual(settings.orbAnchor(forDisplay: "1"), OrbAnchor(edge: .left, fraction: 0.25))
    }

    /// Per display, not a single global value: a laptop screen and a desk
    /// monitor are different places to work, and an anchor set on one must
    /// not leak onto the other.
    func testTwoDisplaysRememberSeparateAnchors() {
        let settings = freshSettings()
        settings.setOrbAnchor(OrbAnchor(edge: .left, fraction: 0.1), forDisplay: "1")
        settings.setOrbAnchor(OrbAnchor(edge: .right, fraction: 0.9), forDisplay: "2")
        XCTAssertEqual(settings.orbAnchor(forDisplay: "1"), OrbAnchor(edge: .left, fraction: 0.1))
        XCTAssertEqual(settings.orbAnchor(forDisplay: "2"), OrbAnchor(edge: .right, fraction: 0.9))
    }
}

extension CaptureFrameTests {
    func testAWindowWiderThanTheLimitIsScaledDown() {
        let frame = CaptureFrame.forCapture(
            origin: (x: 220, y: 100), size: (width: 2200, height: 1400),
            maxWidth: 1100, wholeDisplay: false)
        XCTAssertEqual(frame.scale, 0.5, accuracy: 0.001)
        XCTAssertEqual(frame.width, 1100)
        XCTAssertEqual(frame.height, 700)
        // And a control at the window's centre lands at the picture's centre.
        let (x, y) = frame.toPicture(x: 220 + 1100, y: 100 + 700)
        XCTAssertEqual(x, 550, accuracy: 0.5)
        XCTAssertEqual(y, 350, accuracy: 0.5)
    }

    func testANarrowWindowIsNotEnlarged() {
        // Scaling it up costs bytes and adds nothing to see.
        let frame = CaptureFrame.forCapture(
            origin: (x: 0, y: 0), size: (width: 600, height: 400),
            maxWidth: 1100, wholeDisplay: false)
        XCTAssertEqual(frame.scale, 1, accuracy: 0.001)
        XCTAssertEqual(frame.width, 600)
    }

    func testADegenerateSizeDoesNotDivideByZero() {
        let frame = CaptureFrame.forCapture(
            origin: (x: 0, y: 0), size: (width: 0, height: 0),
            maxWidth: 1100, wholeDisplay: true)
        XCTAssertTrue(frame.scale > 0)
        XCTAssertTrue(frame.showsWholeDisplay)
    }
}

extension SessionLogTests {
    func testWritesAreCoalescedButNotLost() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("goo-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        let log = SessionLog(fileURL: url)
        let turn = log.startTurn(heard: "hello", appName: "Finder", windowTitle: nil)
        for word in ["one.", "two.", "three."] {
            log.update(turn) { $0.answer += word }
        }
        // Nothing on disk yet: a turn is updated once per spoken sentence, and
        // writing the whole log each time put an atomic file write on the main
        // thread during the one moment where a stall is audible.
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        log.flush()
        let reopened = SessionLog(fileURL: url)
        XCTAssertEqual(reopened.turns.first?.answer, "one.two.three.")
    }
}

extension ScreenBriefingTests {
    func testABlindTurnSaysSo() {
        // Screen recording denied, or the capture failed. The standing
        // instruction tells the model it is usually looking at a screenshot,
        // so saying nothing here invites it to describe one never taken.
        let text = ScreenBriefing.build(
            appName: "Finder", windowTitle: "Downloads", frame: nil,
            elements: [button], menus: [])
        XCTAssertTrue(text.contains("NO PICTURE"))
        XCTAssertTrue(text.contains("Do not describe what the screen looks like"))
    }

    func testATurnWithAPictureDoesNotSayThat() {
        let text = ScreenBriefing.build(
            appName: "Finder", windowTitle: "Downloads", frame: frame,
            elements: [button], menus: [])
        XCTAssertFalse(text.contains("NO PICTURE"))
    }
}

extension ScreenBriefingTests {
    /// What a window with nothing readable in it is told about marks.
    ///
    /// The line forbidding a marker was written before marks existed, and
    /// named only a *point*. A run in VS Code on 2026-09-21 obeyed it to the
    /// letter — thirteen turns, zero controls offered, and every mark it wrote
    /// was `shape=box` with no w and no h. A box with no extents and nothing
    /// to snap to becomes a bare point, which is exactly what the line was
    /// there to prevent, so the letter and the intent had come apart.
    func testAWindowWithNothingReadableAsksForExtents() {
        let text = ScreenBriefing.build(
            appName: "Code", windowTitle: "main.swift", frame: frame,
            elements: [], menus: [])
        XCTAssertTrue(text.contains("none readable here"), text)
        // The one case where the model is the only source of a size.
        XCTAssertTrue(text.lowercased().contains("w and h"), text)
    }

    func testAWindowWithControlsIsNotToldToMeasureThem() {
        // Goo knows their size exactly, and a measured guess is worse than a
        // snap to the real thing.
        let text = ScreenBriefing.build(
            appName: "Finder", windowTitle: "Downloads", frame: frame,
            elements: [button], menus: [])
        XCTAssertFalse(text.contains("none readable here"), text)
    }

    func testAMissingPermissionIsNotTheWindowsFault() {
        // A window with nothing readable and a denied permission look identical
        // from here, and only one of them is something the user can fix.
        let text = ScreenBriefing.build(
            appName: "Finder", windowTitle: nil, frame: frame,
            elements: [], menus: [], canReadControls: false)
        XCTAssertTrue(text.contains("NO ACCESSIBILITY PERMISSION"))
        XCTAssertTrue(text.contains("System Settings"))
        XCTAssertFalse(text.contains("none readable here"))
    }
}

final class SpokenFailureTests: XCTestCase {
    func testAShortFailureIsSaidAsItIs() {
        XCTAssertEqual(
            SpeechText.spokenFailure("Rate limit reached. Try again in a minute."),
            "Rate limit reached.")
    }

    func testMachineOutputIsNotReadAloud() {
        // A JSON fragment read by a speech synthesiser is a punishment.
        XCTAssertEqual(
            SpeechText.spokenFailure(#"{"error":{"type":"overloaded_error"}}"#),
            "Something went wrong on Claude's side.")
    }

    func testAParagraphIsNotReadAloud() {
        let long = String(repeating: "something went badly wrong here ", count: 12)
        XCTAssertEqual(
            SpeechText.spokenFailure(long), "Something went wrong on Claude's side.")
    }

    func testNothingAtAllStillSaysSomething() {
        XCTAssertEqual(
            SpeechText.spokenFailure("   "), "Something went wrong on Claude's side.")
    }
}

final class MarkCodableTests: XCTestCase {
    func testATranscriptWrittenBeforeShapesExistedStillDecodes() throws {
        let json = Data(#"{"x":10,"y":20,"label":"Save"}"#.utf8)
        let mark = try JSONDecoder().decode(Mark.self, from: json)
        XCTAssertEqual(mark.shape, .box)
        XCTAssertNil(mark.width)
        XCTAssertNil(mark.height)
        XCTAssertEqual(mark.label, "Save")
    }

    func testAMarkSurvivesARoundTrip() throws {
        let mark = Mark(x: 1, y: 2, width: 3, height: 4, shape: .highlight, label: "Read this")
        let data = try JSONEncoder().encode(mark)
        XCTAssertEqual(try JSONDecoder().decode(Mark.self, from: data), mark)
    }
}

final class BargeInTests: XCTestCase {
    func testOneStrayWordIsNotAnInterruption() {
        var barge = BargeIn()
        // A single token is the shape a mis-recognition takes.
        XCTAssertEqual(barge.heard("the", at: 0), .ignore)
    }

    func testTwoWordsFire() {
        var barge = BargeIn()
        XCTAssertEqual(barge.heard("no wait", at: 0), .fire)
    }

    func testItFiresOnlyOnce() {
        var barge = BargeIn()
        XCTAssertEqual(barge.heard("no wait", at: 0), .fire)
        XCTAssertEqual(barge.heard("no wait stop", at: 0.3), .ignore)
    }

    func testStillTalkingKeepsItWaiting() {
        var barge = BargeIn()
        _ = barge.heard("no wait", at: 0)
        _ = barge.heard("no wait go back", at: 0.8)
        // 0.9s after the last new words, which is less than the silence
        // window, so the user is mid-sentence.
        XCTAssertEqual(barge.tick(at: 1.7), .ignore)
    }

    func testQuietAfterTalkingSendsTheTurn() {
        var barge = BargeIn()
        _ = barge.heard("no wait", at: 0)
        XCTAssertEqual(barge.tick(at: 1.1), .send)
    }

    func testItSendsOnlyOnce() {
        var barge = BargeIn()
        _ = barge.heard("no wait", at: 0)
        XCTAssertEqual(barge.tick(at: 1.1), .send)
        XCTAssertEqual(barge.tick(at: 2.0), .ignore)
    }

    func testTickBeforeAnythingWasHeardDoesNothing() {
        var barge = BargeIn()
        XCTAssertEqual(barge.tick(at: 60), .ignore)
    }

    func testItKeepsTheWordsItHeard() {
        var barge = BargeIn()
        _ = barge.heard("no wait", at: 0)
        _ = barge.heard("no wait go back", at: 0.4)
        XCTAssertEqual(barge.transcript, "no wait go back")
    }

    func testResetForgetsEverything() {
        var barge = BargeIn()
        _ = barge.heard("no wait", at: 0)
        barge.reset()
        XCTAssertEqual(barge.transcript, "")
        XCTAssertEqual(barge.tick(at: 10), .ignore)
        XCTAssertEqual(barge.heard("no wait", at: 11), .fire)
    }

    func testSilenceBoundaryAtExactlyOneSecondSends() {
        var barge = BargeIn()
        _ = barge.heard("no wait", at: 0)
        // Exactly on the boundary, not a hair past it: the window is "at
        // least this long", not "longer than this". A tick landing exactly
        // at lastChange + silence must still send.
        XCTAssertEqual(barge.tick(at: 1.0), .send)
    }

    func testStrayWordIsNotRecordedIntoTheTranscript() {
        var barge = BargeIn()
        // Sub-threshold input must be discarded outright, not recorded and
        // then merely not acted on.
        XCTAssertEqual(barge.heard("the", at: 0), .ignore)
        XCTAssertEqual(barge.transcript, "")
    }

    func testRepeatedIdenticalPartialsStillSendOnSchedule() {
        var barge = BargeIn()
        _ = barge.heard("no wait", at: 0)

        // Real speech recognisers re-deliver an unchanged partial on a
        // fixed cadence even once the user has gone quiet. None of those
        // redeliveries may push the silence window out: the clock only
        // restarts when the words actually change, so the turn must still
        // send on schedule despite a steady stream of identical "heard"
        // calls arriving alongside the ticks.
        var sawSend = false
        for tenths in 1...50 {
            let time = Double(tenths) * 0.1
            _ = barge.heard("no wait", at: time)
            if barge.tick(at: time) == .send {
                sawSend = true
            }
        }

        XCTAssertTrue(sawSend, "expected .send within the 5s window despite repeated identical partials")
    }

    func testAResetMidUtteranceStillCatchesTheSameSentence() {
        var barge = BargeIn()
        // Fired at a moment the wiring cannot act on — Goo is between two
        // sentences of its own answer, so there is nothing to talk over yet —
        // and reset there rather than left latched.
        XCTAssertEqual(barge.heard("no wait", at: 0), .fire)
        barge.reset()

        // The user has not stopped talking, and a recogniser's partials are
        // cumulative within one session: the next one carries the whole
        // utterance, not just the new words. So the same sentence crosses the
        // threshold again and fires again a fraction of a second later, at a
        // moment the wiring can act on.
        XCTAssertEqual(barge.heard("no wait go back", at: 0.2), .fire)
        XCTAssertEqual(barge.transcript, "no wait go back")
        // And the silence window runs from the words that fired it, so the
        // turn still goes out a second after the user actually stops.
        XCTAssertEqual(barge.tick(at: 1.1), .ignore)
        XCTAssertEqual(barge.tick(at: 1.2), .send)
    }
}

final class InterruptionIntentTests: XCTestCase {
    func testTheThingsPeopleCutInWithAreAnsweredWithoutTheModel() {
        // Talking over an answer is not a special kind of speech, and what
        // gets said over one is mostly short and mostly local: ask to hear it
        // again, ask for the thing to be clicked, ask for the next step. Each
        // of these is handled without a screenshot or a round trip — but only
        // if the words go through `Intent.of` on their way, which is the whole
        // reason an interruption is routed through `ask()` like any other
        // utterance rather than sent straight to the model.
        XCTAssertEqual(
            Intent.of("say that again", midTask: false, hasMarker: false,
                      walkthroughOpen: false, hasSpokenAnswer: true),
            .repeatLast)
        XCTAssertEqual(
            Intent.of("click it", midTask: false, hasMarker: true,
                      walkthroughOpen: false, hasSpokenAnswer: true),
            .press)
        XCTAssertEqual(
            Intent.of("stop", midTask: true, hasMarker: false,
                      walkthroughOpen: false, hasSpokenAnswer: true),
            .stop)
        // And a real question asked over an answer is still a real question.
        XCTAssertEqual(
            Intent.of("no wait, which one is the export button", midTask: true,
                      hasMarker: false, walkthroughOpen: false, hasSpokenAnswer: true),
            .ask)
    }
}

final class BackendTurnOrderingTests: XCTestCase {
    func testAClaudeSessionSendDoesNotCancelTheTurnBeforeIt() {
        let session = ClaudeSession(configuration: .init(
            cliPath: "/usr/bin/true",
            workingDirectory: URL(fileURLWithPath: NSTemporaryDirectory()),
            systemPrompt: ""))

        // Pinned because the interruption handling is built on it. Goo keeps
        // one flag per turn it is still owed an answer for, in the order the
        // turns went out, and reads each result against the oldest of them —
        // which is only meaningful if asking again leaves the previous
        // question standing. If this ever becomes true, that queue has to be
        // emptied on every send instead, or every answer after an
        // interruption is read against the wrong question.
        XCTAssertFalse(session.sendCancelsOutstandingTurn)
    }
}

/// Where a mark's rectangle came from, said by the thing that decided it.
///
/// `--marktest` worked this out by matching the resolved rectangle against the
/// offered elements, which is a rule living somewhere other than the decision
/// it describes — the arrangement this project has already been caught by
/// once, when the parser hardcoded its own trigger beside a list that looked
/// like the source of truth. The app needs the same answer in its log, and two
/// copies of an inference is one too many.
final class MarkSourceTests: XCTestCase {
    private let button = UIElement(
        role: "AXButton", label: "Export", x: 100, y: 200, width: 80, height: 24)

    func testAMarkOnAKnownControlSaysAccessibility() {
        let got = PointSnap.resolve(Mark(x: 138, y: 210, label: "Export"), to: [button])
        XCTAssertEqual(got.source, .accessibility)
        XCTAssertNotNil(got.rect)
    }

    func testAnAreaNothingKnowsAboutSaysExtents() {
        // The canvas case marks were built for: no control, and the model's
        // own measurement is the only source of a size there is.
        let got = PointSnap.resolve(
            Mark(x: 600, y: 400, width: 200, height: 80, shape: .box, label: "the timeline"),
            to: [button])
        XCTAssertEqual(got.source, .extents)
        XCTAssertNotNil(got.rect)
    }

    func testAMarkThatResolvedToNothingSaysSo() {
        // Knows where it is and not how big: the bare point, and the case
        // that had every mark in a VS Code window looking like a ring.
        let got = PointSnap.resolve(Mark(x: 900, y: 700, shape: .box, label: "that panel"),
                                    to: [button])
        XCTAssertEqual(got.source, .none)
        XCTAssertNil(got.rect)
    }
}
