import Foundation

/// One question and its answer.
extension Turn {
    /// What a turn Goo sends itself when the screen changes is recorded as
    /// having heard, in place of anything the user said.
    public static let screenChangedHeard = "— screen changed —"

    /// A follow-up Goo sent itself when the screen changed, which got no
    /// answer and pointed at nothing: nobody said it and nobody heard
    /// anything back, so the conversation list has nothing to show for it.
    public var isSilentFollowUp: Bool {
        heard == Self.screenChangedHeard && answer.isEmpty && points.isEmpty
    }
}

public struct Turn: Codable, Identifiable, Equatable {
    public var id: UUID
    /// Which continuous conversation this turn belongs to — the user's thread
    /// of talk. Holding the hotkey again continues the same one; only an
    /// explicit reset starts another. It is written down here, so it survives
    /// a crash, a quit and any number of model contexts.
    ///
    /// Not `AssistantBackend.contextID`, which is the model's memory: that
    /// dies with the process holding it and is replaced by a recycle or a
    /// respawn, so one conversation routinely spans several of them. The two
    /// answer different questions — "is this the same talk" against "can the
    /// model still read what we said" — and only the second can be used to
    /// decide whether something sent earlier is worth referring back to.
    /// Optional so transcripts written before conversations existed still load.
    public var conversationID: UUID?
    public var askedAt: Date
    public var heard: String
    public var answer: String
    public var appName: String
    public var windowTitle: String?
    /// Seconds from sending the turn to the first word coming back.
    public var firstTokenSeconds: Double?
    public var totalSeconds: Double?
    public var points: [Mark]
    /// File name of the thumbnail inside the support directory.
    public var screenshotFile: String?

    /// Whether the model ended the answer with <next>, and whether Goo went on
    /// watching the screen afterwards.
    ///
    /// Recorded because a follow-up that never happens leaves no trace at all:
    /// the transcript looks the same whether the model dropped the tag or Goo
    /// declined to act on it, which made a continuity bug take a session of
    /// reading to place. Optional so older transcripts still load.
    public var awaitedUser: Bool?
    public var keptWatching: Bool?

    /// What the turn cost, as the model reported it.
    ///
    /// Optional three times over: transcripts written before this existed
    /// have none, a backend that reports no usage records none rather than a
    /// misleading zero, and a turn that failed before it was answered never
    /// gets one at all.
    public var usage: TurnCost?

    /// What was sent to earn it: the size of the composed text in bytes, and
    /// the two lists inside it that grow with the screen. A token count with
    /// nothing beside it can be read but not acted on — these are what say
    /// which part of the turn to go after.
    public var contextBytes: Int?
    public var elementCount: Int?
    public var menuCount: Int?

    /// Whether a screenshot went up with this turn.
    ///
    /// Recorded because the rule that decides it is a judgement about
    /// language, and the only way to know whether it judges well is to count
    /// how often it fires and read back the questions it fired on.
    public var screenshotSent: Bool?

    /// Private apps whose windows were cut out of this turn's picture. See
    /// `PrivateApps`. Nil when none were on screen.
    public var privateAppsHidden: [String]?

    /// What the language rule alone made of the question, before the guards.
    ///
    /// `screenshotSent` is the outcome, and the outcome is the rule OR four
    /// guards — mid-walkthrough, following along, watching the screen, a
    /// marker still on the last thing shown. With no turn on record ever
    /// withholding a picture, those are indistinguishable in the log: whether
    /// the rule is too timid or a guard is forcing every turn had to be
    /// answered by replaying the predicate over the transcript by hand.
    /// Recording both makes the next round of that question a query.
    public var screenshotWanted: Bool?

    /// The picture that went up, in pixels and in bytes. Nil when none did.
    ///
    /// The per-picture cost was quoted from memory for a week because nothing
    /// here recorded it. The size is what the model bills — roughly width
    /// times height over 750 — so this is the number a resize is judged on.
    public var pictureWidth: Int?
    public var pictureHeight: Int?
    public var pictureBytes: Int?

    /// Whether this turn wrote the menu list out, or pointed back at a copy
    /// sent earlier in the same conversation.
    ///
    /// The list is the largest repeating block in the text and is now sent
    /// once per conversation per application. Whether that is worth its state
    /// is a ratio — turns that had menus against turns that had to list them
    /// — and `menuCount` alone cannot tell them apart: a turn with ninety
    /// menus reads identically whether it spelled them out or named them.
    /// Nil for a turn recorded before this existed, and for one whose screen
    /// had no menus at all.
    public var menusListed: Bool?

    /// What became of an agent request this turn: `started-explicit` for one
    /// that routed on the trigger and started at once, `offered-likely` for
    /// one Goo asked about, `accepted` for the yes that started a run.
    /// Older turns may say `offered-explicit`, from when the trigger was read
    /// back too. Nil for every turn that named no agent at all.
    ///
    /// Not decoration. The screenshot rule sat dead for two hundred turns
    /// because only the outcome was ever written down and never the judgement
    /// behind it, and the number this design will be judged on is how often
    /// `.likely` is offered against how often an offer is taken. Neither is
    /// visible unless it is recorded.
    public var agentRequest: String?

    /// What Goo did by itself, for a turn it answered with an instant command
    /// rather than the model: "scrolled down 3 notches", "next tab (⌃Tab)".
    /// Nil for every other turn. See `InstantCommand`.
    public var instantCommand: String?

    /// Why this turn's picture went up, or `reuse` when it did not because the
    /// model already had it. A `FrameGate.Verdict`. Nil when no picture was
    /// taken, and for turns recorded before the gate existed — which is what
    /// keeps `screenshotSent == false` meaning what it meant before for them.
    public var pictureGate: String?

    public init(
        id: UUID = UUID(), conversationID: UUID? = nil,
        askedAt: Date = Date(), heard: String, answer: String = "",
        appName: String, windowTitle: String? = nil, firstTokenSeconds: Double? = nil,
        totalSeconds: Double? = nil, points: [Mark] = [], screenshotFile: String? = nil,
        awaitedUser: Bool? = nil, keptWatching: Bool? = nil,
        usage: TurnCost? = nil, contextBytes: Int? = nil,
        elementCount: Int? = nil, menuCount: Int? = nil,
        screenshotSent: Bool? = nil
    ) {
        self.id = id
        self.conversationID = conversationID
        self.askedAt = askedAt
        self.heard = heard
        self.answer = answer
        self.appName = appName
        self.windowTitle = windowTitle
        self.firstTokenSeconds = firstTokenSeconds
        self.totalSeconds = totalSeconds
        self.points = points
        self.screenshotFile = screenshotFile
        self.awaitedUser = awaitedUser
        self.keptWatching = keptWatching
        self.usage = usage
        self.contextBytes = contextBytes
        self.elementCount = elementCount
        self.menuCount = menuCount
        self.screenshotSent = screenshotSent
    }
}

/// One background agent run.
public struct AgentRecord: Codable, Identifiable, Equatable {
    public var id: UUID
    public var task: String
    public var folder: String
    public var startedAt: Date
    public var finishedAt: Date?
    public var output: String
    public var failed: Bool

    /// What the run was last seen doing — the tool it reached for, and how
    /// many steps it has taken. A run takes minutes and used to say nothing
    /// between "On it" and its answer.
    public var activity: String?

    /// How it ended, in the runner's own words.
    ///
    /// `failed` is a verdict and this is what produced it. They are not the
    /// same fact: a run refused a tool that then finished the job another way
    /// is `failed=false`, which is correct and which throws away the most
    /// interesting thing about it. Nil for runs recorded before this existed
    /// and for one still going.
    public var ending: String?

    /// The CLI conversation this run belongs to, so it can be continued.
    ///
    /// Optional because runs recorded before continuable agents existed have
    /// none, and a run that was cancelled before it finished has a session id
    /// that `--resume` will refuse: the CLI persists nothing for a run it
    /// never completed.
    public var sessionID: UUID?

    /// `--allowedTools` rules that would let what this run was refused
    /// through, for "Allow and retry". Nil when nothing can be allowed.
    public var allowRules: [String]?

    public init(
        id: UUID = UUID(), task: String, folder: String, startedAt: Date = Date(),
        finishedAt: Date? = nil, output: String = "", failed: Bool = false,
        activity: String? = nil, ending: String? = nil
    ) {
        self.id = id
        self.task = task
        self.folder = folder
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.output = output
        self.failed = failed
        self.activity = activity
        self.ending = ending
    }

    public var isRunning: Bool { finishedAt == nil }

    public var duration: TimeInterval {
        (finishedAt ?? Date()).timeIntervalSince(startedAt)
    }
}

/// What the dashboard reads, and what survives a restart.
///
/// Kept deliberately small: the newest few hundred turns, written whole on each
/// change. An assistant that has to manage a database to remember what it said
/// five minutes ago is the wrong shape.
public final class SessionLog {
    public private(set) var turns: [Turn] = []
    public private(set) var agentRuns: [AgentRecord] = []

    /// The conversation new turns join. Every hold of the hotkey continues it;
    /// it only changes when the user asks for a fresh one.
    public private(set) var currentConversation = UUID()

    /// Fires on the main queue whenever anything changes.
    public var onChange: (() -> Void)?

    private let fileURL: URL?
    private let turnLimit: Int

    public init(fileURL: URL?, turnLimit: Int = 200) {
        self.fileURL = fileURL
        self.turnLimit = turnLimit
        load()
    }

    // MARK: - Turns

    /// Begins a fresh conversation. The next turn starts a new group, and the
    /// caller is expected to restart the underlying Claude session so the model
    /// forgets too.
    public func startNewConversation() {
        currentConversation = UUID()
        changed()
    }

    /// Deletes what was said: every turn, and every agent run that has
    /// finished. A run still working stays — its orb is on screen and its
    /// answer needs somewhere to land. Starts a new conversation, so nothing
    /// said afterwards joins a group that no longer exists.
    ///
    /// Decided 2026-09-26: the owner asked for a delete control. See
    /// `Retention` for why there had not been one.
    public func forgetHistory() {
        turns = []
        agentRuns = agentRuns.filter(\.isRunning)
        currentConversation = UUID()
        changed()
    }

    /// Deletes whole conversations, one or many, from the dashboard.
    ///
    /// - Returns: the pictures the deleted turns took, for the caller to
    ///   remove from disk, and whether the current conversation was among
    ///   them — in which case a new one is started here, and the caller
    ///   restarts the session so the model forgets it too.
    @discardableResult
    public func deleteConversations(
        _ ids: Set<UUID>
    ) -> (screenshots: [String], deletedCurrent: Bool) {
        func group(_ turn: Turn) -> UUID { turn.conversationID ?? Self.legacyConversation }
        let doomed = turns.filter { ids.contains(group($0)) }
        guard !doomed.isEmpty else { return ([], false) }
        turns.removeAll { ids.contains(group($0)) }
        let deletedCurrent = ids.contains(currentConversation)
        if deletedCurrent { currentConversation = UUID() }
        changed()
        return (doomed.compactMap(\.screenshotFile), deletedCurrent)
    }

    /// Deletes agent runs from the list. A run still going is kept: its orb
    /// is on screen and its answer needs somewhere to land.
    public func deleteAgentRuns(_ ids: Set<UUID>) {
        let before = agentRuns.count
        agentRuns.removeAll { ids.contains($0.id) && !$0.isRunning }
        if agentRuns.count != before { changed() }
    }

    /// Turns split into conversations, newest conversation first, and newest
    /// turn first inside each. Follow-ups Goo sent itself that came to
    /// nothing are left out; see `Turn.isSilentFollowUp`.
    public func conversations() -> [(id: UUID, turns: [Turn])] {
        var order: [UUID] = []
        var grouped: [UUID: [Turn]] = [:]
        for turn in turns where !turn.isSilentFollowUp {
            let key = turn.conversationID ?? Self.legacyConversation
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(turn)
        }
        return order.map { (id: $0, turns: grouped[$0] ?? []) }
    }

    /// Turns recorded before conversations existed all belong together.
    public static let legacyConversation = UUID(
        uuidString: "00000000-0000-0000-0000-000000000000")!

    @discardableResult
    public func startTurn(heard: String, appName: String, windowTitle: String?) -> UUID {
        let turn = Turn(
            conversationID: currentConversation,
            heard: heard, appName: appName, windowTitle: windowTitle)
        turns.insert(turn, at: 0)
        if turns.count > turnLimit {
            turns.removeLast(turns.count - turnLimit)
        }
        changed()
        return turn.id
    }

    public func update(_ id: UUID, _ mutate: (inout Turn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        mutate(&turns[index])
        changed()
    }

    public var latestTurn: Turn? { turns.first }

    /// Screenshot file names no longer referenced by a kept turn.
    public func orphanedScreenshots(keepingNewest count: Int) -> [String] {
        let keep = Set(turns.prefix(count).compactMap(\.screenshotFile))
        let all = Set(turns.compactMap(\.screenshotFile))
        return Array(all.subtracting(keep))
    }

    // MARK: - Agent runs

    @discardableResult
    public func startAgentRun(task: String, folder: String, sessionID: UUID? = nil) -> UUID {
        var record = AgentRecord(task: task, folder: folder)
        record.sessionID = sessionID
        agentRuns.insert(record, at: 0)
        changed()
        return record.id
    }

    public func finishAgentRun(
        _ id: UUID, output: String, failed: Bool, ending: String? = nil,
        allowRules: [String]? = nil
    ) {
        guard let index = agentRuns.firstIndex(where: { $0.id == id }) else { return }
        agentRuns[index].finishedAt = Date()
        agentRuns[index].output = output
        agentRuns[index].failed = failed
        agentRuns[index].ending = ending
        agentRuns[index].allowRules = allowRules
        // Cleared with the result: a finished run showing what it was doing
        // four minutes ago reads as one still doing it.
        agentRuns[index].activity = nil
        changed()
    }

    public func update(agentRun id: UUID, _ change: (inout AgentRecord) -> Void) {
        guard let index = agentRuns.firstIndex(where: { $0.id == id }) else { return }
        change(&agentRuns[index])
        changed()
    }

    public var runningAgentCount: Int {
        agentRuns.filter(\.isRunning).count
    }

    // MARK: - Statistics

    /// Median time to first token over recent turns, which is the number that
    /// actually describes how responsive Goo feels.
    public var medianFirstToken: Double? {
        let samples = turns.prefix(40).compactMap(\.firstTokenSeconds).sorted()
        guard !samples.isEmpty else { return nil }
        return samples[samples.count / 2]
    }

    // MARK: - Persistence

    private func changed() {
        scheduleSave()
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
    }

    /// Writes the transcript, but not on every change.
    ///
    /// A turn is updated once per sentence as Goo speaks, and each update was
    /// serialising the whole hundred-turn log and writing it atomically — a
    /// temporary file, an fsync and a rename — on the main thread, during the
    /// one moment of the whole cycle where a stall is audible. A four-sentence
    /// answer paid for it four times.
    ///
    /// Coalescing gives one write per burst instead. Nothing is at risk in the
    /// gap: the transcript is a record, not state anything is read back from,
    /// and a quit flushes it.
    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Writes anything outstanding at once. For quitting.
    public func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        save()
    }

    private struct Snapshot: Codable {
        var turns: [Turn]
        var agentRuns: [AgentRecord]
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else { return }
        turns = snapshot.turns
        // A run still marked in-flight is a leftover from a previous launch.
        agentRuns = snapshot.agentRuns.map { record in
            var record = record
            if record.isRunning {
                record.finishedAt = record.startedAt
                record.failed = true
                record.output = "Interrupted when Goo quit."
            }
            return record
        }
    }

    private var pendingSave: DispatchWorkItem?

    private func save() {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        guard let data = try? encoder.encode(
            Snapshot(turns: turns, agentRuns: Array(agentRuns.prefix(100))))
        else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
