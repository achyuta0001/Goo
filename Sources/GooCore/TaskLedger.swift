import Foundation

/// What the user set out to do, and what Goo has already told them to do.
///
/// Each turn is a photograph and a question, and the model is left to work out
/// from the picture alone where in a task it is. That works for one step and
/// falls apart over several: three screens into opening an application and
/// making a note, "look at this and say the next step" has lost both the
/// destination and the road travelled, so Goo repeats a step the user has done
/// or jumps to one they have not reached.
///
/// The ledger is the missing half. It costs a few lines in the prompt and it
/// is the difference between an assistant answering questions about a screen
/// and one following a task through.
public struct TaskLedger: Equatable {
    /// What the user asked for, in their words.
    public private(set) var goal: String?
    /// What Goo has already handed them, oldest first.
    public private(set) var done: [String] = []

    /// How many steps to carry. Enough to see the shape of what has happened,
    /// few enough that a long lesson does not crowd out the screen it is about.
    ///
    /// Six was too few for the case this exists for. Being taught an
    /// application runs to a dozen steps before anything is finished, and the
    /// ledger is the only memory that survives the session being recycled — so
    /// at six, the middle of a lesson had already fallen off the front of what
    /// Goo could remember about it.
    private let depth: Int

    public init(depth: Int = 12) {
        self.depth = depth
    }

    /// Starts a task. A new question replaces the old one entirely — the user
    /// having moved on is the single most common reason for a new question.
    public mutating func begin(goal: String) {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        self.goal = trimmed.isEmpty ? nil : trimmed
        done = []
    }

    /// Records a step as delivered.
    ///
    /// - Parameters:
    ///   - spoken: what Goo said to do.
    ///   - target: the control it pointed at, when it pointed at one. Named
    ///     because "click it" and "click Export" are the same sentence to a
    ///     model reading its own history back.
    public mutating func record(spoken: String, target: String? = nil) {
        let trimmed = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let entry = target.map { "\(trimmed) [pointed at: \($0)]" } ?? trimmed
        // The model sometimes restates a step it has already given. Recording
        // it twice would then make the list argue with itself about progress.
        guard entry != done.last else { return }
        done.append(entry)
        if done.count > depth { done.removeFirst(done.count - depth) }
    }

    /// Records something the user said in the middle of a task.
    ///
    /// Interrupting is not starting again. "Wait, which one is the export
    /// button?" is part of exporting, and treating it as a new task throws away
    /// the goal and every step given so far — so Goo answers the question and
    /// then has no idea what they were doing.
    public mutating func aside(_ question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard goal != nil, !trimmed.isEmpty else { return }
        record(spoken: "(they interrupted to ask: \(trimmed))")
    }

    public mutating func clear() {
        goal = nil
        done = []
    }

    /// The ledger as the model should read it, or nil when there is no task.
    public var briefing: String? {
        guard let goal else { return nil }
        var lines = ["THE TASK THEY ASKED FOR: \(goal)"]
        if done.isEmpty {
            lines.append("NOTHING DONE YET: this is the first step.")
        } else {
            lines.append("STEPS YOU HAVE ALREADY GIVEN, oldest first — "
                + "do not repeat these, carry on from the last one:")
            for (index, step) in done.enumerated() {
                lines.append("  \(index + 1). \(step)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
