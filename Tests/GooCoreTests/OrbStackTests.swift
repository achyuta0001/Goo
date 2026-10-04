import XCTest
@testable import GooCore

/// Which orb sits where.
///
/// The plan for one orb per agent decided this in prose — "an explicit array
/// of run ids, appended on start and filtered on finish" — and prose is where
/// the ordering bugs live: a restack that reverses, an orb added twice, a slot
/// that shifts under an agent that did nothing. It is a type with tests for
/// that reason, and because `AppDelegate` is not a target anything can test.
final class OrbStackTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()
    private let third = UUID()

    func testAnEmptyStackHasNothingInIt() {
        let stack = OrbStack()
        XCTAssertTrue(stack.isEmpty)
        XCTAssertEqual(stack.count, 0)
        XCTAssertNil(stack.index(of: first))
    }

    func testOrbsKeepTheOrderTheyStartedIn() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        stack.add(third)
        XCTAssertEqual(stack.conversations, [first, second, third])
        XCTAssertEqual(stack.index(of: first), 0)
        XCTAssertEqual(stack.index(of: third), 2)
        XCTAssertEqual(stack.count, 3)
    }

    /// A follow-up on a conversation already showing. The whole reason the
    /// stack is keyed by conversation: it needs no orb of its own, and the orb
    /// it has must not move.
    func testAConversationAlreadyUpIsNotAddedTwiceAndDoesNotMove() {
        var stack = OrbStack()
        XCTAssertTrue(stack.add(first))
        XCTAssertTrue(stack.add(second))
        XCTAssertFalse(stack.add(first), "a follow-up does not need a second orb")
        XCTAssertEqual(stack.conversations, [first, second])
        XCTAssertEqual(stack.index(of: first), 0, "and it keeps the slot it had")
    }

    /// The restack that the centring makes necessary: `OrbDock.place` centres
    /// the stack as a whole, so everything left over moves when one leaves.
    /// What must not change is which orb is above which.
    func testRemovingOneClosesTheGapAndKeepsTheRestInOrder() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        stack.add(third)
        stack.remove(second)
        XCTAssertEqual(stack.conversations, [first, third])
        XCTAssertEqual(stack.index(of: first), 0)
        XCTAssertEqual(stack.index(of: third), 1, "the survivor below moves up one slot")
        XCTAssertNil(stack.index(of: second))
    }

    func testRemovingTheTopLeavesTheRestBelowItInOrder() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        stack.add(third)
        stack.remove(first)
        XCTAssertEqual(stack.conversations, [second, third])
    }

    /// A conversation that ends twice, or one cancelled before its orb went
    /// up. Nothing to do is not the same as something wrong.
    func testRemovingOneThatWasNeverThereChangesNothing() {
        var stack = OrbStack()
        stack.add(first)
        stack.remove(second)
        stack.remove(second)
        XCTAssertEqual(stack.conversations, [first])
    }

    func testEmptyingItLeavesItEmptyRatherThanHoldingASlotOpen() {
        var stack = OrbStack()
        stack.add(first)
        stack.remove(first)
        XCTAssertTrue(stack.isEmpty)
        XCTAssertEqual(stack.count, 0)
        // And a conversation that comes back gets the top slot again rather
        // than the one it used to have.
        stack.add(first)
        XCTAssertEqual(stack.index(of: first), 0)
    }

    /// Two agents finishing in the order they started, and in the other
    /// order. The second is the one that used to be impossible to reason
    /// about: one shared orb was taken down by whichever run ended first.
    func testInterleavedStartsAndFinishesStayConsistent() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        stack.remove(first)
        XCTAssertEqual(stack.conversations, [second])
        stack.add(third)
        XCTAssertEqual(stack.conversations, [second, third])
        stack.remove(third)
        XCTAssertEqual(stack.conversations, [second])
        stack.remove(second)
        XCTAssertTrue(stack.isEmpty)
    }

    // MARK: - The cap on finished orbs

    /// Six finished answers waiting is the cap, not the overflow. The number
    /// is a judgement and lives with its caller; what is asserted here is that
    /// the boundary is the seventh and not the sixth.
    func testUpToTheCapNothingIsDropped() {
        var stack = OrbStack()
        let done = (0..<6).map { _ in UUID() }
        done.forEach { stack.add($0) }
        XCTAssertEqual(stack.finishedBeyond(cap: 6, finished: Set(done)), [])
    }

    func testTheSeventhFinishedRunDropsTheOldestOne() {
        var stack = OrbStack()
        let done = (0..<7).map { _ in UUID() }
        done.forEach { stack.add($0) }
        XCTAssertEqual(stack.finishedBeyond(cap: 6, finished: Set(done)), [done[0]])
    }

    /// Oldest first, and as many as it takes: a stack that somehow got well
    /// past the cap comes back to it in one call rather than one orb per run
    /// that happens to finish after it.
    func testEverythingPastTheCapComesBackOldestFirst() {
        var stack = OrbStack()
        let done = (0..<9).map { _ in UUID() }
        done.forEach { stack.add($0) }
        XCTAssertEqual(
            stack.finishedBeyond(cap: 6, finished: Set(done)), [done[0], done[1], done[2]])
    }

    /// `finishedBeyond` only ever sees `finished`, and trusts it completely —
    /// this asserts that trust, not anything about running. A running agent
    /// is why a caller would leave one out (its orb is the one thing on
    /// screen saying it is at work, so dropping it would undo that), but what
    /// is asserted here is narrower: seven orbs, six of them named in
    /// `finished`, is nothing to drop, and the one left out sitting among the
    /// oldest does not save the finished one behind it.
    func testAConversationLeftOutOfFinishedIsNeitherCountedNorReturned() {
        var stack = OrbStack()
        let running = UUID()
        let done = (0..<6).map { _ in UUID() }
        stack.add(done[0])
        stack.add(running)
        done.dropFirst().forEach { stack.add($0) }
        XCTAssertEqual(stack.finishedBeyond(cap: 6, finished: Set(done)), [])

        let seventh = UUID()
        stack.add(seventh)
        XCTAssertEqual(
            stack.finishedBeyond(cap: 6, finished: Set(done + [seventh])), [done[0]])
    }

    /// The stack is what knows the order, so a conversation it has never seen
    /// is not something to drop from it however finished it is.
    func testSomethingNotInTheStackIsNotDropped() {
        var stack = OrbStack()
        stack.add(first)
        XCTAssertEqual(stack.finishedBeyond(cap: 0, finished: [first, second]), [first])
    }

    // MARK: - Slots per display

    /// One display, the arithmetic a stack has always had: index and count
    /// over the whole stack.
    func testOnOneDisplayEveryOrbCountsTheWholeStack() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        stack.add(third)
        let slots = stack.slots { _ in "laptop" }
        XCTAssertEqual(slots[first], OrbStack.Slot(index: 0, count: 3))
        XCTAssertEqual(slots[second], OrbStack.Slot(index: 1, count: 3))
        XCTAssertEqual(slots[third], OrbStack.Slot(index: 2, count: 3))
    }

    /// The case this was written for: one orb on the external, a new one on the
    /// laptop. Each is alone on its display and must be placed as a stack of
    /// one — not as slot 0 and slot 1 of a stack of two that no display shows.
    func testAnOrbAloneOnItsDisplayIsAStackOfOne() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        let display = [first: "external", second: "laptop"]
        let slots = stack.slots { display[$0]! }
        XCTAssertEqual(slots[first], OrbStack.Slot(index: 0, count: 1))
        XCTAssertEqual(slots[second], OrbStack.Slot(index: 0, count: 1))
    }

    /// Dragging the middle of three to another display must close the gap it
    /// left: the two that stayed are slots 0 and 1 of two, not 0 and 2 of
    /// three.
    func testTheOrbsLeftBehindCloseTheGap() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        stack.add(third)
        let display = [first: "laptop", second: "external", third: "laptop"]
        let slots = stack.slots { display[$0]! }
        XCTAssertEqual(slots[first], OrbStack.Slot(index: 0, count: 2))
        XCTAssertEqual(slots[third], OrbStack.Slot(index: 1, count: 2))
        XCTAssertEqual(slots[second], OrbStack.Slot(index: 0, count: 1))
    }

    /// Within a display, start order still decides who is on top — the rule
    /// the whole type exists for.
    func testWithinADisplayStartOrderStillDecides() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        stack.add(third)
        let display = [first: "external", second: "laptop", third: "external"]
        let slots = stack.slots { display[$0]! }
        XCTAssertLessThan(slots[first]!.index, slots[third]!.index)
    }

    /// An orb whose display cannot be named is still placed — grouped with the
    /// others nobody could name rather than dropped from the answer.
    func testAnOrbWithNoNamedDisplayIsStillPlaced() {
        var stack = OrbStack()
        stack.add(first)
        stack.add(second)
        let display: [UUID: String?] = [first: nil, second: "laptop"]
        let slots = stack.slots { display[$0]! }
        XCTAssertEqual(slots[first], OrbStack.Slot(index: 0, count: 1))
        XCTAssertEqual(slots[second], OrbStack.Slot(index: 0, count: 1))
    }
}
