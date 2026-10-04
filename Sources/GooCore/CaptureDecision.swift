import Foundation

/// Whether a turn takes a picture of the screen, and why.
///
/// The rule is `Prompt.needsTheScreen`, a judgement about language. The guards
/// are facts about the moment: mid-task speech is short, ambiguous and about
/// the screen — "yes", "that one", "we're good" said three steps into a
/// walkthrough is not somebody signing off — so any of them keeps the picture
/// whatever the rule made of the words.
///
/// Together in one place, and out of `AppDelegate`, because a guard that was
/// not a fact hid here for a week: the caller reset the follow-along budget
/// for every fresh question and then asked whether it was following along,
/// which it now always was. The rule could not withhold a picture on any
/// ordinary question, and across two hundred recorded turns it never did once.
/// A constant dressed as a guard is invisible in `A || B || C || D`, and
/// exactly what a test of the whole expression catches.
public struct CaptureDecision: Equatable, Sendable {
    /// What the language rule alone made of it.
    ///
    /// What it has recorded so far, counted on 2026-09-18: five turns of two
    /// hundred carry `screenshotWanted` at all, the field being a day old.
    /// Three are the same sign-off sentence and two of those disagree with
    /// `screenshotSent` — rule no, picture sent — and both predate the
    /// `isFollowing` fix that this type was written for, so the guard that
    /// overrode them is the constant itself. The one instrumented turn after
    /// the fix agrees. Which is to say the field works and has measured
    /// nothing yet; the question it was added for still needs the app to be
    /// used.
    public let ruleWantsScreen: Bool
    /// What is actually done, rule and guards together.
    public let wantsScreen: Bool

    public static func of(
        transcript: String, midTask: Bool, walkthroughOpen: Bool,
        watching: Bool, hasMarker: Bool
    ) -> CaptureDecision {
        let rule = Prompt.needsTheScreen(transcript)
        return CaptureDecision(
            ruleWantsScreen: rule,
            wantsScreen: rule || midTask || walkthroughOpen || watching || hasMarker)
    }

    public static func wantsScreen(
        transcript: String, midTask: Bool, walkthroughOpen: Bool,
        watching: Bool, hasMarker: Bool
    ) -> Bool {
        of(transcript: transcript, midTask: midTask, walkthroughOpen: walkthroughOpen,
           watching: watching, hasMarker: hasMarker).wantsScreen
    }
}
