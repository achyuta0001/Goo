import Foundation

/// What the user meant by what they just said.
///
/// Five things can happen to a transcript, and which one is chosen matters more
/// than almost anything else Goo does: mistake a question for a command and it
/// clicks something; mistake a command for a question and it explains what it
/// could have done. The branching grew a case at a time — agent runs, then
/// keeping pace, then calling it off, then pressing — each addition made in the
/// middle of the previous ones, and none of it reachable by a test.
///
/// It reads them in order of how much they cost to get wrong.
public enum Intent: Equatable {
    /// Hand a real task to a background agent run.
    ///
    /// `wasReadBack` says whether the user has already heard the task said
    /// back to them and agreed to it. When they have not — the explicit
    /// trigger, which starts at once since the owner's decision of
    /// 2026-09-26 — the orb's caption shows the task as heard, so a misheard
    /// one ("gender, documentation for Q") can be stopped rather than
    /// prevented. The panel no longer opens by itself (owner, 2026-09-27).
    case agent(task: String, wasReadBack: Bool)
    /// Say what was heard and wait to be told yes.
    ///
    /// Only the loose path ends here now. `.likely` waits because the *shape*
    /// of the sentence was uncertain; an explicit "agent, …" starts at once.
    case offerAgent(task: String)
    /// End the task and stop watching.
    case stop
    /// Press the control Goo just marked.
    case press
    /// Keep pace in a walkthrough: "next", "got it".
    case advance
    /// A simple command Goo does itself: a scroll, a tab, an app. See
    /// `InstantCommand`.
    case instant(InstantCommand)
    /// Say the last answer again, word for word.
    case repeatLast
    /// Everything else, which is a question for the model.
    case ask

    /// - Parameters:
    ///   - midTask: whether Goo was following or walking the user through
    ///     something when they spoke. Calling it off only means anything when
    ///     there is something to call off; without this, "stop" said into a
    ///     quiet room is a question like any other.
    ///   - hasMarker: whether Goo has a control it could press, which is the
    ///     one it last pointed at.
    ///   - walkthroughOpen: whether there are steps left to deliver.
    ///   - hasSpokenAnswer: whether Goo has said anything worth repeating.
    ///   - offeredAgentTask: the task Goo has just offered out loud, if it has.
    ///     Only the utterance immediately after the offer can take it, which is
    ///     why this is a parameter rather than state: an offer that some later
    ///     "yes" picks up is precisely the failure this parameter exists to
    ///     avoid.
    ///   - instant: what instant commands need to know about the moment, or
    ///     nil when they are off — in Settings, or because a private app is
    ///     in front, whose keys Goo leaves alone.
    public static func of(
        _ transcript: String, midTask: Bool, hasMarker: Bool, walkthroughOpen: Bool,
        hasSpokenAnswer: Bool = false, offeredAgentTask: String? = nil,
        agents: Bool = Edition.current.hasAgents,
        instant: InstantContext? = nil
    ) -> Intent {
        // Then the two that only exist mid-task, so neither can fire on an
        // ordinary question asked out of nowhere.
        if midTask, Walkthrough.isStopRequest(transcript) {
            return .stop
        }
        if hasMarker, Walkthrough.isPressRequest(transcript) {
            return .press
        }
        if walkthroughOpen, Walkthrough.isAdvanceRequest(transcript) {
            return .advance
        }
        // After the walkthrough's own words, so "next" keeps pace and "click
        // it" presses the mark, and before "say that again": "again" just
        // after an instant scroll is the scroll, and it only matches within
        // seconds of one.
        if let instant, let command = InstantCommand.match(
            transcript, frontmostApp: instant.frontmostApp,
            lastScroll: instant.lastScroll, now: instant.now) {
            return .instant(command)
        }
        // Last, so that "what" only means "say that again" when there is
        // something to say again and nothing better it could have meant.
        if hasSpokenAnswer, Walkthrough.isRepeatRequest(transcript) {
            return .repeatLast
        }
        return .ask
    }

}

/// The moment, as instant commands need it.
public struct InstantContext: Equatable, Sendable {
    public var frontmostApp: String?
    public var lastScroll: InstantScroll?
    public var now: Date

    public init(frontmostApp: String?, lastScroll: InstantScroll? = nil, now: Date = Date()) {
        self.frontmostApp = frontmostApp
        self.lastScroll = lastScroll
        self.now = now
    }
}
