import Foundation

/// Which model context has already been given which application's menu list.
///
/// Keyed on the backend's `contextID` and not on `Turn.conversationID`: what
/// matters is whether the model can still read the earlier copy, and the
/// user's thread of talk outlives any number of contexts that could.
///
/// The list runs to ninety entries and does not change from turn to turn, so
/// it is written out once and referred back to afterwards. That only holds
/// while the earlier copy is still somewhere the model can read it, and there
/// are four separate ways for it not to be: a different application is in
/// front, the context has been replaced, the backend keeps only a window of
/// history, or there has never been a context at all.
///
/// One place, and a value rather than a flag on the app delegate, because the
/// failure is silent in both directions and asymmetric. A list repeated when
/// it did not need to be costs a few hundred bytes. A list *not* repeated when
/// the earlier copy has gone leaves the briefing saying "listed earlier in
/// this conversation" about text nobody can see — and a model that has never
/// been told the menus exist stops offering the shortcuts it offered a turn
/// ago, with nothing in the log to say why. So every doubt repeats the list.
public struct MenuMemory: Equatable, Sendable {
    private var app: String?
    private var contextID: UUID?

    public init() {}

    /// Whether this turn has to write the list out in full.
    ///
    /// `contextID` is nil when there is nothing holding a context — no
    /// backend yet, or a process that has died and will be respawned by the
    /// next send, bringing an empty one with it.
    ///
    /// Guidance repeats the list even when the earlier copy is readable: it is
    /// the one kind of answer that reaches for a menu item by name, and the
    /// certainty is worth more there than the saving.
    public func mustRepeat(
        app: String, contextID: UUID?,
        keepsWholeConversation: Bool, wantsGuidance: Bool
    ) -> Bool {
        guard keepsWholeConversation, !wantsGuidance, let contextID else { return true }
        return self.app != app || self.contextID != contextID
    }

    /// Records that the list has gone out — called once the text has actually
    /// reached the backend, not when it was composed. A send that fails
    /// replaces the process, so a list written into a briefing that never went
    /// anywhere is a list the next context has not seen.
    public mutating func sent(app: String, contextID: UUID) {
        self.app = app
        self.contextID = contextID
    }
}
