import Foundation

/// What Goo needs from whatever is answering.
///
/// Everything above this line — the guidance loop, the ledger, the marker
/// protocol, the walkthroughs — is about screens and tasks, not about who is
/// doing the thinking. Naming that boundary is what makes "run it against a
/// model on my own machine" a setting rather than a rewrite.
///
/// The interface is deliberately small, and deliberately event-driven rather
/// than request-and-wait: the first word arriving early is most of what makes
/// Goo feel like it is listening, and a call that returns a finished answer
/// throws that away.
public protocol AssistantBackend: AnyObject {
    /// Deltas, and the end of a turn. The same events whoever is answering.
    var onEvent: ((ClaudeEvent) -> Void)? { get set }

    var isRunning: Bool { get }

    /// Brings the backend up, if it needs bringing up. A warm process has to be
    /// started; an HTTP endpoint is always there, and says so.
    @discardableResult
    func start() -> Bool

    /// Turns since the conversation started.
    var turnsTaken: Int { get }

    /// Which model context the backend is holding right now: the memory the
    /// model can still read back, which dies with the process holding it.
    ///
    /// Not `Turn.conversationID`, which is the user's thread of talk. That one
    /// is written into the transcript and survives a crash, a recycle and a
    /// quit — holding the hotkey again continues it, and only an explicit
    /// reset starts another. This one is replaced whenever the model's memory
    /// is: a recycle, a crash, a process respawned lazily inside `send`, and
    /// never otherwise. So one conversation routinely spans several contexts,
    /// which is exactly the case the two names have to be able to describe
    /// separately.
    ///
    /// Goo leans on the context being a place things can be left: the menu
    /// list is written out once and referred back to afterwards. "Referred
    /// back to" needs an answer to "in which context", because the
    /// alternative is pointing at text that has been thrown away, and nothing
    /// downstream can tell that from text the model simply ignored.
    var contextID: UUID { get }

    /// Whether everything said in the context is still there to be read.
    ///
    /// A warm process keeps the whole thing; a backend replaying a bounded
    /// window of history does not, and the oldest turns fall off the back of
    /// it silently. Which makes this a fact about the conversation in the same
    /// way `sendCancelsOutstandingTurn` is: something sent thirty turns ago
    /// can be referred back to on one and cannot on the other, and the cost of
    /// guessing wrong is a briefing that points at text nobody can see.
    var keepsWholeConversation: Bool { get }

    /// Whether the conversation has grown long enough to be worth replacing.
    var isWorthRecycling: Bool { get }

    @discardableResult
    func send(text: String, screenshot: Data?) -> Bool

    /// Whether asking again replaces the question still being worked on,
    /// instead of queueing behind it — so a turn that was outstanding when the
    /// next one went out will never come back with a result of its own.
    ///
    /// Goo has no other way to tell two answers apart. A result carries no
    /// turn id, so the only identity available is order: ask twice, hear back
    /// twice, in the order asked. A warm process reading one stdin and writing
    /// one stdout gives exactly that, and the interruption handling leans on
    /// it — the answer being talked over keeps streaming while the user's own
    /// words go out behind it, and which of the two results must be swallowed
    /// depends entirely on which is which.
    ///
    /// A backend that answers one question at a time cannot offer that, and
    /// saying so here is what lets Goo stop waiting for answers that are never
    /// coming. It is not a deficiency to be worked around silently: it is a
    /// fact about the conversation, and the cost of not knowing it is every
    /// later answer being read against the wrong question.
    var sendCancelsOutstandingTurn: Bool { get }

    func stop()

    /// Starts the conversation again, keeping the process warm where there is
    /// one.
    @discardableResult
    func recycle() -> Bool
}
