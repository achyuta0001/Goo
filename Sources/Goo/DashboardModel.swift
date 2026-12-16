import AppKit
import Combine
import GooCore

/// What the dashboard shows and what it can ask the app to do.
///
/// The app owns the real state; this is the read model plus a set of callbacks,
/// so the window can be opened, closed, and reopened without the assistant
/// caring.
final class DashboardModel: ObservableObject {
    @Published var turns: [Turn] = []
    @Published var conversations: [(id: UUID, turns: [Turn])] = []
    /// The conversation new turns join. Asked by id, not by position: after
    /// the current one is deleted or a new one started, the newest group on
    /// screen is an earlier conversation until something is said.
    @Published var currentConversationID: UUID?
    @Published var agentRuns: [AgentRecord] = []
    @Published var stateText = "Ready"
    @Published var sessionRunning = false
    @Published var sessionID: String?
    @Published var medianFirstToken: Double?

    /// How many controls Goo handed the model last turn, and how many of those
    /// were menus. The first number is the answer to "why will it not point at
    /// anything" — a window Goo can only see three things in cannot be pointed
    /// at, however well the rest of it works, and nothing in the app said so.
    @Published var controlsOffered = 0
    @Published var menusOffered = 0

    /// Turns in the current conversation, and whether Goo is still following a
    /// task through.
    @Published var conversationTurns = 0
    @Published var following = false

    /// What Goo believes the task is, and the steps it has already given.
    /// Shown because it is the state that decides what Goo says next, and it
    /// was invisible — when guidance went wrong there was nothing to look at.
    @Published var taskGoal: String?
    @Published var taskSteps: [String] = []
    @Published var permissions: [(name: String, granted: Bool)] = []
    @Published var agentFolder = ""

    // Settings, mirrored so SwiftUI can bind to them.
    @Published var voiceIdentifier: String {
        didSet { Settings.shared.voiceIdentifier = voiceIdentifier }
    }
    @Published var speakingRate: Double {
        didSet { Settings.shared.speakingRate = Float(speakingRate) }
    }
    @Published var talkChord: TalkChord {
        didSet { Settings.shared.talkChordRawValue = talkChord.rawValue }
    }
    @Published var hudEnabled: Bool {
        didSet { Settings.shared.hudEnabled = hudEnabled }
    }
    @Published var orbVisibility: OrbVisibility {
        didSet { Settings.shared.orbVisibility = orbVisibility }
    }
    @Published var bargeInEnabled: Bool {
        didSet { Settings.shared.bargeInEnabled = bargeInEnabled }
    }
    @Published var mayPress: Bool {
        didSet { Settings.shared.mayPress = mayPress }
    }
    @Published var moveCursor: Bool {
        didSet { Settings.shared.moveCursor = moveCursor }
    }
    @Published var instantCommands: Bool {
        didSet { Settings.shared.instantCommands = instantCommands }
    }
    @Published var screenshotOnlyWhenChanged: Bool {
        didSet { Settings.shared.screenshotOnlyWhenChanged = screenshotOnlyWhenChanged }
    }
    // Changing any of these rebuilds the Claude session: they are process
    // arguments, not something the CLI can be told mid-conversation.
    /// Changing who answers takes effect the way changing the model does: the
    /// session is rebuilt. The panel used to say "takes effect next time the
    /// session restarts", which is a way of asking the user to do the work.
    @Published var provider: Provider {
        didSet {
            Settings.shared.provider = provider
            onSessionSettingChanged?()
        }
    }
    /// Typed into, so the session is rebuilt when the field is committed rather
    /// than on every keystroke — restarting a process per character typed is
    /// not a feature.
    @Published var providerEndpoint: String {
        didSet { Settings.shared.providerEndpoint = providerEndpoint }
    }
    @Published var providerModel: String {
        didSet { Settings.shared.providerModel = providerModel }
    }

    /// The models Claude Code offers. Filled from the cache at launch and
    /// replaced when the background fetch lands; neither restarts anything,
    /// because a longer list changes what can be chosen, not what is running.
    @Published var catalog: ModelCatalog = Settings.shared.modelCatalog

    /// The CLI's `value` for the assistant's model. See `Settings.model`.
    @Published var model: String {
        didSet {
            Settings.shared.model = model
            onSessionSettingChanged?()
        }
    }
    /// The stored effort preference, which may be a level the chosen model
    /// does not take. The picker shows `assistantEffort` instead.
    @Published var effort: String {
        didSet {
            Settings.shared.effort = effort
            onSessionSettingChanged?()
        }
    }
    /// Empty is "Same as the assistant". Read by each agent run as it starts,
    /// so no session is restarted for it.
    @Published var agentModel: String {
        didSet { Settings.shared.agentModel = agentModel }
    }
    @Published var agentEffort: String {
        didSet { Settings.shared.agentEffort = agentEffort }
    }

    /// The levels the assistant's model takes; empty hides the picker.
    var assistantEffortLevels: [String] { catalog.effortLevels(for: model) }

    /// What the picker shows for the assistant: the stored preference, or the
    /// nearest level the model takes when it does not take that one.
    var assistantEffort: String {
        ModelCatalog.clamp(effort, to: assistantEffortLevels) ?? effort
    }

    /// The model an agent will actually run on.
    var effectiveAgentModel: String { agentModel.isEmpty ? model : agentModel }

    var agentEffortLevels: [String] { catalog.effortLevels(for: effectiveAgentModel) }

    /// Empty stays empty: "Same as the assistant" is a choice, not a level.
    var shownAgentEffort: String {
        agentEffort.isEmpty ? "" : (ModelCatalog.clamp(agentEffort, to: agentEffortLevels) ?? agentEffort)
    }
    @Published var answerLength: AnswerLength {
        didSet {
            Settings.shared.answerLength = answerLength
            onSessionSettingChanged?()
        }
    }
    @Published var screenshotScope: ScreenshotScope {
        didSet { Settings.shared.screenshotScope = screenshotScope }
    }
    @Published var autoFollow: Bool {
        didSet { Settings.shared.autoFollow = autoFollow }
    }
    @Published var followBudget: Double {
        didSet { Settings.shared.followBudget = Int(followBudget) }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            if launchAtLogin != LaunchAtLogin.isEnabled {
                loginItemError = LaunchAtLogin.set(launchAtLogin)
            }
        }
    }
    @Published var loginItemError: String?

    @Published var voiceEngine: VoiceEngine {
        didSet {
            Settings.shared.voiceEngine = voiceEngine
            onEngineChanged?()
        }
    }
    @Published var neuralVoice: String {
        didSet {
            Settings.shared.neuralVoice = neuralVoice
            onEngineChanged?()
        }
    }

    var onRestartSession: (() -> Void)?
    var onPreviewVoice: ((String) -> Void)?
    var onChooseAgentFolder: (() -> Void)?
    /// Takes an `AgentRecord.id` — the id the dashboard has, which is not the
    /// runner's `Run.id` and has to be translated before anything is stopped.
    var onCancelAgentRun: ((_ recordID: UUID) -> Void)?
    var onOpenPermission: ((String) -> Void)?
    var onNewConversation: (() -> Void)?
    /// Deletes the transcript, the kept pictures and the talk session's CLI
    /// files, after the view has asked. See `SessionLog.forgetHistory`.
    var onDeleteHistory: (() -> Void)?
    /// Deletes whole conversations, by id. See `SessionLog.deleteConversations`.
    var onDeleteConversations: ((Set<UUID>) -> Void)?
    /// Deletes finished agent runs from the list, by record id.
    var onDeleteAgentRuns: ((Set<UUID>) -> Void)?

    /// Apps the orb stays out of unless Goo is called. See `PresentingApps`.
    @Published var presentingApps: [String] = Settings.shared.presentingApps {
        didSet { Settings.shared.presentingApps = presentingApps }
    }
    /// The orb is put away until Goo is next called, so the menus say Show.
    @Published var orbHidden = false
    var onToggleOrb: (() -> Void)?

    /// Bundle identifiers cut out of every picture. See `PrivateApps`.
    @Published var privateApps: [String] = Settings.shared.privateApps {
        didSet { Settings.shared.privateApps = privateApps }
    }
    var onEngineChanged: (() -> Void)?
    var onSessionSettingChanged: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    /// A settings pane the window should show, set by ⌘, and the menus.
    /// The window selects it in its sidebar and clears this.
    @Published var requestedSettingsPane: SettingsPane?
    var onPreviewNeuralVoice: ((String) -> Void)?
    var screenshotURL: ((String) -> URL)?

    init() {
        let settings = Settings.shared
        voiceIdentifier = settings.voiceIdentifier
            ?? VoiceCatalog.english.first?.id ?? ""
        speakingRate = Double(settings.speakingRate)
        talkChord = TalkChord.current
        hudEnabled = settings.hudEnabled
        orbVisibility = settings.orbVisibility
        bargeInEnabled = settings.bargeInEnabled
        mayPress = settings.mayPress
        moveCursor = settings.moveCursor
        instantCommands = settings.instantCommands
        screenshotOnlyWhenChanged = settings.screenshotOnlyWhenChanged
        provider = settings.provider
        providerEndpoint = settings.providerEndpoint
        providerModel = settings.providerModel
        model = settings.model
        effort = settings.effort
        agentModel = settings.agentModel
        agentEffort = settings.agentEffort
        answerLength = settings.answerLength
        screenshotScope = settings.screenshotScope
        autoFollow = settings.autoFollow
        followBudget = Double(settings.followBudget)
        launchAtLogin = LaunchAtLogin.isEnabled
        voiceEngine = settings.voiceEngine
        neuralVoice = settings.neuralVoice
        agentFolder = settings.agentDirectory.path
    }

    var availableVoices: [VoiceCatalog.Voice] { VoiceCatalog.english }
    var hasNaturalVoice: Bool { VoiceCatalog.hasNaturalVoice }
    var neuralInstalled: Bool { KokoroVoice.isInstalled }
    var neuralVoices: [String] { KokoroVoice.availableVoices }
    var voiceDownloadHint: String { VoiceCatalog.downloadInstructions }
}
