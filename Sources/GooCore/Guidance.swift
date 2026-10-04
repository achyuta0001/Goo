import Foundation

/// Decides whether Goo keeps following along after it has answered.
///
/// The problem this solves: an answer that ends by pointing at something is
/// rarely the end of the task. The user goes and does it, the screen changes,
/// and by then Goo has gone idle — so they have to hold the hotkey again just
/// to ask "and now?". Guidance keeps Goo watching after any answer that pointed
/// somewhere, so it can carry on unprompted.
///
/// The budget exists because the same mechanism, unbounded, is a loop: Goo
/// answers, the screen changes because of what the user did, Goo answers again.
/// Guidance ends on its own when an answer stops pointing at anything, which is
/// what the model does once the task is finished.
public struct Guidance: Equatable {
    /// Follow-ups left before Goo stops volunteering.
    public private(set) var remaining: Int
    private let budget: Int

    /// Whether an answer has actually handed something over and Goo is
    /// watching for what happens next.
    ///
    /// Separate from the budget because they are different facts, and reading
    /// one as the other is a bug that hides: `isFollowing` was `remaining > 0`,
    /// a fresh `Guidance` has a full budget, and so Goo considered itself to be
    /// following along from the moment it launched — before a question had ever
    /// been asked. The picture rule's guard read that and forced a photograph
    /// onto every turn for a week; `Intent.of(midTask:)` read it and was told
    /// every question arrived mid-task.
    private var handedOver = false

    public init(budget: Int = 60) {
        self.budget = budget
        self.remaining = budget
    }

    /// The last place Goo pointed, to notice when it stops making progress.
    private var lastTarget: Mark?
    private var repeats = 0

    /// Consecutive answers that pointed at nothing, to tell an ordinary
    /// unmarked step apart from the end of the task.
    private var silentAnswers = 0

    /// Call once per answer delivered.
    ///
    /// - Parameters:
    ///   - answerHadTarget: whether the answer pointed at anything. An answer
    ///     with nothing to point at means there is nothing left to do.
    ///   - userAskedForSteps: whether the user asked to be walked through
    ///     something. Following someone around after they asked "what is this?"
    ///     is interrupting, not helping.
    /// - Returns: whether Goo should watch the screen and continue on its own.
    /// - Parameters:
    ///   - modelAwaitsUser: the model said it has handed over something to do
    ///     and expects to see the result. This is decisive when present: the
    ///     model knows whether it is mid-task, and guessing from how the
    ///     question was phrased never will.
    ///   - answerHadTarget: whether the answer pointed at anything.
    ///   - userAskedForSteps: whether the phrasing asked to be walked through
    ///     something. Only consulted when the model said nothing either way.
    public mutating func shouldFollowUp(
        modelAwaitsUser: Bool, answerHadTarget: Bool, userAskedForSteps: Bool
    ) -> Bool {
        if modelAwaitsUser {
            silentAnswers = 0
            handedOver = remaining > 0
            return remaining > 0
        }
        // No signal from the model, which is most of a long session: the tag is
        // one line in a system prompt that recedes as the conversation grows.
        //
        // An answer that pointed at something has handed over an action.
        // "Click Albums" is not a statement, it is a thing to go and do, and
        // the moment after they do it is exactly when Goo should be looking.
        // Requiring the question to *also* be phrased as a request for steps is
        // what stopped Goo following "I was able to do that, I wanna click on
        // all artists" — mid-task by any reading, matching no phrase.
        if answerHadTarget {
            silentAnswers = 0
            handedOver = remaining > 0
            return remaining > 0
        }

        // Nothing to point at, and nothing was asked for: an answer is an
        // answer, and hanging around afterwards is interrupting.
        guard userAskedForSteps else {
            remaining = 0
            handedOver = false
            return false
        }

        // Mid-lesson, an answer with no marker is ordinary rather than final.
        // A video editor is the case that matters: its timeline is a canvas, so
        // "drag the clip down onto track two" has nothing to point at even
        // though the user has plenty to do. Ending there would abandon them in
        // the one application this is most useful in.
        //
        // Two running is different. That is what the end of a task looks like —
        // "that's it, you're all set" — followed by a look at the screen that
        // finds nothing left to say. One spare follow-up is a cheap price for
        // not cutting a lesson off in the middle.
        silentAnswers += 1
        if silentAnswers >= 2 {
            remaining = 0
            handedOver = false
            return false
        }
        handedOver = remaining > 0
        return remaining > 0
    }

    /// Records where an answer pointed.
    ///
    /// Pointing at the same control twice running means the screen moved but
    /// the task did not — a scroll, a notification, a stray click. Saying the
    /// same thing a third time is worse than saying nothing.
    public mutating func noteTarget(_ target: Mark?) {
        defer { lastTarget = target }
        guard let target, let previous = lastTarget else {
            repeats = 0
            return
        }
        let sameSpot = abs(target.x - previous.x) < 24 && abs(target.y - previous.y) < 24
        let sameName = target.label.caseInsensitiveCompare(previous.label) == .orderedSame
        if sameSpot || sameName {
            repeats += 1
            // Two in a row can be legitimate — an editor has the user return to
            // the same control repeatedly. Three means nothing is moving.
            if repeats >= 3 { remaining = 0 }
        } else {
            repeats = 0
        }
    }

    /// Call when a follow-up has actually been sent.
    public mutating func spendFollowUp() {
        remaining = max(0, remaining - 1)
    }

    /// A new question from the user restores the budget.
    public mutating func reset() {
        remaining = budget
        lastTarget = nil
        repeats = 0
        silentAnswers = 0
        // The budget comes back; following does not. A new question is the
        // user taking the floor, not Goo already waiting on something.
        handedOver = false
    }

    /// Call when the user takes over, or the conversation is cleared.
    public mutating func stop() {
        remaining = 0
        handedOver = false
    }

    /// Whether Goo is following along *now* — something was handed over and
    /// there is budget left to see it through. Not "could it follow if asked".
    public var isFollowing: Bool { handedOver && remaining > 0 }
}
