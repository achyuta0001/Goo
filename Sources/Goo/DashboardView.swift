import SwiftUI
import GooCore

/// The Goo window: the conversations and the agent runs themselves in the
/// sidebar, the one picked on the right.
///
/// The sidebar used to hold two category rows, Conversations and Agents,
/// which the owner found pointless (2026-09-27): a sidebar is for the things
/// you go back to. Now it lists them, grouped by day the way Messages does,
/// with the agent runs under their own heading. Settings live in their own
/// window (⌘,).
struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @State private var selection: Set<Item> = []
    @State private var query = ""
    @State private var selectedTurns: Set<Turn.ID> = []
    @State private var showInspector = false
    /// What the confirmation dialog will delete. One dialog for both kinds,
    /// because one selection can hold both.
    @State private var pendingConversations: Set<UUID> = []
    @State private var pendingRuns: Set<UUID> = []
    @State private var confirming = false
    private let startingSection: Section

    /// Which kind of thing the window opens on. Only `--dashboardshot` passes
    /// anything but the default: a harness cannot click a sidebar row.
    init(model: DashboardModel, startingAt section: Section = .conversation) {
        self.model = model
        self.startingSection = section
    }

    enum Section: String {
        case conversation, agents
        /// Settings ▸ Privacy, which is what the harness photographs.
        case privacy
    }

    /// A row in the sidebar.
    enum Item: Hashable {
        case conversation(UUID)
        case agent(UUID)
        case settings(SettingsPane)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 360)
        } detail: {
            detail
                .frame(minWidth: 320, minHeight: 320)
                // Only beside a conversation, and only when asked: an empty
                // "No Turn Selected" column was the first thing the window
                // showed.
                .inspector(isPresented: inspectorShown) {
                    TurnInspector(turn: inspectedTurn, screenshotURL: model.screenshotURL)
                        .inspectorColumnWidth(min: 240, ideal: 290, max: 380)
                }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.onNewConversation?()
                    if let current = model.currentConversationID {
                        selection = [.conversation(current)]
                    }
                } label: {
                    Label("New Conversation", systemImage: "square.and.pencil")
                }
                .keyboardShortcut("n")
                .help("New Conversation (⌘N)")

                Button {
                    showInspector.toggle()
                } label: {
                    Label("Details", systemImage: "info.circle")
                }
                .keyboardShortcut("i")
                .help("Show details for the selected turn (⌘I)")
                .disabled(shownConversation == nil)

                Button {
                    selection = [.settings(.general)]
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .keyboardShortcut(",")
                .help("Settings (⌘,)")
            }
        }
        .frame(minWidth: 480, minHeight: 360)
        .onAppear {
            selectDefault()
            takeRequestedPane()
        }
        // The window outlives its closing, so `onAppear` runs once. Each time
        // it comes back, and whenever the data lands after it, pick something
        // rather than show "Nothing Selected".
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            selectDefault()
        }
        .onChange(of: model.conversations.isEmpty) { _, _ in selectDefault() }
        .onChange(of: model.agentRuns.isEmpty) { _, _ in selectDefault() }
        .onChange(of: model.requestedSettingsPane) { _, _ in takeRequestedPane() }
        .onChange(of: selection) { _, _ in
            selectedTurns = []
            showInspector = false
        }
        .onChange(of: selectedTurns) { _, turns in
            if turns.count == 1 { showInspector = true }
        }
        .onChange(of: model.currentConversationID) { old, new in
            // A new conversation started — from the hotkey or ⌘N — while the
            // old current one was showing: follow it, the way Messages does.
            if let old, let new, selection == [.conversation(old)] {
                selection = [.conversation(new)]
            }
        }
        // Something shown was deleted, by any route. Keep what still exists.
        .onChange(of: model.conversations.map(\.id)) { _, _ in pruneSelection() }
        .onChange(of: model.agentRuns.map(\.id)) { _, _ in pruneSelection() }
        .confirmationDialog(deleteTitle, isPresented: $confirming) {
            Button("Delete", role: .destructive) {
                if !pendingConversations.isEmpty {
                    model.onDeleteConversations?(pendingConversations)
                }
                if !pendingRuns.isEmpty { model.onDeleteAgentRuns?(pendingRuns) }
                selection = []
            }
        } message: {
            Text(deleteMessage)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            if let goal = model.taskGoal {
                SwiftUI.Section(model.following ? "Following" : "Task") {
                    TaskSummary(goal: goal, steps: model.taskSteps, following: model.following)
                        .selectionDisabled()
                }
            }
            ForEach(days, id: \.day) { group in
                SwiftUI.Section(group.day.title) {
                    ForEach(group.conversations, id: \.id) { conversation in
                        ConversationRow(
                            turns: conversation.turns,
                            isCurrent: conversation.id == model.currentConversationID)
                            .tag(Item.conversation(conversation.id))
                            .contextMenu { conversationMenu(clicked: conversation.id) }
                    }
                }
            }
            // In the sidebar rather than a window of their own, the way the
            // owner expects to find them (2026-09-27).
            SwiftUI.Section("Settings") {
                ForEach(SettingsPane.allCases, id: \.self) { pane in
                    Label(pane.title, systemImage: pane.symbol)
                        .tag(Item.settings(pane))
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, placement: .sidebar, prompt: "Search")
        .onDeleteCommand(perform: deleteSelection)

    }

    /// Conversations that match the search, under their day. A conversation
    /// sits under the day of its latest turn: that is when it was last used.
    private var days: [(day: SidebarDay, conversations: [(id: UUID, turns: [Turn])])] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let matching = model.conversations.filter { group in
            needle.isEmpty || group.turns.contains {
                $0.heard.localizedCaseInsensitiveContains(needle)
                    || $0.answer.localizedCaseInsensitiveContains(needle)
                    || $0.appName.localizedCaseInsensitiveContains(needle)
            }
        }
        let now = Date()
        let grouped = Dictionary(grouping: matching) { group in
            SidebarDay.of(group.turns.map(\.askedAt).max() ?? now, now: now)
        }
        return grouped.keys.sorted().map { (day: $0, conversations: grouped[$0] ?? []) }
    }

    private var shownRuns: [AgentRecord] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return model.agentRuns }
        return model.agentRuns.filter {
            $0.task.localizedCaseInsensitiveContains(needle)
                || $0.output.localizedCaseInsensitiveContains(needle)
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let conversation = shownConversation {
            ConversationDetail(
                turns: conversation.turns, screenshotURL: model.screenshotURL,
                selection: $selectedTurns)
        } else if let run = shownRun {
            runDetail(run)
        } else if case .settings(let pane) = single {
            SettingsPaneView(pane: pane, model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.conversations.isEmpty && model.agentRuns.isEmpty {
            ContentUnavailableView {
                Label("Nothing yet", systemImage: "waveform")
            } description: {
                Text("Hold \(model.talkChord.symbols) anywhere and ask about "
                     + "what is on your screen.")
            }
        } else if !query.isEmpty && days.isEmpty && shownRuns.isEmpty {
            ContentUnavailableView.search(text: query)
        } else if selection.count > 1 {
            ContentUnavailableView(
                "\(selection.count) Selected", systemImage: "square.stack",
                description: Text("Press Delete to delete them."))
        } else {
            ContentUnavailableView(
                "Nothing Selected", systemImage: "sidebar.left",
                description: Text(Self.pickPrompt))
        }
    }

    /// An agent run's page. Never reached in the free edition, which has no
    /// runs to select.
    @ViewBuilder
    private func runDetail(_ run: AgentRecord) -> some View {
        EmptyView()
    }

    private static let pickPrompt = "Pick a conversation."

    private var single: Item? { selection.count == 1 ? selection.first : nil }

    private var shownConversation: (id: UUID, turns: [Turn])? {
        guard case .conversation(let id) = single else { return nil }
        return model.conversations.first { $0.id == id }
    }

    private var shownRun: AgentRecord? {
        guard case .agent(let id) = single else { return nil }
        return model.agentRuns.first { $0.id == id }
    }

    private var title: String {
        if let conversation = shownConversation {
            return ConversationRow.title(of: conversation.turns)
        }
        if let run = shownRun { return run.task }
        if case .settings(let pane) = single { return pane.title }
        return "Goo"
    }

    private var inspectorShown: Binding<Bool> {
        Binding(get: { showInspector && inspectedTurn != nil },
                set: { showInspector = $0 })
    }

    private var inspectedTurn: Turn? {
        guard selectedTurns.count == 1, let id = selectedTurns.first else { return nil }
        return model.turns.first { $0.id == id }
    }

    /// The current conversation, or the newest agent run for the harness
    /// that asks for agents.
    private func selectDefault() {
        guard selection.isEmpty else { return }
        switch startingSection {
        case .agents:
            if let run = model.agentRuns.first { selection = [.agent(run.id)] }
        case .privacy:
            selection = [.settings(.privacy)]
        case .conversation:
            if let id = model.currentConversationID ?? model.conversations.first?.id {
                selection = [.conversation(id)]
            } else if let run = model.agentRuns.first {
                selection = [.agent(run.id)]
            }
        }
    }

    private func pruneSelection() {
        let known = Set(model.conversations.map(\.id))
        let runs = Set(model.agentRuns.map(\.id))
        let kept = selection.filter {
            switch $0 {
            case .conversation(let id): return known.contains(id)
            case .agent(let id): return runs.contains(id)
            case .settings: return true
            }
        }
        if kept != selection { selection = kept }
    }

    /// ⌘, and the menus ask for a pane through the model; the sidebar shows it.
    private func takeRequestedPane() {
        guard let pane = model.requestedSettingsPane else { return }
        selection = [.settings(pane)]
        model.requestedSettingsPane = nil
    }

    // MARK: Deleting

    private var selectedConversations: Set<UUID> {
        Set(selection.compactMap { if case .conversation(let id) = $0 { return id } else { return nil } })
    }

    private var selectedRuns: Set<UUID> {
        Set(selection.compactMap { if case .agent(let id) = $0 { return id } else { return nil } })
    }

    private func deleteSelection() {
        ask(conversations: selectedConversations, runs: selectedRuns)
    }

    private var deleteTitle: String {
        let c = pendingConversations.count, r = pendingRuns.count
        switch (c, r) {
        case (1, 0): return "Delete this conversation?"
        case (_, 0): return "Delete \(c) conversations?"
        case (0, 1): return "Delete this run?"
        case (0, _): return "Delete \(r) runs?"
        default:
            return "Delete \(c) conversation\(c == 1 ? "" : "s") and \(r) run\(r == 1 ? "" : "s")?"
        }
    }

    private var deleteMessage: String {
        var lines: [String] = []
        if !pendingConversations.isEmpty {
            lines.append("What was said and the pictures of your screen taken for it "
                + "are deleted from this Mac. This cannot be undone.")
        }
        if !pendingRuns.isEmpty {
            lines.append("Runs are removed from this list; runs still working are kept, "
                + "and the agent's own files in its folder are not touched.")
        }
        return lines.joined(separator: " ")
    }

    /// Right-click: the selection when the clicked row is in it, otherwise
    /// just the one clicked — as in Finder.
    @ViewBuilder
    private func conversationMenu(clicked: UUID) -> some View {
        // The whole selection when the clicked row is in it, whatever kind.
        let inSelection = selectedConversations.contains(clicked)
        let conversations = inSelection ? selectedConversations : [clicked]
        let runs = inSelection ? deletableRuns(selectedRuns) : []
        Button(menuTitle(conversations: conversations.count, runs: runs.count),
               role: .destructive) { ask(conversations: conversations, runs: runs) }
        Divider()
        Button("Delete All Conversations…", role: .destructive) {
            ask(conversations: Set(model.conversations.map(\.id)), runs: [])
        }
    }


    private func menuTitle(conversations c: Int, runs r: Int) -> String {
        switch (c, r) {
        case (1, 0): return "Delete Conversation…"
        case (_, 0): return "Delete \(c) Conversations…"
        case (0, 1): return "Delete Run…"
        case (0, _): return "Delete \(r) Runs…"
        default: return "Delete \(c + r) Items…"
        }
    }

    /// A run still working cannot be deleted — stop it first.
    private func deletableRuns(_ ids: Set<UUID>) -> Set<UUID> {
        ids.filter { id in model.agentRuns.first { $0.id == id }?.isRunning == false }
    }

    private func ask(conversations: Set<UUID>, runs: Set<UUID>) {
        let runs = deletableRuns(runs)
        guard !conversations.isEmpty || !runs.isEmpty else { return }
        pendingConversations = conversations
        pendingRuns = runs
        confirming = true
    }
}

// MARK: - Sidebar rows

/// What Goo believes the task is, and how far in it is.
private struct TaskSummary: View {
    let goal: String
    let steps: [String]
    let following: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(goal).font(.callout).lineLimit(3)
            if !steps.isEmpty {
                Text("Step \(steps.count)\(following ? " · watching" : "")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// A conversation as the sidebar names it: its first question, and where and
/// when it was last used.
private struct ConversationRow: View {
    let turns: [Turn]
    let isCurrent: Bool

    /// The first thing asked, which is what a conversation is about.
    static func title(of turns: [Turn]) -> String {
        let first = turns.min { $0.askedAt < $1.askedAt }?.heard ?? ""
        return first.isEmpty ? "Conversation" : first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(Self.title(of: turns)).lineLimit(1)
                if isCurrent {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        .accessibilityLabel("Current")
                }
            }
            Text(subtitle)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        let latest = turns.max { $0.askedAt < $1.askedAt }
        var parts: [String] = []
        if let app = latest?.appName, !app.isEmpty { parts.append(app) }
        if let when = latest?.askedAt {
            parts.append(when.formatted(date: .omitted, time: .shortened))
        }
        if turns.count > 1 { parts.append("\(turns.count) turns") }
        return parts.joined(separator: " · ")
    }
}


/// The turns of one conversation, oldest at the top so it reads as it was
/// said.
private struct ConversationDetail: View {
    let turns: [Turn]
    let screenshotURL: ((String) -> URL)?
    @Binding var selection: Set<Turn.ID>

    var body: some View {
        GeometryReader { geometry in
            List(selection: $selection) {
                ForEach(turns.sorted { $0.askedAt < $1.askedAt }) { turn in
                    TurnRow(turn: turn, screenshotURL: screenshotURL,
                            compact: geometry.size.width < Self.compactBelow)
                        .tag(turn.id)
                }
            }
            .listStyle(.inset)
        }
    }

    /// Narrower than this, a thumbnail takes more than it gives: the words
    /// are what is read, and the picture is a click away in the inspector.
    static let compactBelow: CGFloat = 460
}

private struct TurnRow: View {
    let turn: Turn
    let screenshotURL: ((String) -> URL)?
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if !compact {
                Thumbnail(file: turn.screenshotFile, screenshotURL: screenshotURL,
                          size: CGSize(width: 96, height: 60))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(turn.appName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(turn.askedAt, style: .time)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                Text(turn.heard).font(.headline)
                if !turn.answer.isEmpty {
                    Text(turn.answer).foregroundStyle(.secondary)
                }
                if !turn.points.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(turn.points.indices, id: \.self) { index in
                            Label(name(of: turn.points[index]), systemImage: "scope")
                                .font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.quaternary, in: Capsule())
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct Thumbnail: View {
    let file: String?
    let screenshotURL: ((String) -> URL)?
    let size: CGSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if let file, let url = screenshotURL?(file), let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable().aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay(shape.strokeBorder(.quaternary))
        } else {
            shape.fill(.quaternary)
                .frame(width: size.width, height: size.height)
                .overlay(Image(systemName: "eye.slash").foregroundStyle(.tertiary))
                .accessibilityLabel("No picture was sent")
        }
    }
}

/// The record of one turn: what went up with it, how long it took, what it
/// cost, and exactly where it pointed.
private struct TurnInspector: View {
    let turn: Turn?
    let screenshotURL: ((String) -> URL)?

    var body: some View {
        if let turn {
            Form {
                SwiftUI.Section {
                    Thumbnail(file: turn.screenshotFile, screenshotURL: screenshotURL,
                              size: CGSize(width: 250, height: 156))
                        .frame(maxWidth: .infinity)
                }
                SwiftUI.Section("Turn") {
                    LabeledContent("App", value: turn.appName)
                    if let title = turn.windowTitle, !title.isEmpty {
                        LabeledContent("Window", value: title)
                    }
                    LabeledContent("Asked") {
                        Text(turn.askedAt, format: .dateTime.hour().minute().second())
                    }
                    if let first = turn.firstTokenSeconds {
                        LabeledContent("First word") {
                            Text(String(format: "%.2fs", first)).monospacedDigit()
                        }
                    }
                    if let total = turn.totalSeconds {
                        LabeledContent("Whole answer") {
                            Text(String(format: "%.2fs", total)).monospacedDigit()
                        }
                    }
                    // Read in, written out. The read figure is the whole
                    // conversation so far, not this question, which is the
                    // point of showing it: it is the number that grows.
                    if let usage = turn.usage {
                        LabeledContent("Tokens read") {
                            Text(usage.totalInput.formatted()).monospacedDigit()
                        }
                        LabeledContent("Tokens written") {
                            Text(usage.output.formatted()).monospacedDigit()
                        }
                    }
                }
                // What went up with the question — see `TurnSummary`. The half
                // with the consequences in it: whether a picture of this screen
                // went to a model, and when it did not, which judgement said so.
                SwiftUI.Section("What was sent") {
                    Text(TurnSummary.line(for: turn))
                        .font(.callout)
                        .textSelection(.enabled)
                }
                if !turn.points.isEmpty {
                    SwiftUI.Section("Pointed at") {
                        ForEach(turn.points.indices, id: \.self) { index in
                            LabeledContent(name(of: turn.points[index])) {
                                Text(markPosition(of: turn.points[index])).monospacedDigit()
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView(
                "No Turn Selected", systemImage: "text.bubble",
                description: Text("Select a turn to see what was sent and how long it took."))
        }
    }
}


/// What a mark is called in a row or the inspector.
private func name(of point: Mark) -> String {
    point.label.isEmpty ? "Target" : point.label
}

private func markPosition(of point: Mark) -> String {
    "\(Int(point.x)), \(Int(point.y))"
}
