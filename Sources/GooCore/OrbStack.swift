import Foundation

/// Which agent orb sits where, in the order the runs started.
///
/// The dictionary that holds the orbs cannot answer this. A Swift
/// `Dictionary` has no defined iteration order, so restacking by iterating one
/// would let orbs jump between slots on every change — and an orb that moves
/// because a *different* agent finished is an orb you have to read again to
/// find out whose it is. Start order is the order the user watched them
/// appear in, so it is the order they keep.
///
/// **Keyed by conversation, not by run.** The agent runner starts a queued
/// follow-up as a new run, with a new id and the same `sessionID`. Keyed by
/// run id, a follow-up would take one orb down and put a different one up for
/// the same agent carrying on — the flicker the deferred hide was written to
/// prevent, moved somewhere deferring cannot reach it, because the two ids
/// really are different. One conversation is one agent for as long as it is
/// answering, and `continueRun` already holds a second run on a busy
/// conversation rather than starting it, so there is at most one run in flight
/// per orb.
///
/// Nothing here knows about visibility. Which orbs exist is the count of
/// conversations in flight and never a property of one run — an orb was once
/// guarded on `!run.continuing` and a continuation ran with no orb at all.
public struct OrbStack {
    private var order: [UUID] = []

    public init() {}

    /// Puts a conversation at the bottom of the stack, or leaves it where it
    /// already is.
    ///
    /// - Returns: `true` when this is a conversation the stack had not seen,
    ///   and so one that needs an orb of its own; `false` when it is already
    ///   up, which is a follow-up on a conversation already showing and wants
    ///   the orb it has, in the slot it has.
    @discardableResult
    public mutating func add(_ conversation: UUID) -> Bool {
        guard !order.contains(conversation) else { return false }
        order.append(conversation)
        return true
    }

    /// Takes a conversation out, closing the gap.
    ///
    /// Silent about one that is not there. A run can end after its orb has
    /// gone — a cancelled agent, a second finish for a conversation already
    /// emptied — and that is not an error to report, it is nothing to do.
    public mutating func remove(_ conversation: UUID) {
        order.removeAll { $0 == conversation }
    }

    /// The conversations with an orb, the top of the stack first.
    public var conversations: [UUID] { order }

    /// How many orbs there are, which is what `OrbDock.place` centres the
    /// stack by.
    public var count: Int { order.count }

    public var isEmpty: Bool { order.isEmpty }

    /// Where this conversation's orb sits, from the top, or `nil` if it has
    /// none.
    public func index(of conversation: UUID) -> Int? {
        order.firstIndex(of: conversation)
    }

    /// The finished conversations past a cap, oldest first — the ones to drop.
    ///
    /// Nothing takes a finished orb off the screen but the user opening its
    /// panel and closing it again, and that is by design: the answer is no
    /// longer read aloud, so the orb is the only sign the run left. It does
    /// mean they accumulate while nobody is looking, and `OrbAnchor.origin`
    /// clamps a stack taller than its screen rather than scrolling it, so past
    /// roughly a screen's worth they overlap at the edge into a pile that
    /// cannot be read at all — which loses the very answers keeping them was
    /// for.
    ///
    /// Running conversations are excluded only because the caller's
    /// `finished` names the finished ones and this trusts that completely —
    /// `order.filter(finished.contains)` has no concept of running at all, so
    /// a conversation the caller put in `finished` by mistake would be
    /// counted and returned like any other. `finishedBeyond` being a pure
    /// question about order, asked of whatever set it is handed, is the
    /// right seam: the exclusion itself belongs at the call site, the same
    /// place "open panel" and "being dragged" are also excluded.
    ///
    /// Oldest first, in the order the runs started — the same order the stack
    /// keeps — because the oldest answer is the one most likely to have been
    /// read already or given up on, and it is the one furthest from the run
    /// the user is watching now.
    public func finishedBeyond(cap: Int, finished: Set<UUID>) -> [UUID] {
        let done = order.filter(finished.contains)
        guard done.count > cap else { return [] }
        return Array(done.prefix(done.count - cap))
    }

    /// Where an orb sits within the stack on its own display.
    public struct Slot: Equatable {
        public let index: Int
        public let count: Int

        public init(index: Int, count: Int) {
            self.index = index
            self.count = count
        }
    }

    /// Each conversation's slot, counted among the orbs on the same display.
    ///
    /// Not `index(of:)` and `count`. Those count the whole stack, which was
    /// right while every orb resolved to the pointer's screen: the stack and
    /// what one display showed were the same thing. Once each orb stayed on
    /// the screen it was already on, a stack could span two displays, and
    /// `OrbDock.place` centred each orb as a member of a stack no display
    /// shows — one orb on the external and one new one on the laptop were
    /// placed as slot 0 and slot 1 of two, each sitting most of an orb off its
    /// anchor, and the display a dragged orb left kept the gap it left.
    ///
    /// Start order still decides the order within a display, for the reason
    /// the type exists.
    ///
    /// - Parameter display: which display a conversation's orb is on. Any
    ///   `Hashable` names it; an optional one lets the orbs nobody could place
    ///   group together rather than drop out of the answer.
    public func slots<Display: Hashable>(on display: (UUID) -> Display) -> [UUID: Slot] {
        let named = order.map { ($0, display($0)) }
        var counts: [Display: Int] = [:]
        for (_, place) in named { counts[place, default: 0] += 1 }
        var seen: [Display: Int] = [:]
        var slots: [UUID: Slot] = [:]
        for (conversation, place) in named {
            let index = seen[place, default: 0]
            seen[place] = index + 1
            slots[conversation] = Slot(index: index, count: counts[place]!)
        }
        return slots
    }
}
