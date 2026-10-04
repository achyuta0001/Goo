import Foundation

/// One thing to do, and where to do it.
public struct WalkStep: Equatable, Sendable {
    public let spoken: String
    /// Everything the sentence pointed at. Usually one; several when the
    /// model marked a set with nothing said between the marks.
    public let targets: [Mark]

    /// The first target, which is all that a single-step walkthrough ever
    /// had. Kept so the follow-up check and the watcher read unchanged.
    public var target: Mark? { targets.first }

    public init(spoken: String, targets: [Mark]) {
        self.spoken = spoken
        self.targets = targets
    }

    public init(spoken: String, target: Mark?) {
        self.init(spoken: spoken, targets: target.map { [$0] } ?? [])
    }

    /// Whether this step still has something to point at on the screen in
    /// front of the user.
    ///
    /// Judged on the whole set, not on `target`. A step whose marks number
    /// three was being decided by whichever one the model happened to write
    /// first: if that label had gone and the other two were still there, the
    /// walkthrough was abandoned mid-way through a screen that had not
    /// changed in any way that mattered.
    ///
    /// Any one surviving is enough. Abandoning is the destructive answer —
    /// it tears down the walkthrough, stops the watcher and spends a
    /// follow-up — so it takes every target being gone, not the first.
    public func stillOnScreen(givenLabels labels: [String]) -> Bool {
        guard !targets.isEmpty else { return true }
        return targets.contains { target in
            labels.contains { $0.caseInsensitiveCompare(target.label) == .orderedSame }
        }
    }
}

/// Turns an answer into steps taken at the user's pace.
///
/// The failure mode this exists to prevent is Goo reciting six instructions
/// while the user is still looking for the first button. A walkthrough speaks
/// one step, marks it, and then waits — for the screen to change, or for the
/// user to say they are ready.
public final class Walkthrough {
    public private(set) var steps: [WalkStep]
    public private(set) var index = 0

    /// The screen the steps were written about.
    ///
    /// Every step after the first was composed from one photograph, and its
    /// coordinates were measured on it. Once the user is somewhere else those
    /// steps describe a window that is gone — so Goo reciting the next one is
    /// not merely late, it is about the wrong screen, and it lands as Goo
    /// repeating itself for no reason the user can see.
    public private(set) var builtFor: ScreenContext?

    public init(steps: [WalkStep], builtFor: ScreenContext? = nil) {
        self.steps = steps
        self.builtFor = builtFor
    }

    /// Whether the remaining steps still describe what is in front of the user.
    ///
    /// The application is the test, not the window title: a walkthrough that
    /// says "open System Settings" *expects* the app to change, but the steps
    /// after it were still written about the old one, so they have to be
    /// replaced by a fresh look either way. What differs is only whether the
    /// user did as asked, and the model can see that for itself.
    public func stillApplies(in now: ScreenContext) -> Bool {
        guard let builtFor else { return true }
        return builtFor.app == now.app
    }

    public var current: WalkStep? {
        index < steps.count ? steps[index] : nil
    }

    public var isFinished: Bool { index >= steps.count }

    public var remaining: Int { max(0, steps.count - index) }

    /// Moves to the next step and returns it, or nil when there are none left.
    @discardableResult
    public func advance() -> WalkStep? {
        guard !isFinished else { return nil }
        index += 1
        return current
    }

    /// Groups an answer into steps: each screen marker closes the step that the
    /// words in front of it describe. Markers written back to back — nothing
    /// said between them — describe one thing together and become one step.
    public static func steps(from segments: [Segment]) -> [WalkStep] {
        var steps: [WalkStep] = []
        var text = ""
        var run: [Mark] = []

        func close() {
            guard !run.isEmpty else { return }
            let spoken = text.trimmingCharacters(in: .whitespacesAndNewlines)
            steps.append(WalkStep(spoken: spoken.isEmpty ? run[0].label : spoken,
                                  targets: run))
            text = ""
            run = []
        }

        for segment in segments {
            switch segment {
            case .text(let chunk):
                // A chunk that is only whitespace — the newline the model put
                // between two markers — is not words starting again, and
                // must not split a run of marks that belong together.
                if !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    close()
                }
                text += chunk
            case .awaitUser:
                // The model has handed the user something to do and wants to
                // see the result before it says anything else, so a mark
                // before this point and a mark after it are not one set —
                // whatever comes next describes a screen that doesn't exist
                // until the user has acted.
                close()
            case .point(let mark):
                run.append(mark)
            }
        }
        close()

        let tail = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            steps.append(WalkStep(spoken: tail, target: nil))
        }
        return steps
    }

    /// Whether the model said it is waiting on the user to do something.
    public static func awaitsUser(_ segments: [Segment]) -> Bool {
        segments.contains(.awaitUser)
    }

    /// Things a user says to mean "I did that, keep going".
    private static let advancePhrases: Set<String> = [
        "next", "ok", "okay", "done", "got it", "yep", "yes", "yeah",
        "continue", "go on", "then", "and then", "what next", "next step",
        "finished", "did it", "ready",
    ]

    /// True when a transcript is the user keeping pace rather than asking
    /// something new, so it should not cost a round trip to the model.
    public static func isAdvanceRequest(_ transcript: String) -> Bool {
        advancePhrases.contains(normalise(transcript))
    }

    /// Ways of saying "we are finished here".
    ///
    /// Matched exactly rather than searched for, because "how do I stop the
    /// server" is a question about stopping, not an instruction to stop, and
    /// getting that wrong means Goo goes quiet exactly when it was asked to
    /// help. Nothing here is ambiguous when it is the whole of what was said.
    private static let stopPhrases: Set<String> = [
        "stop", "stop it", "cancel", "cancel that", "never mind", "nevermind",
        "forget it", "forget that", "leave it", "that's all", "thats all",
        "that's it", "thats it", "we're done", "were done", "i'm done",
        "im done", "all done", "enough", "quit", "stop following me",
        "stop watching", "you can stop",
    ]

    /// True when the user has called it off.
    ///
    /// Worth recognising here rather than sending: it is faster, it is certain,
    /// and it lets Goo actually end the task — stop watching the screen, drop
    /// the ledger — instead of saying "okay, stopping" and carrying on
    /// watching, which is what happened before.
    public static func isStopRequest(_ transcript: String) -> Bool {
        stopPhrases.contains(normalise(transcript))
    }

    /// Ways of asking Goo to do it rather than show it.
    ///
    /// Matched exactly, and only ever against the control the user has just
    /// been shown. Clicking something on somebody's behalf is not a thing to
    /// infer from a maybe.
    private static let pressPhrases: Set<String> = [
        "click it", "click it for me", "press it", "press it for me",
        "do it", "do it for me", "go ahead", "click that", "press that",
        "you do it", "click for me",
    ]

    /// Ways of asking to hear it again.
    ///
    /// Speech has no scrollback. Missing a word means either asking the model
    /// to say the whole thing over — a round trip, and it will paraphrase
    /// rather than repeat, so the bit that was missed may not come back at all
    /// — or giving up. Goo has the sentence; it should just say it again.
    private static let repeatPhrases: Set<String> = [
        "what", "what was that", "say that again", "repeat that", "repeat",
        "come again", "sorry what", "sorry", "again", "one more time",
        "i missed that", "didn't catch that", "didn't hear that",
        "can you repeat that", "say it again", "pardon",
    ]

    public static func isRepeatRequest(_ transcript: String) -> Bool {
        repeatPhrases.contains(normalise(transcript))
    }

    public static func isPressRequest(_ transcript: String) -> Bool {
        pressPhrases.contains(normalise(transcript))
    }

    private static func normalise(_ transcript: String) -> String {
        transcript.lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
    }
}
