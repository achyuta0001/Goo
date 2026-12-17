import AppKit
import GooCore

/// Wires the hotkey, the microphone, the screen, the model, and the voice into
/// one loop, and keeps the menu bar, the pointer companion, and the dashboard
/// showing the same state.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    enum State {
        case idle
        case listening(HoldMode)
        case thinking
        case speaking
    }

    /// Tells VoiceOver what the notch shows, so somebody who can't see it
    /// knows the chord was heard. Speaking isn't announced: Goo's own
    /// voice says that, and an announcement would talk over it.
    private func announce(_ state: State, after old: State) {
        let text: String
        switch (old, state) {
        case (.listening, .listening), (.thinking, .thinking): return
        case (_, .listening): text = "Listening"
        case (_, .thinking): text = "Thinking"
        default: return
        }
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [.announcement: text,
                       .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    var state: State = .idle {
        didSet {
            announce(state, after: oldValue)
            // The mic opens for the whole of `.speaking` and only then — every
            // entry into `.speaking`, from wherever it comes, opens it, and
            // every exit closes it again. The one exception is `bargeIn()`'s
            // own `.speaking` -> `.listening` transition: the recogniser has
            // to keep running there, because it is still collecting the rest
            // of what the user is saying, so that case is left to
            // `sendBargedInTurn()` and `cancelCurrentTurn()` to close out.
            //
            // Both sides are deferred by `watchSettleDelay` rather than acted
            // on immediately, and re-check the live state (not a captured
            // copy) when the delay elapses. Two things need that: several
            // answers are exactly one utterance that speaks and returns
            // straight to `.idle` in the very same call — "Okay.", "Done." —
            // and opening `AVAudioEngine` plus toggling voice processing for
            // one of those is a real main-thread stall and a visible blink of
            // the system mic indicator for an utterance nobody could ever
            // have barged in on. The same gap reappears mid-answer whenever
            // `Speaker`'s queue drains between two streamed sentences and
            // `state` genuinely, if briefly, touches `.idle` before the next
            // one arrives — without the delay, the engine would start and
            // stop on every such gap, and how often that happens is purely a
            // function of streaming speed, not of anything the user did.
            // `beginWatching()`/`endWatching()` are both idempotent (guarded
            // on `speech.isListening`/`speech.mode`), so a stale check that
            // still fires after a fresher one already acted is a harmless
            // no-op rather than a double-open or double-close.
            switch (oldValue, state) {
            case (.speaking, .speaking):
                break
            case (_, .speaking):
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.watchSettleDelay) {
                    [weak self] in
                    guard let self, case .speaking = self.state else { return }
                    self.beginWatching()
                }
            case (.speaking, _) where !bargedInTurn:
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.watchSettleDelay) {
                    [weak self] in
                    guard let self else { return }
                    // Resumed before the delay elapsed — this was the gap
                    // between two streamed sentences, not the answer ending.
                    if case .speaking = self.state { return }
                    // A barge-in claimed this session in the meantime; its own
                    // exit path owns closing the mic now.
                    guard !self.bargedInTurn else { return }
                    self.endWatching()
                }
            default:
                break
            }
            refreshStatusItem()
            refreshNotch()
            refreshHUD()
            publish()
        }
    }

    /// How long a change of speaking state must hold before it is believed.
    /// Chosen to comfortably absorb both a one-utterance "Okay." (which
    /// reverts within the same call, so any positive delay catches it) and a
    /// typical gap in the TTS queue between two streamed sentences, without
    /// meaningfully narrowing the window barge-in has to catch the start of
    /// a real answer or leaving the mic open long after Goo truly stops.
    private static let watchSettleDelay: TimeInterval = 0.3

    private let hotkeys = HotkeyMonitor()
    private let speech = SpeechInput()
    let speaker = Speaker()
    private let overlay = OverlayController()
    private let markOverlay = MarkOverlay()
    /// Marks arriving back to back, held until words start again or the turn
    /// ends. Buffering is what makes a set appear at once rather than in
    /// sequence; the marks are adjacent tokens, so the wait is short.
    private var pendingMarks: [Mark] = []

    /// When the first mark of the current run landed in `pendingMarks`.
    ///
    /// Marks are held back so a run of them arrives as one numbered set
    /// rather than appearing one at a time. The design put the cost of that
    /// at 100 to 300ms between the first mark landing and the flush firing,
    /// and said to reopen the buffer-versus-stream choice above roughly
    /// 400ms. It was never measured, and a guess that decides an
    /// architecture should not stay a guess.
    private var pendingMarksSince: Date?
    private let hud = CursorHUD()
    /// Where an orb is carried to put it away. See `OrbDismissZone`.
    let dismissTarget = DismissTarget()
    /// Where the held talk chord's words will go, decided when it went down.
    /// See `VoiceRoute`.
    private var holdRoute: VoiceRoute = .assistant
    private let pilot = CursorPilot()

    let log = SessionLog(
        fileURL: Settings.supportDirectory.appendingPathComponent("transcript.json"))
    private lazy var model = DashboardModel()
    private lazy var dashboard = DashboardWindowController(model: model)
    private let welcome = WelcomeWindowController()
    private lazy var notch = NotchPanelController(model: model)
    private var voiceWatcher: Timer?

    private var session: AssistantBackend?
    private var cliPath: String?
    private var sessionID: String?

    private var filter = ResponseStreamFilter()
    private var sentences = SentenceBuffer()

    /// Everything the model wrote this turn, in order, so the answer can be cut
    /// into steps once it is complete.
    private var segments: [Segment] = []
    /// Set once the first marker arrives. After that, words are held for later
    /// steps instead of being read out over the user.
    private var holdingForSteps = false

    private var walkthrough: Walkthrough?
    private let watcher = UIWatcher()

    /// Keeps Goo following along after it has pointed at something, so the user
    /// does not have to ask again once they have done it.
    var guidance = Guidance()
    /// Whether the answer just delivered pointed anywhere.
    private var answerHadTarget = false
    /// Whether the model said it is waiting on the user to act.
    private var modelAwaitsUser = false
    /// Whether the question that started this exchange asked to be walked
    /// through something. Carried across follow-ups, since a follow-up is Goo
    /// talking to itself and says nothing about what the user wanted.
    private var askedForSteps = false
    /// Set when Goo should watch, but is still talking.
    var watchWhenQuiet = false

    /// The screen as it was when this turn's picture was taken, and whether the
    /// answer coming back has already been given up on for being about a screen
    /// the user has left.
    /// What the user set out to do, and the steps already handed to them.
    private var ledger = TaskLedger()

    /// The controls offered to the model this turn, so a marker can be put back
    /// on the one it named.
    private var offeredElements: [UIElement] = []

    /// How this turn's picture maps back onto the screen.
    private var pictureFrame: CaptureFrame?

    private var capturedContext: ScreenContext?
    private var abandonedTurn = false

    /// Set when the user has called off the turn that is still coming back.
    ///
    /// The CLI cannot be told to stop mid-answer, so the answer arrives either
    /// way; what changes is that nothing is said, nothing is pointed at, and
    /// nothing is written into the task. Distinct from `abandonedTurn`, which
    /// means the screen moved on and Goo should look again — here the user has
    /// asked for silence, and asking the model a second question would be the
    /// opposite of what they wanted.
    private var cancelledTurn = false
    private var staleRetries = 0

    /// The decider for talking over Goo: which words count, and when the
    /// user has stopped. Pure logic, lives in `GooCore`; this is just the
    /// wiring.
    private var barge = BargeIn()
    /// Polls `barge` for silence while the user is mid barge-in. Only alive
    /// between a `.fire` and a `.send` — started in `bargeIn()`, stopped in
    /// `sendBargedInTurn()` and in `cancelCurrentTurn()`.
    private var bargeTimer: Timer?

    /// The user talked over Goo, and what they said is the next question.
    ///
    /// A third kind of interruption beside `cancelledTurn` and `abandonedTurn`,
    /// and separate for the same reason those two are separate from each
    /// other: the cause decides what follows. Cancelling means the user asked
    /// for silence, so say nothing. Abandoning means the screen moved on, so
    /// look again. Barging in means the user is already talking, so the
    /// follow-up is their own words rather than a fresh look.
    ///
    /// Set the instant the trigger fires and held true through the whole
    /// silence-collecting window, so the turn Goo was speaking when
    /// interrupted does not go on to speak its remaining sentences once
    /// `bargeIn()` has already cut the audio — see the `bargedInTurn` checks
    /// in `handle(_:)`.
    private var bargedInTurn = false

    /// One flag per turn that has gone to the CLI and not yet been answered,
    /// oldest first: was the user talking over that turn when it was cut off?
    ///
    /// `bargedInTurn` alone cannot gate the `.result` handler, because it
    /// clears on a timer with no user action — 1.0s of silence plus up to
    /// 0.9s of settle — and by then `sendBargedInTurn()` has usually sent the
    /// user's own words as a fresh turn, moving `currentTurn` on. Checking it
    /// there would let the interrupted turn's late result fall through and
    /// stomp the new turn's bookkeeping.
    ///
    /// A count of outstanding interruptions cannot do it either, which is how
    /// the first attempt at this went wrong. `bargeIn()` is fully reachable
    /// with nothing in flight at all, and that is the *ordinary* case for the
    /// long answer this feature exists for: `.result` lands, clears
    /// `currentTurn`, and leaves `state` at `.speaking` — it only forces
    /// `.idle` out of `.thinking` — while the speaker reads a queue that can
    /// take another half-minute to drain with the watching mic open the whole
    /// time. A count incremented on that barge is owed nothing and can never
    /// be paid back, and each stuck unit then swallows some later, innocent
    /// turn's result.
    ///
    /// What the queue adds over a count is *which*. Two results genuinely can
    /// be outstanding at once: the interrupted turn keeps streaming — that is
    /// what the `bargedInTurn` check in `.textDelta` is for — while the
    /// barged-in turn goes out behind it on the same stream. Only one of the
    /// two must be swallowed. `ClaudeEvent.result` carries no turn id, so
    /// there is nothing to match on; but one process writing one stdout does
    /// give order, and results come back in the order the turns were sent.
    /// Position in this array is that order, and so is the turn identity the
    /// id would have been.
    ///
    /// Kept in step at four sites, and nowhere else: `send()` appends,
    /// `bargeIn()` marks the last element, `.result` pops the front exactly
    /// once however it then goes on to treat the result, and the paths that
    /// kill the backend under a turn in flight clear it.
    private var resultsOwed: [Bool] = []

    /// How many times the backend has been brought back after dying, and
    /// whether Goo is the one shutting it down.
    /// Whether Goo was mid-task when the user reached for the hotkey.
    /// Which application was in front the last time Goo looked at the screen.
    private var lastTurnApp: String?

    /// Which conversation has already been given which application's menu
    /// list, so it is not written out again on every turn.
    ///
    /// It holds the conversation's own id, not a flag to be cleared at the
    /// restart paths. The paths are not all of them: `send` respawns a dead
    /// process by itself, so a turn can open a fresh conversation with nobody
    /// above having been told, and a hand-cleared flag then claims the menus
    /// were listed in a conversation that no longer exists. Getting this wrong
    /// is not a wasted saving but a model that was never told the menus exist.
    private var menuMemory = MenuMemory()

    private var wasMidTask = false

    /// The last control Goo put a marker on, and so the only one it will press,
    /// together with the application it was in.
    ///
    /// The application matters. Between being shown a marker and saying "click
    /// it" the user can switch apps, and a label is not unique across them —
    /// "Delete" exists in most things. Pressing the one in front, because it
    /// happens to share a name with the one they were shown, is the worst
    /// failure this feature has available to it.
    private var lastMarked: Mark?
    private var lastMarkedApp: String?

    /// The last scroll Goo did by itself, which "again" and "a little more"
    /// refer back to. Cleared by anything else said, so "again" after an
    /// answer is "say that again", as it was before instant commands.
    private var lastInstantScroll: InstantScroll?

    /// The last picture the model was sent in this context, so an identical
    /// one is not sent again. Keyed on the context like `menuMemory`.
    private var frameGate = FrameGate()


    /// An offer is good for one utterance, so anything that interrupts Goo
    /// drops it. The free edition never makes one.
    private func dropAgentOffer() {
    }

    private var backendRestarts = 0
    private var isQuitting = false

    private var statusItem: NSStatusItem?
    private var statusWave: StatusMarkView?
    private var liveCaption = ""
    /// The sentence being spoken right now, rather than everything said so far.
    private var spokenSentence = ""

    /// The turn currently in flight, and when it was sent.
    var currentTurn: UUID?
    private var turnSentAt: Date?
    private var sawFirstToken = false

    // MARK: - Lifecycle

    /// Deletes the talk sessions the Claude CLI kept, screenshots and all,
    /// before Goo passed `--no-session-persistence`. Off the main thread: a
    /// long-time user can have hundreds of them.
    private func sweepSessionLeftovers() {
        DispatchQueue.global(qos: .utility).async {
            let folder = SessionLeftovers.folder(
                for: Settings.supportDirectory,
                configDirectory: SessionLeftovers.configDirectory())
            let removed = SessionLeftovers.sweep(folder)
            if removed > 0 { Log.ui.notice("swept \(removed) old talk sessions") }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Diagnostics.installExceptionHandler()
        logLifecycle()
        syncStatusItem()
        wireDashboard()

        wireWelcome()
        sweepSessionLeftovers()

        guard let path = ClaudeCLI.resolve() else {
            // The welcome window says what is missing and how to fix it; a modal
            // alert would only block the app while saying the same thing.
            //
            // Nothing else starts, because there is nothing for it to talk to.
            // Installing the CLI afterwards used to leave Goo inert until it
            // was relaunched, with no sign that it needed to be — so the window
            // starts everything up when it is dismissed instead.
            welcome.show()
            return
        }

        start(cliPath: path)
    }

    /// Asks the CLI which models it offers, once per launch, in the background.
    ///
    /// The pickers are already full from the cache (or the built-in list), so
    /// nothing waits on this and a failure costs nothing but a line in the
    /// log. A fresh list is cached and handed to the dashboard on the main
    /// queue; it does not restart the session, since what is running is
    /// unchanged.
    private func fetchModelCatalog(cliPath path: String) {
        ModelCatalogFetcher.fetch(cliPath: path) { [weak self] result in
            switch result {
            case .success(let catalog):
                Log.ui.notice("model catalog fetched count=\(catalog.models.count, privacy: .public)")
                DispatchQueue.main.async {
                    Settings.shared.modelCatalog = catalog
                    self?.model.catalog = catalog
                }
            case .failure(let failure):
                Log.ui.error("model catalog fetch failed: \(String(describing: failure), privacy: .public)")
            }
        }
    }

    /// Brings the assistant up. Split out of launching so it can also run after
    /// somebody installs the Claude Code CLI while Goo is already open.
    private func start(cliPath path: String) {
        guard session == nil else { return }
        cliPath = path
        fetchModelCatalog(cliPath: path)
        session = Backends.make(cliPath: path, onEvent: { [weak self] in self?.handle($0) },
                                onTerminate: { [weak self] status in
                                    guard let self else { return }
                                    self.sessionID = nil
                                    self.publish()
                                    self.handleBackendLoss(status: status)
                                })
        // No runner at all in the free edition, and no agent code compiled
        // in: Intent never routes to one. See `Edition`.

        hotkeys.onBegin = { [weak self] mode in
            Diagnostics.lastHotkeyAt = Date()
            self?.beginHold(mode)
        }
        hotkeys.onEnd = { [weak self] mode in self?.endHold(mode) }
        hotkeys.onCancel = { [weak self] in self?.cancelCurrentTurn() }
        hotkeys.onTogglePanel = { [weak self] in
            // With no notch attached there is no panel, and a shortcut that
            // does nothing reads as a broken one. The dashboard holds the
            // same controls.
            guard let self else { return }
            if !self.notch.togglePinnedFromKeyboard() { self.openDashboard() }
        }
        hotkeys.onToggleOrb = { [weak self] in self?.toggleOrb() }
        hotkeys.start()
        Diagnostics.hotkeyMonitorArmed = Permission.accessibility.isGranted

        // A heartbeat, so a silent failure leaves evidence.
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.writeDiagnostics()
        }

        speech.onPartial = { [weak self] text in
            guard let self else { return }
            // Hold-to-talk: the live transcript belongs in the notch and the
            // dashboard, not parked next to the pointer.
            guard case .watching = self.speech.mode else {
                self.liveCaption = text
                self.refreshStatusItem()
                self.refreshNotch()
                return
            }
            // Barge-in: partials are fed to the decider instead, never shown
            // as a live caption. Not a disclosure choice — the design doc is
            // explicit that the mic being open while Goo talks should not be
            // hidden from the user, and Settings says so in words. This is
            // narrower: `refreshNotch()`'s `.speaking` case already shows
            // `spokenSentence`, what Goo itself is saying, and most
            // watching-mode partials are a stray word or two that never
            // cross the trigger threshold at all. Live-captioning them would
            // mean fighting Goo's own caption for the same space over
            // fragments that, most of the time, come to nothing.
            switch self.barge.heard(text, at: Date.timeIntervalSinceReferenceDate) {
            case .fire: self.bargeIn()
            // `.send` is `tick`'s answer, never `heard`'s: what ends a turn is
            // the user going quiet, and a partial arriving is the opposite of
            // that. Named here rather than swept into a `default` so the
            // exhaustiveness check still catches a new case, but it does not
            // pretend a partial can complete a turn.
            case .send, .ignore: break
            }
        }

        // The waves answer the user's voice while they are still speaking, which
        // is when "is it hearing me?" is actually being asked.
        speech.onLevel = { [weak self] level in
            self?.hud.setLevel(level)
        }
        // And while Goo is the one talking, its own voice: the ribbons weave
        // with what is coming out of the speakers, not with the room.
        hud.speechLevel = { [weak self] in
            self?.speaker.outputLevel ?? 0
        }
        // What decides whether the orb is drawn at all: when Goo is called,
        // and never over a private app or full-screen content. See
        // `OrbPresence`.
        hud.frontmost = FrontmostWatcher()
        hud.onHiddenChange = { [weak self] hidden in self?.model.orbHidden = hidden }

        speaker.onSentenceStarted = { [weak self] sentence in
            // What is being said now, not the beginning of what was said.
            self?.spokenSentence = sentence
            self?.refreshNotch()
        }

        speaker.onFinishedAll = { [weak self] in
            guard let self else { return }
            if case .speaking = self.state { self.state = .idle }
            self.armWatcherAfterSettle()
        }

        log.onChange = { [weak self] in self?.publish() }
        refreshHUD()
        notch.onCancel = { [weak self] in self?.cancelCurrentTurn() }
        notch.show()
        showWelcomeIfNeeded()
        startVoiceWatcher()
        publish()

        // Pay the process start-up cost now rather than on the first question.
        session?.start()
        writeDiagnostics()
    }

    /// Writes down that Goo started, that it stopped, and when the screens
    /// underneath it changed.
    ///
    /// The screens matter as much as the app does. On 2026-09-09 the Mac's
    /// content area went black with Goo idle in the background and nothing
    /// survived to say whether a display had come or gone underneath it; the
    /// panel already watches this notification for its own reasons, so the
    /// event was there to be recorded and was not being recorded.
    private func logLifecycle() {
        let screens = NSScreen.screens
            .map { Log.frame($0.frame) }
            .joined(separator: " | ")
        // Which binary answered, beside how many screens it found. A report
        // from somebody who did not build the thing is worth what is known
        // about the build that produced it, and for six days in September the
        // app in `/Applications` was not what anybody thought it was.
        Log.ui.notice("""
            launched \(BuildIdentity.current(), privacy: .public) \
            screens=\(NSScreen.screens.count, privacy: .public) \
            \(screens, privacy: .public)
            """)

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            let now = NSScreen.screens
                .map { Log.frame($0.frame) }
                .joined(separator: " | ")
            Log.ui.notice("""
                screens changed count=\(NSScreen.screens.count, privacy: .public) \
                \(now, privacy: .public)
                """)
            self?.syncStatusItem()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.ui.notice("terminating")
        isQuitting = true
        log.flush()
        hotkeys.stop()
        speech.cancel()
        watcher.stop()
        hud.hide()
        speaker.shutdown()
        session?.stop()
    }

    // MARK: - Construction

    private func makeSession(cliPath: String) -> ClaudeSession {
        let session = ClaudeSession(
            configuration: .init(
                cliPath: cliPath,
                workingDirectory: Settings.supportDirectory,
                systemPrompt: Prompt.talk(length: Settings.shared.answerLength),
                model: Settings.shared.assistantChoice.model,
                effort: Settings.shared.assistantChoice.effort))

        session.onEvent = { [weak self] event in self?.handle(event) }
        session.onTerminate = { [weak self] status in
            guard let self else { return }
            self.sessionID = nil
            self.publish()
            self.handleBackendLoss(status: status)
        }
        return session
    }


    /// A name for a display, for remembering where orbs were put on it.
    ///
    /// `NSScreenNumber` rather than the frame: a frame changes with resolution
    /// and arrangement, which are two things somebody changes without meaning
    /// to move their orbs, and the display id survives both. It is not
    /// permanent — Apple documents that a display id can change on any
    /// reconfiguration, so unplugging a monitor and plugging it back in may
    /// well produce a different one — and the fallback is what makes that
    /// survivable: an id with nothing stored against it gets
    /// `OrbAnchor.default`, which is the same answer a display nobody has ever
    /// dropped an orb on gets. The cost of a changed id is one forgotten
    /// placement, not a misplaced orb.
    ///
    /// `nil` for a screen nobody could resolve — there was no mouse location
    /// to find one under, say — which every caller here already treats as the
    /// same case, and answers the same way.
    static func displayIdentifier(for screen: NSScreen?) -> String? {
        guard let number = screen?.deviceDescription[
            NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return nil }
        return number.stringValue
    }

    private func wireDashboard() {
        model.onRestartSession = { [weak self] in self?.restartSession() }
        model.onPreviewVoice = { [weak self] identifier in
            self?.speaker.preview(voiceIdentifier: identifier)
        }
        model.onOpenPermission = { [weak self] name in self?.openSettingsPane(named: name) }
        model.onNewConversation = { [weak self] in self?.startNewConversation() }
        model.onDeleteHistory = { [weak self] in self?.deleteHistory() }
        model.onDeleteConversations = { [weak self] ids in self?.deleteConversations(ids) }
        model.onEngineChanged = { [weak self] in self?.speaker.useNeuralIfChosen() }
        model.onSessionSettingChanged = { [weak self] in self?.restartSession() }
        model.onOpenDashboard = { [weak self] in self?.openDashboard() }
        model.onOpenSettings = { [weak self] in self?.openSettings() }
        model.onToggleOrb = { [weak self] in self?.toggleOrb() }
        model.onPreviewNeuralVoice = { [weak self] voice in
            self?.speaker.previewNeural(voice)
        }
        model.screenshotURL = { Thumbnails.url(for: $0) }
    }

    // MARK: - Hold handling

    private func beginHold(_ mode: HoldMode) {
        // Noted before the hold tears the guidance down, because whether they
        // were mid-task decides whether the next thing they say replaces the
        // task or belongs to it.
        wasMidTask = guidance.isFollowing || watcher.isWatching || walkthrough != nil
        speaker.stop()
        overlay.hide()
        markOverlay.hide()
        // Survives this, and that is the point of saying so here: holding the
        // chord is how somebody answers an offer, and `stopFollowing()` below
        // used to destroy it on the way in.
        holdRoute = .assistant
        stopFollowing()
        // If Goo was still gliding the pointer, the user reaching for the
        // hotkey means they are done with that.
        pilot.cancel()
        liveCaption = ""
        // The chord wins even over an in-progress barge-in: if the user is
        // mid-sentence after already talking over Goo (state is `.listening`,
        // `bargedInTurn` is true, and the mic is open in `.watching` mode)
        // and then also reaches for the hotkey, `speech.start()` below is
        // about to tear that session down and start a hold-to-talk one in its
        // place. Left set, `bargedInTurn` would wrongly survive into every
        // turn after this one — `state`'s `didSet` reads it to decide whether
        // to skip closing the mic on the way out of `.speaking`, and a stuck
        // `true` would skip that closing forever.
        bargeTimer?.invalidate()
        bargeTimer = nil
        bargedInTurn = false
        barge.reset()

        do {
            // Cleared before the call, not after: start() can set this
            // itself (voice processing failing does not make it throw), and
            // clearing afterwards — the natural-looking place — would wipe
            // that out before anything ever reads it. Only the previous
            // turn's error is meant to go away here.
            Diagnostics.lastListenError = nil
            try speech.start()
            Diagnostics.lastListenStartedAt = Date()
            state = .listening(mode)
        } catch {
            // `speech.start(for:)` sets `mode` before it can throw
            // `recognizerUnavailable`, and throws before it ever reaches
            // `stopEngine()`. So a throw here while the watching mic was open
            // (the chord grabbed mid-answer, recogniser briefly unavailable)
            // leaves the old engine, tap, request and task all still live,
            // while `mode` already reads `.command` — which is exactly the
            // state `endWatching()`'s own mode guard treats as "nothing to
            // close" when `state = .idle` below fires it. Cancelling
            // unconditionally here, ahead of that, is what actually closes
            // it: `cancel()` doesn't consult `mode` to decide whether to
            // tear the engine down.
            speech.cancel()
            finishAgentListening()
            Diagnostics.lastListenError = "\(error)"
            writeDiagnostics()
            state = .idle
            notify("Goo could not start listening", detail: describeListenFailure(error))
        }
    }

    private func endHold(_ mode: HoldMode) {
        guard case .listening = state else {
            speech.cancel()
            finishAgentListening()
            return
        }
        state = .thinking
        let route = holdRoute
        speech.stop { [weak self] transcript in
            guard let self else { return }
            self.finishAgentListening()
            Diagnostics.lastTranscriptWords = transcript.split(separator: " ").count
            self.writeDiagnostics()
            self.liveCaption = ""
            guard !transcript.isEmpty else {
                self.state = .idle
                return
            }
            switch mode {
            case .dictate:
                self.state = .idle
                Dictation.insert(transcript)
            case .talk:
                // Sent to the agent only if its panel is still the one open
                // and its run can still take a reply: closed, swapped or
                // stopped mid-sentence, the words go to Goo as they would
                // have with no panel at all.
                self.spokenSentence = ""
                self.ask(transcript)
            }
        }
    }

    /// Takes the "listening to this agent" line off the panel and forgets the
    /// route, however the hold ended — sent, empty, cancelled or failed.
    private func finishAgentListening() {
        holdRoute = .assistant
    }

    /// Drops whatever Goo is in the middle of, and says nothing about it.
    ///
    /// Changing your mind halfway through a sentence is ordinary, and until now
    /// there was no way to act on it: letting go of the chord sent whatever had
    /// been heard, and an answer already on its way could only be talked over.
    /// Escape from anywhere does this, and so does the button on the strip.
    ///
    /// Silent on purpose. Goo announcing that it has stopped is one more thing
    /// to sit through when the user has just asked for quiet.
    func cancelCurrentTurn() {
        let busy: Bool
        if case .idle = state { busy = false } else { busy = true }
        guard busy || guidance.isFollowing || walkthrough != nil else { return }

        switch state {
        case .listening:
            // Nothing is sent: the transcript is dropped where it stands.
            speech.cancel()
            finishAgentListening()
        case .thinking:
            cancelledTurn = true
        case .speaking:
            cancelledTurn = true
            speaker.stop()
        case .idle:
            break
        }

        liveCaption = ""
        spokenSentence = ""
        holdingForSteps = false
        overlay.hide()
        pendingMarks = []
        // With the marks, or the next run's measurement starts at a clock
        // reading belonging to a run that was thrown away.
        pendingMarksSince = nil
        markOverlay.hide()
        // Unconditional, not just for the `.speaking` case above: escape can
        // also land while `bargedInTurn` is already true and `state` has
        // already moved to `.listening` (the user barged in, and is still
        // being given the chance to finish their sentence, when they instead
        // reach for escape). `state`'s own didSet only closes the mic on the
        // way out of `.speaking`, which this is not, so it has to happen here
        // too — otherwise the barge timer keeps ticking toward a `.send` for
        // a turn that was just cancelled.
        endWatching()
        bargedInTurn = false
        pilot.cancel()
        dropAgentOffer()
        stopFollowing()
        state = .idle
    }

    // MARK: - Barge-in

    /// Opens the microphone while Goo talks, so it can be interrupted.
    ///
    /// Called from `state`'s `didSet` on every entry into `.speaking`, so it
    /// does not matter which of the several call sites set the state — this
    /// is the one place the mic actually turns on.
    private func beginWatching() {
        guard Settings.shared.bargeInEnabled else { return }
        guard !speech.isListening else { return }   // the chord wins; it is already open
        barge.reset()
        do {
            try speech.start(for: .watching)
        } catch {
            // Barge-in is a convenience. Losing it must not stop Goo speaking.
            Diagnostics.lastListenError = "\(error)"
            return
        }
        bargeTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.bargeTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        bargeTimer = timer
    }

    /// Closes the microphone again. Called from `state`'s `didSet` on every
    /// ordinary exit from `.speaking`, and separately from `cancelCurrentTurn`
    /// for the barge-in-then-escape case that the `didSet` deliberately skips.
    private func endWatching() {
        bargeTimer?.invalidate()
        bargeTimer = nil
        // Unconditional, not gated behind the mode check below: escape
        // during an in-progress barge-in reaches here after
        // `cancelCurrentTurn`'s own `.listening` case has already called
        // `speech.cancel()` directly, which has already turned `speech.mode`
        // back to `.command` — so the guard below would skip a `reset()`
        // gated behind it, leaving the decider's `fired` flag latched for
        // next time.
        barge.reset()
        guard case .watching = speech.mode else { return }
        speech.cancel()
    }

    /// No new words for a while — has the user stopped talking?
    private func bargeTick() {
        guard case .send = barge.tick(at: Date.timeIntervalSinceReferenceDate) else { return }
        sendBargedInTurn()
    }

    /// Goo heard words while it was speaking. Stop, immediately.
    ///
    /// The turn is deliberately not sent here — the user is mid-sentence. What
    /// stops now is the audio; what waits is the question. The microphone
    /// stays open and `speech` stays in `.watching` mode: `state` moving to
    /// `.listening` here is not the ordinary way out of `.speaking`, and
    /// `bargedInTurn` is exactly what tells the `didSet` to leave the mic
    /// alone.
    private func bargeIn() {
        // Only while Goo is actually talking. `watchSettleDelay` deliberately
        // holds the mic open for a moment after the last word — it is what
        // stops the engine restarting on every gap in the TTS queue — and a
        // stray couple of words landing in that pad would otherwise reach
        // here and tear down a live walkthrough on behalf of an answer that
        // has already finished. Nobody talked over anything; there was
        // nothing left to talk over.
        //
        // Turning the decider back off on the way out is the whole of what
        // makes this safe, because `state` is also briefly not `.speaking` in
        // the middle of an answer: `Speaker`'s queue drains between two
        // streamed sentences, `onFinishedAll` sets `.idle`, and the next
        // sentence sets it back. The mic stays open across that gap on
        // purpose. Left latched by a refusal in there, `BargeIn` would return
        // `.ignore` to every later partial of the same sentence — no second
        // chance to fire — and then hand `bargeTick` a `.send` a second
        // later, so the user's words would go out as a question while Goo
        // read the old answer straight over them, with `bargedInTurn` never
        // set to stop it. Refusing has to leave no trace.
        //
        // Resetting recovers rather than merely disarms: a recogniser's
        // partials are cumulative within a session, so the next one carries
        // the whole utterance, crosses the two-word threshold again, and
        // fires again — by which time the next sentence is speaking and this
        // guard passes.
        guard case .speaking = state else {
            barge.reset()
            return
        }
        bargedInTurn = true
        // Noted before the interruption tears the guidance down, and for the
        // same reason `beginHold` notes it before doing the same: whether they
        // were in the middle of something decides whether what they say next
        // replaces the task or belongs to it. Talking over Goo is an
        // interruption in exactly the sense the chord is.
        wasMidTask = guidance.isFollowing || watcher.isWatching || walkthrough != nil
        // The turn being talked over is the last one sent, so that is the one
        // whose result must not be spoken when it eventually lands. Marking
        // rather than counting is what makes the common case correct: when
        // nothing is owed — the answer's `.result` already came back and the
        // speaker is merely reading out what it left behind — there is no turn
        // to mark, and the next result to arrive belongs to the barged-in turn
        // itself, which has every right to be spoken. Marking the same turn
        // twice is the same as marking it once.
        if !resultsOwed.isEmpty { resultsOwed[resultsOwed.count - 1] = true }
        speaker.stop()
        // Cut off partway through, so the task may never have been read out.
        // Decided 2026-09-21: a half-spoken offer is not an offer.
        dropAgentOffer()
        stopFollowing()
        markOverlay.hide()
        overlay.hide()
        state = .listening(.talk)
    }

    /// They have stopped. Their words are the next turn.
    private func sendBargedInTurn() {
        bargeTimer?.invalidate()
        bargeTimer = nil
        speech.stop { [weak self] transcript in
            guard let self else { return }
            // Still ours to finish? The settle can take the better part of a
            // second, and the chord wins over an in-progress barge-in: the
            // user reaching for it lands in `beginHold`, which clears this
            // flag and then calls `speech.start()`, whose own `deliver()`
            // dispatches this completion a tick later — into the middle of a
            // hold that has already begun. Left to run, it would pull `state`
            // to `.thinking` under the user's thumb, and `endHold`'s
            // `guard case .listening = state` would then drop everything they
            // said into that hold without a word about it.
            //
            // Nothing else reaches here after the flag is cleared. The only
            // other place that clears it is `cancelCurrentTurn()`, and escape
            // during a barge-in goes through `speech.cancel()`, which throws
            // the completion away rather than delivering it.
            guard self.bargedInTurn else { return }
            self.barge.reset()
            self.bargedInTurn = false
            let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                self.state = .idle
                return
            }
            // From here on this is `endHold`'s `.talk` case, line for line,
            // and deliberately so. What the user said while talking over Goo
            // is an utterance like any other: "say that again", "click it",
            // "next", "agent, do this" are all things it is natural to cut in
            // with, and all of them are answered locally in `ask()`. Sent
            // straight to the model instead, they cost a screenshot and a
            // round trip to come back as an answer to the wrong question —
            // and `ask()` is also where a new question resets the follow
            // budget, the stale-retry count and the walkthrough, none of which
            // this path was doing.
            self.spokenSentence = ""
            self.state = .thinking
            self.ask(text)
        }
    }

    // MARK: - Asking

    /// Decides what a heard sentence means and acts on it.
    ///
    /// Internal rather than private so `--agentwiring` can put a sentence in
    /// without a microphone. That harness exists because the two agent
    /// harnesses before it each built their own half of the feature and so
    /// could not fail the way the app fails: this is the entry the mic path
    /// uses, and the only way to run everything downstream of it for real.
    func ask(_ transcript: String) {
        // Taken here, before anything can branch: an offer lives for exactly
        // one utterance, whether or not that utterance turns out to be a yes.
        let accepted: String? = nil

        // Off in a private app: its windows are cut out of every picture and
        // the orb never sits over it, and Goo pressing its keys would be a
        // stranger thing than either.
        let instant: InstantContext? =
            Settings.shared.instantCommands && !AXScanner.frontmostIsPrivate
            ? InstantContext(frontmostApp: AXScanner.frontmostAppName, lastScroll: lastInstantScroll)
            : nil

        let intent = Intent.of(
            transcript,
            midTask: wasMidTask || guidance.isFollowing,
            hasMarker: lastMarked != nil,
            walkthroughOpen: walkthrough?.current != nil,
            hasSpokenAnswer: !(log.latestTurn?.answer.isEmpty ?? true),
            offeredAgentTask: accepted,
            instant: instant)
        if case .instant = intent {} else { lastInstantScroll = nil }

        switch intent {
        case .agent, .offerAgent:
            // Never produced: `Intent` only routes to agents in Goo Pro.
            break

        case .stop:
            wasMidTask = false
            endWalkthrough()
            stopFollowing()
            record(heard: transcript)
            speak("Okay.")
            state = .idle

        case .press:
            wasMidTask = false
            record(heard: transcript)
            press()

        case .advance:
            watcher.stop()
            deliverNextStep()

        case .repeatLast:
            // Speech has no scrollback. Asking the model to say it again costs
            // a round trip and gets a paraphrase, so the word that was missed
            // may not come back at all. Goo still has the sentence.
            wasMidTask = false
            if let answer = log.latestTurn?.answer, !answer.isEmpty {
                speaker.say(answer)
                state = .speaking
            }

        case .instant(let command):
            runInstant(command, transcript: transcript)

        case .ask:
            askModel(transcript)
        }
    }

    /// A question for the model: the ordinary path, and where an instant
    /// command that turns out to mean nothing here falls back to.
    private func askModel(_ transcript: String) {
        endWalkthrough()
        // Read before the budget below replaces it. `isFollowing` is
        // `remaining > 0` and a fresh budget is a full one, so asking
        // afterwards is asking a constant — which is what `send` did, and
        // why the picture rule could not withhold a picture on any
        // ordinary question for a week. See `CaptureDecision`.
        let wasFollowing = wasMidTask || guidance.isFollowing
        // A fresh question earns a fresh budget for following along, and
        // decides whether following along is wanted at all.
        guidance = Guidance(budget: Settings.shared.followBudget)
        askedForSteps = Prompt.wantsGuidance(transcript) || wasMidTask
        staleRetries = 0
        // Interrupting a task is not starting a new one. Cutting in with
        // "which one is the export button" while Goo is walking you through
        // exporting would otherwise throw away the goal and every step given
        // so far, so Goo answers and then has no idea what you were doing.
        if wasMidTask {
            ledger.aside(transcript)
        } else {
            ledger.begin(goal: transcript)
        }
        wasMidTask = false
        send(transcript: transcript, heard: transcript, midTask: wasFollowing)
    }

    /// Does a simple command without the model. See `InstantCommand`.
    ///
    /// No picture is taken and nothing is sent, which is the point: "scroll
    /// down" sent to Claude cost a screenshot and a second to come back as an
    /// explanation of scrolling. Nothing is said when it works, because the
    /// screen moving is the answer; a command that cannot be done says why.
    /// `wasMidTask` is left as the hold found it, so a question asked straight
    /// after is still an aside to the task rather than a new one.
    private func runInstant(_ command: InstantCommand, transcript: String) {
        switch command {
        case .open(let name):
            // A name that is no app here was a question after all: "open
            // Export", "switch to Layers".
            guard let url = InstantActions.application(named: name) else {
                askModel(transcript)
                return
            }
            recordInstant(transcript, command)
            InstantActions.open(url) { [weak self] opened in
                if !opened { self?.speak("I could not open \(name).") }
            }

        case .scroll(let amount):
            recordInstant(transcript, command)
            let points = amount.points(viewportHeight: InstantActions.viewportHeight())
            InstantActions.scroll(points: points)
            lastInstantScroll = InstantScroll(at: Date(), points: points)

        case .repeatScroll(let points):
            recordInstant(transcript, command)
            InstantActions.scroll(points: points)
            lastInstantScroll = InstantScroll(at: Date(), points: points)

        case .shortcut(let chord, _):
            recordInstant(transcript, command)
            InstantActions.press(chord)

        case .press(let chord):
            recordInstant(transcript, command)
            // The same switch as "click it": pressing a key changes something
            // on somebody's machine, and that is off unless they turned it on.
            guard Settings.shared.mayPress else {
                speak("I am not set up to press keys. Turn on \u{201C}Let Goo click "
                    + "when I ask\u{201D} in settings if you want it.")
                state = .idle
                return
            }
            guard !chord.isDestructive else {
                speak("That one closes or deletes things, so I will leave it to you.")
                state = .idle
                return
            }
            if !InstantActions.press(chord) {
                speak("I could not press that one.")
            }
        }
        if case .speaking = state {} else { state = .idle }
    }

    private func recordInstant(_ transcript: String, _ command: InstantCommand) {
        record(heard: transcript)
        if let turn = currentTurn {
            log.update(turn) { $0.instantCommand = command.summary }
        }
    }

    /// Opens a turn for something Goo answered by itself, so it still appears
    /// in the transcript rather than looking like a question that went nowhere.
    func record(heard: String) {
        currentTurn = log.startTurn(
            heard: heard, appName: AXScanner.frontmostAppName,
            windowTitle: AXScanner.focusedWindowTitle)
    }

    /// Presses the control the user was just shown.
    private func press() {
        guard let target = lastMarked else { return }

        // Same application, or nothing. A marker they saw in Finder is not
        // permission to press something of the same name in Mail.
        let now = AXScanner.frontmostAppName
        guard lastMarkedApp == nil || lastMarkedApp == now else {
            speak("That was back in \(lastMarkedApp ?? "another app"). "
                + "Switch to it and ask me again.")
            state = .idle
            return
        }

        guard Settings.shared.mayPress else {
            speak("I am not set up to click things. Turn that on in settings if you want it.")
            state = .idle
            return
        }
        if AXScanner.press(labelled: target.label) {
            lastMarked = nil
            lastMarkedApp = nil
            speak("Done.")
            // Pressing it is the user doing the step, so carry on watching for
            // what it changed rather than treating the task as over.
            answerHadTarget = true
            modelAwaitsUser = true
            awaitScreenChange()
        } else {
            speak("That one will not take a click from me. You will have to press it.")
        }
        state = .idle
    }

    /// Asks the model about the screen as it is now.
    ///
    /// - Parameter heard: what to show in the log. A follow-up Goo asked itself
    ///   is not something the user said, and should not look like it was.
    ///   - midTask: whether anything was in flight when this was asked, read
    ///     before a fresh question reset it. Goo's own follow-ups pass true:
    ///     a screen-changed turn is mid-task by construction.
    private func send(transcript: String, heard: String, midTask: Bool = true) {
        filter = ResponseStreamFilter()
        sentences = SentenceBuffer()
        segments = []
        holdingForSteps = false
        sawFirstToken = false
        abandonedTurn = false
        cancelledTurn = false
        capturedContext = nil
        pendingMarks = []
        // With the marks, or the next run's measurement starts at a clock
        // reading belonging to a run that was thrown away.
        pendingMarksSince = nil
        markOverlay.hide()

        // A result is now owed, and it takes its place at the back of the
        // queue. Reserved here rather than after the send below, because the
        // send is on the far side of taking a picture of the screen: a barge
        // landing in that gap is talking over *this* turn, and needs a slot of
        // this turn's to mark.
        resultsOwed.append(false)

        let appName = AXScanner.frontmostAppName
        let windowTitle = AXScanner.focusedWindowTitle
        currentTurn = log.startTurn(heard: heard, appName: appName, windowTitle: windowTitle)
        overlay.hide()

        // Whether to look at all. With the coding agent's scaffolding gone
        // the picture is most of what a turn costs, and a good share of
        // questions — the time somewhere, a thank you — cannot be about the
        // screen at all.
        //
        // The guards matter more than the predicate. Anything Goo is in the
        // middle of is about the screen by definition, whatever the words
        // sound like: a walkthrough step, a follow-up it is watching for, a
        // "yes" that answers Goo's own question. Being mid-task is not a
        // sentence Goo can parse out of eight words.
        // Rule and guards together, and kept apart in what they report: the
        // rule is a judgement about language, the guards are facts about the
        // moment, and a log holding only their OR cannot say which one spoke.
        let decision = CaptureDecision.of(
            transcript: transcript, midTask: midTask,
            walkthroughOpen: self.walkthrough != nil,
            watching: self.watcher.isWatching,
            hasMarker: self.lastMarked != nil)
        let ruleWantsScreen = decision.ruleWantsScreen
        let wantsScreen = decision.wantsScreen

        Task { @MainActor in
            // The picture and the accessibility tree are two readings of the
            // same instant and neither needs the other, so they are taken
            // together. Done in sequence the walk was a hundred milliseconds
            // of waiting after the shutter had already closed.
            //
            // A withheld picture is not a capture thrown away: the shutter is
            // never opened, so the time goes too.
            async let picture = wantsScreen ? ScreenCapturer.capture() : nil
            let screen = self.readScreen()
            let privateInFront = AXScanner.frontmostIsPrivate

            let capture = await picture
            self.pictureFrame = capture?.frame
            // Read after the shutter, not before: the capture itself takes long
            // enough that the two can disagree.
            self.capturedContext = ScreenContext(
                app: AXScanner.frontmostAppName,
                windowTitle: AXScanner.focusedWindowTitle)
            // Spelled out again unless this same model context has already
            // been given this same app's list and is still there to be read.
            //
            // A backend that is not up counts as no context at all: the send
            // below would start a fresh, empty one, and its id names that only
            // afterwards — so nothing sent to the last one can be referred
            // back to.
            let live: AssistantBackend? =
                self.session?.isRunning == true ? self.session : nil
            let repeatMenus = self.menuMemory.mustRepeat(
                app: appName,
                contextID: live?.contextID,
                keepsWholeConversation: live?.keepsWholeConversation == true,
                wantsGuidance: Prompt.wantsGuidance(transcript))

            // Whether the model already has this picture. Taken and compared
            // either way — the frame is what marks are mapped back through —
            // but a picture identical to the last one in this same context is
            // not sent twice. Every doubt sends it; see `FrameGate`.
            let controls = FrameGate.controls(
                windowTitle: windowTitle, elements: screen.elements,
                focus: AXScanner.focusedElementState())
            let gate: FrameGate.Verdict? = capture.map {
                self.frameGate.verdict(
                    thumbnail: $0.thumbnail, frame: $0.frame, app: appName, controls: controls,
                    contextID: live?.contextID,
                    keepsWholeConversation: live?.keepsWholeConversation == true,
                    wantsGuidance: Prompt.wantsGuidance(transcript),
                    enabled: Settings.shared.screenshotOnlyWhenChanged)
            }
            let reusePicture = gate == .reuse
            let shot = reusePicture ? nil : capture?.image

            let prompt = Prompt.compose(
                context: ScreenBriefing.build(
                    appName: appName, windowTitle: windowTitle, frame: capture?.frame,
                    elements: screen.elements, menus: screen.menus,
                    otherWindows: screen.otherWindows, outOfView: screen.outOfView,
                    canReadControls: Permission.accessibility.isGranted,
                    previousApp: self.lastTurnApp,
                    pictureWithheld: !wantsScreen, repeatMenus: repeatMenus,
                    privateAppInFront: privateInFront,
                    hiddenApps: capture?.hidden ?? [],
                    pictureReused: reusePicture),
                transcript: transcript,
                briefing: self.ledger.briefing)
            self.lastTurnApp = appName

            // What the turn is made of, recorded beside what it cost. A token
            // count on its own can be read and not acted on; these say which
            // part of the text to go after when the count grows, and they are
            // taken here because `prompt` is the exact string about to go up.
            if let turn = self.currentTurn {
                self.log.update(turn) {
                    $0.contextBytes = prompt.utf8.count
                    $0.elementCount = screen.elements.count
                    $0.menuCount = screen.menus.count
                    $0.screenshotSent = shot != nil
                    $0.screenshotWanted = ruleWantsScreen
                    $0.pictureGate = gate?.rawValue
                    $0.pictureWidth = capture.map { Int($0.frame.width) }
                    $0.pictureHeight = capture.map { Int($0.frame.height) }
                    $0.pictureBytes = shot?.count
                    // Which private apps were cut out, so the dashboard can
                    // show it working. Nil when nothing was.
                    let hidden = capture?.hidden ?? []
                    $0.privateAppsHidden = hidden.isEmpty ? nil : hidden
                    // Nil rather than false when the screen had no menus:
                    // "did not list them" and "had none to list" are
                    // different turns, and the saving is a ratio over the
                    // ones that had them.
                    $0.menusListed = screen.menus.isEmpty ? nil : repeatMenus
                }
            }

            self.turnSentAt = Date()
            // On a backend that answers one question at a time, this next line
            // is where every outstanding turn dies.
            if self.session?.sendCancelsOutstandingTurn == true {
                self.forgetOwedResultsCancelledBySending()
            }
            let sent = self.session?.send(text: prompt, screenshot: shot) ?? false
            // Written down here and not where the briefing was composed: the
            // list counts as sent only once it has gone, and `send` is also
            // where a dead process is replaced, so the context it landed in is
            // the one to name — read back out of the backend after the write,
            // not before it.
            if sent, repeatMenus, !screen.menus.isEmpty, let session = self.session {
                self.menuMemory.sent(app: appName, contextID: session.contextID)
            }
            // The same rule for the picture: it counts as the model's only
            // once it has gone, and in the context the send landed in.
            if sent, let capture, let session = self.session {
                if reusePicture {
                    self.frameGate.reused()
                } else {
                    self.frameGate.sent(
                        thumbnail: capture.thumbnail, frame: capture.frame, app: appName,
                        controls: controls, contextID: session.contextID)
                }
            }
            if !sent {
                // Nothing went out, so nothing is coming back. The slot
                // reserved above has to be given back, or it sits at the front
                // of the queue forever and answers, wrongly, for some later
                // turn's result — the same ratchet the counter this replaced
                // was thrown out for.
                //
                // The back of the queue, not a slot proved to be this turn's:
                // the reservation was made a screen capture ago and the main
                // queue has been free to run since. What holds regardless of
                // which slot it is, and regardless of its flag, is that one
                // fewer result is coming than the queue is holding out for, so
                // the queue must be one shorter.
                if !self.resultsOwed.isEmpty { self.resultsOwed.removeLast() }
                self.state = .idle
                self.speaker.say("I could not reach Claude Code just then. Try again.")
            }

            // Filing the screenshot for the dashboard happens after the
            // question has gone, not before it. It was a hundred-odd kilobyte
            // write plus a sweep of the thumbnail folder sitting between the
            // user finishing their sentence and the model being asked
            // anything — work for a picture nobody looks at until later, done
            // at the one moment when everybody is waiting.
            // The picture taken, whether or not it went up: a turn that leaned
            // on the last picture still shows what was on screen.
            if let taken = capture?.image, let turn = self.currentTurn,
               let file = Thumbnails.write(png: taken) {
                self.log.update(turn) { $0.screenshotFile = file }
                Thumbnails.delete(
                    self.log.orphanedScreenshots(keepingNewest: Thumbnails.keepNewest))
            }
        }
    }

    /// Everything the model should know about the screen besides the picture.
    /// Everything Goo can read about the screen, gathered in one pass.
    ///
    /// Split from the wording of the briefing so it can be taken at the same
    /// time as the picture rather than after it.
    private func readScreen() -> (
        elements: [UIElement], menus: [UIElement],
        outOfView: [UIElement], otherWindows: [String]
    ) {
        let (elements, hidden) = AXScanner.scanFocusedWindow()
        let menus = AXScanner.menuElements()
        offeredElements = elements + menus + hidden
        return (elements, menus, hidden, AXScanner.otherWindowTitles())
    }

    // MARK: - Model output

    private func handle(_ event: ClaudeEvent) {
        switch event {
        case .sessionStarted(let id):
            sessionID = id
            publish()

        case .textDelta(let text):
            // Words belong to the oldest turn still owed a result. One stream
            // in one order means everything arriving now is that turn's, and
            // goes on being that turn's until its own `.result` comes back —
            // so its flag, not `bargedInTurn`, is what decides whether these
            // words are wanted.
            //
            // `bargedInTurn` used to stand here and could not: it is cleared
            // the moment the user's own words go out, roughly two seconds
            // after the trigger and often much longer, while the turn they
            // talked over is still streaming. Every delta after that point was
            // spoken over them, appended to the new turn's filter and
            // sentences, and written into the new turn's answer. An answer
            // long enough to be worth interrupting is routinely still coming
            // back by then, so this was the remaining path by which the old
            // answer got read over the user — the one thing the whole feature
            // is for.
            //
            // An empty queue means nothing is outstanding and these words
            // belong to nobody; they pass, exactly as they did before.
            guard resultsOwed.first != true else { return }
            // Below the ownership check, because the first delta of a turn
            // that is being swallowed must not claim the *next* turn's
            // `firstTokenSeconds`, and must not be able to declare it
            // abandoned. Still above the flags below, because it is what sets
            // `abandonedTurn`, and the delta that discovers the screen has
            // moved on has to be dropped by the same guard it trips.
            noteFirstToken()
            guard !abandonedTurn, !cancelledTurn else { return }
            for segment in filter.append(text) {
                segments.append(segment)
                switch segment {
                case .text(let chunk):
                    // A chunk that is only whitespace — the newline the model
                    // put between two markers — is not words starting again,
                    // and must not break a run of marks in two.
                    if !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        flushPendingMarks(because: .prose)
                    }
                    // Only the first step is spoken as it streams. The rest wait
                    // until the user has done this one.
                    guard !holdingForSteps else { continue }
                    for sentence in sentences.append(chunk) {
                        speak(sentence)
                    }

                case .awaitUser:
                    // <next> gates whatever the model writes after it on the
                    // user having acted, so a mark before this point and a
                    // mark after it are not one set — the same split
                    // Walkthrough.steps makes once the full answer is in.
                    // Flushing here keeps the live buffer agreeing with it,
                    // instead of drawing the far side of the gate early and
                    // then a second time when the walkthrough reaches it.
                    flushPendingMarks(because: .next)

                case .point(let point):
                    if let turn = currentTurn {
                        log.update(turn) { $0.points.append(point) }
                    }
                    guard !holdingForSteps else { continue }
                    if pendingMarks.isEmpty { pendingMarksSince = Date() }
                    pendingMarks.append(point)
                }
            }

        case .result(let text, let isError, let usage, _):
            // One result, one slot, whichever arm below then deals with it.
            // Taken here rather than inside the arms so that it cannot be
            // missed by one of them: an arm that consumed a result without
            // taking its slot would leave the queue permanently one turn
            // behind the stream, and every later result would be read against
            // the wrong turn's flag.
            let wasBargedInOn = takeOwedResult()

            // An interrupted turn finishing its round trip. Nothing of it is
            // said: the audio was cut mid-sentence when the user started
            // talking, and the rest of the answer arriving late is the thing
            // this whole feature exists to prevent.
            //
            // Checked before `cancelledTurn` and `abandonedTurn`, not after,
            // because the three describe different turns. `send()` clears
            // those two on every turn, so they always speak for the newest
            // one, while the slot just taken speaks for the oldest one still
            // outstanding. When both are set at once — escape pressed after a
            // barge-in has already sent the user's words — this result is the
            // interrupted turn's and the escape belongs to the turn behind it,
            // which has not come back yet and must keep its flag.
            if wasBargedInOn {
                // Safe to close out `currentTurn`'s own bookkeeping only when
                // it still names the interrupted turn — true exactly when
                // `bargedInTurn` is still set, since that only clears inside
                // `sendBargedInTurn()` in the same breath as `send()` moves
                // `currentTurn` on. When it has already moved on, leave both
                // alone; there is no reachable reference to the old turn's id
                // left to close out.
                if bargedInTurn, let turn = currentTurn, let sent = turnSentAt {
                    log.update(turn) {
                        $0.totalSeconds = Date().timeIntervalSince(sent)
                        // Written wherever the turn is closed out, not once at the
                        // top of the case: the result being closed out is not always
                        // `currentTurn`, and a cost recorded against the wrong turn
                        // is worse than one not recorded at all.
                        $0.usage = usage
                    }
                    currentTurn = nil
                    turnSentAt = nil
                }
                return
            }

            // Called off while it was still coming back. The answer is filed
            // and the turn closed, but nothing is said and nothing is pointed
            // at — and no fresh question is asked, which is the difference
            // between this and having moved on.
            if cancelledTurn {
                cancelledTurn = false
                if let turn = currentTurn, let sent = turnSentAt {
                    log.update(turn) {
                        $0.totalSeconds = Date().timeIntervalSince(sent)
                        $0.usage = usage
                    }
                }
                currentTurn = nil
                turnSentAt = nil
                state = .idle
                return
            }

            // Given up on partway through. Say nothing about the old screen and
            // look at the new one — the user is mid-task and waiting, and a
            // correct answer a moment late beats a wrong one on time.
            if abandonedTurn {
                abandonedTurn = false
                if let turn = currentTurn, let sent = turnSentAt {
                    log.update(turn) {
                        $0.totalSeconds = Date().timeIntervalSince(sent)
                        $0.usage = usage
                    }
                }
                send(transcript: Prompt.screenChanged, heard: "— they moved on —")
                return
            }

            let tail = filter.flush()
            if !tail.isEmpty { segments.append(.text(tail)) }
            flushPendingMarks(because: .end)
            if !holdingForSteps {
                for sentence in sentences.append(tail) {
                    speak(sentence)
                }
                if let last = sentences.flush() {
                    speak(last)
                }
            }
            beginWalkthroughIfNeeded()
            if isError {
                // What went wrong, and what to do about it: signed out, out of
                // allowance, offline and overloaded each have a different fix.
                speak(ClaudeFailure(errorText: text).spoken(from: text))
            }
            if let turn = currentTurn, let sent = turnSentAt {
                log.update(turn) {
                    $0.totalSeconds = Date().timeIntervalSince(sent)
                    $0.usage = usage
                }
            }
            currentTurn = nil
            turnSentAt = nil
            if case .thinking = state {
                // Nothing was spoken at all; do not leave the state stuck.
                state = .idle
            }

        // The talk session runs with its tools switched off — `--tools ""`
        // when `disablesTools` is set, every one of them denied otherwise —
        // so neither of the tool events can arrive here. `toolCall` is
        // listed rather than defaulted for the reason this switch has no
        // `default` at all: a new event should make somebody decide, and the
        // decision for this one is that the assistant does not use tools.
        case .toolUse, .toolCall, .unknown:
            break
        }
    }

    /// Takes the oldest result the CLI still owes, and says whether the user
    /// talked over the turn it belongs to.
    ///
    /// A result nobody is expecting — a stray, or a duplicate — answers
    /// `false`, which is also the answer for a turn nobody barged in on, and
    /// is the only safe one either way: swallowing an unexpected result would
    /// silence a turn that has every right to be spoken.
    private func takeOwedResult() -> Bool {
        guard !resultsOwed.isEmpty else { return false }
        return resultsOwed.removeFirst()
    }

    /// The backend is being taken away under whatever it was doing. Every turn
    /// still in flight dies with the process, so the results they were owed
    /// are never coming; left queued, they would be spent on later turns.
    private func forgetOwedResults() {
        resultsOwed.removeAll()
    }

    /// Asking again on a backend that answers one question at a time cancels
    /// the question it was still working on, so nothing queued ahead of the
    /// turn now going out can ever be answered. Only that turn's own slot, at
    /// the back, is still owed anything.
    ///
    /// Done at the moment of the send rather than when the slot was reserved,
    /// which is a whole screen capture earlier: for those milliseconds the
    /// older turns are still live and can still deliver results of their own,
    /// and each of those has to find its own flag waiting for it. Dropping
    /// them early would hand an interrupted turn's result the new turn's flag,
    /// and speak it over the user — the one thing this is all for.
    private func forgetOwedResultsCancelledBySending() {
        guard let newest = resultsOwed.last else { return }
        resultsOwed = [newest]
    }

    private func noteFirstToken() {
        guard !sawFirstToken, let turn = currentTurn, let sent = turnSentAt else { return }
        sawFirstToken = true
        log.update(turn) { $0.firstTokenSeconds = Date().timeIntervalSince(sent) }
        // Words coming back is proof the backend is well, so the allowance for
        // bringing it up again is spent per incident rather than per session.
        // Without this, one recovery at breakfast meant no recovery all day.
        backendRestarts = 0

        // The first word coming back is the last moment to notice that the
        // answer is about a screen that no longer exists. Checked here rather
        // than at the end, because by the end the first sentence has been said.
        guard let captured = capturedContext, !AXScanner.frontmostIsGoo else { return }
        let now = ScreenContext(
            app: AXScanner.frontmostAppName,
            windowTitle: AXScanner.focusedWindowTitle)
        guard Staleness.hasMovedOn(from: captured, to: now, retriesUsed: staleRetries)
        else { return }

        abandonedTurn = true
        staleRetries += 1
        log.update(turn) { $0.answer = "— they had already moved to \(now.app) —" }
    }

    // MARK: - Walkthroughs

    /// What made a buffered set of marks go to the screen.
    ///
    /// Recorded because the wait is not the same in each case and the
    /// difference is the open question. Prose is the expensive one: the marks
    /// sit there until the model produces the sentence that follows them,
    /// measured once at 942ms, and that is the shape a walkthrough has. The
    /// other two are ends — a `<next>` gate or the stream finishing — and wait
    /// on nothing.
    enum FlushReason: String {
        case prose
        case next
        case end
    }

    /// Draws whatever marks have piled up, and stops the answer there.
    private func flushPendingMarks(because reason: FlushReason) {
        guard !pendingMarks.isEmpty else { return }
        if let since = pendingMarksSince {
            Log.ui.notice("""
                marks buffered \(Int(Date().timeIntervalSince(since) * 1000), privacy: .public)ms \
                count=\(self.pendingMarks.count, privacy: .public) \
                by=\(reason.rawValue, privacy: .public)
                """)
        }
        pendingMarksSince = nil
        let batch = pendingMarks
        pendingMarks = []
        if let last = sentences.flush() { speak(last) }
        mark(batch)
        holdingForSteps = true
    }

    /// Marks a set: each is put on a real control where there is one, the orb
    /// flies to the middle of them and bursts, and the shapes bloom.
    private func mark(_ raw: [Mark]) {
        let resolved: [ResolvedMark] = raw.map { asked in
            // The model measures on the picture it was shown; the screen is
            // somewhere else entirely.
            var onScreen = asked
            if let frame = pictureFrame {
                if let w = asked.width, let h = asked.height {
                    let rect = frame.screenRect(fromModel: asked.x, asked.y, w, h)
                    onScreen = Mark(x: rect.x + rect.width / 2,
                                    y: rect.y + rect.height / 2,
                                    width: rect.width, height: rect.height,
                                    shape: asked.shape, label: asked.label)
                } else {
                    let (x, y) = frame.screenPoint(fromModel: asked.x, asked.y)
                    onScreen = Mark(x: x, y: y, shape: asked.shape, label: asked.label)
                }
            }
            return PointSnap.resolve(onScreen, to: offeredElements)
        }

        // Where every mark actually landed, and what decided it.
        //
        // A mark in the wrong place is the one failure a user can see and the
        // log could not explain: `marks shown gen=1 marks=1` says a set was
        // drawn and nothing about whether it was drawn anywhere sensible.
        // What separates the cases is the source — accessibility is where a
        // control really is, extents are where the model thought it was, and
        // none is a bare point wearing a box's label — together with what the
        // model asked for, so its numbers can be compared against the screen's.
        for (asked, landed) in zip(raw, resolved) {
            let rect = landed.rect.map {
                "\(Int($0.x)),\(Int($0.y)) \(Int($0.width))x\(Int($0.height))"
            } ?? "no rectangle"
            Log.ui.notice("""
                mark "\(asked.label, privacy: .public)" \
                asked=\(Int(asked.x), privacy: .public),\(Int(asked.y), privacy: .public) \
                size=\(asked.width.map { String(Int($0)) } ?? "—", privacy: .public)x\
                \(asked.height.map { String(Int($0)) } ?? "—", privacy: .public) \
                landed=\(rect, privacy: .public) \
                from=\(landed.source.rawValue, privacy: .public)
                """)
        }

        guard let first = resolved.first else { return }
        // A set names no single "it": pressing requires one unambiguous
        // target, which only a lone mark is. "Here are the three parts"
        // instructs nothing, and clicking whichever one the model happened
        // to write first would be pressing a control nobody pointed at.
        lastMarked = resolved.count == 1 ? first.mark : nil
        lastMarkedApp = AXScanner.frontmostAppName

        markOverlay.show(resolved, hold: MarkHold.seconds(for: resolved))

        // The orb goes to the middle of the set and bursts there; it is the
        // source of the marks without pretending to be one of them.
        let centreX = resolved.reduce(0.0) { $0 + $1.mark.x } / Double(resolved.count)
        let centreY = resolved.reduce(0.0) { $0 + $1.mark.y } / Double(resolved.count)
        let centre = CGPoint(x: centreX, y: centreY)

        // MarkOverlay captions every mark it is handed, rectangle or not, so
        // firing the pill alongside it would say the same label twice.
        //
        // The one case it is still right for is a lone mark that resolved to
        // nothing. There is no extent to outline and no set to stay numbered
        // with, and the ring flying to the spot says where better than a
        // caption floating beside it does. A set gets its captions instead:
        // the ring can only be in one place, and picking whichever mark came
        // first would point at a control nobody asked about.
        if resolved.count == 1, first.rect == nil {
            overlay.point(at: first.mark)
        }
        if Settings.shared.hudEnabled {
            hud.point(at: centre)
        }
        if Settings.shared.moveCursor {
            pilot.glide(to: CGPoint(x: first.mark.x, y: first.mark.y))
        }
    }

    /// Turns a multi-step answer into a paced walkthrough. The first step has
    /// already been delivered while the answer streamed.
    private func beginWalkthroughIfNeeded() {
        let steps = Walkthrough.steps(from: segments)
        // A shortcut is a hand-off too. "Press command E" gives the user
        // something to go and do just as squarely as a marker does, and Goo now
        // prefers saying one — so judging on markers alone would stop the
        // follow-through on the very instructions it gives most readily.
        let spoken = segments.compactMap {
            if case .text(let chunk) = $0 { return chunk } else { return nil }
        }.joined()
        answerHadTarget = steps.contains { $0.target != nil }
            || KeyEquivalent.appears(in: spoken)
        modelAwaitsUser = Walkthrough.awaitsUser(segments)
        if let turn = currentTurn {
            log.update(turn) { $0.awaitedUser = self.modelAwaitsUser }
        }
        // Pointing at the same control twice running means the screen moved but
        // the task did not.
        guidance.noteTarget(steps.compactMap(\.target).first)

        guard steps.count > 1 else {
            // A single step is the common case, because the model is told to
            // stop at the action it cannot see past. Goo keeps watching anyway.
            walkthrough = nil
            awaitScreenChange()
            return
        }
        let walk = Walkthrough(steps: steps, builtFor: capturedContext)
        walk.advance()
        walkthrough = walk
        awaitProgress()
    }

    /// Waits for the screen to change before saying the next thing.
    private func awaitProgress() {
        guard walkthrough?.current != nil else {
            walkthrough = nil
            awaitScreenChange()
            return
        }
        watcher.onChange = { [weak self] in self?.deliverNextStep() }
        watcher.start()
    }

    /// Keeps an eye on the screen after Goo has pointed at something, so it can
    /// carry on by itself once the user has done it.
    private func awaitScreenChange() {
        watcher.stop()
        let following = Settings.shared.autoFollow && guidance.shouldFollowUp(
            modelAwaitsUser: modelAwaitsUser,
            answerHadTarget: answerHadTarget,
            userAskedForSteps: askedForSteps)
        if let turn = currentTurn {
            log.update(turn) { $0.keptWatching = following }
        }
        guard following else { return }

        // Watching while Goo is still talking makes it interrupt itself: its own
        // pointing animation settles, the screen registers as changed, and the
        // next step arrives over the top of the current one.
        watchWhenQuiet = true
        if !speaker.isSpeaking { armWatcherAfterSettle() }
    }

    /// Starts watching once Goo has stopped talking and the screen has settled.
    private func armWatcherAfterSettle() {
        guard watchWhenQuiet else { return }
        watchWhenQuiet = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.guidance.isFollowing, self.walkthrough == nil else { return }
            self.watcher.onChange = { [weak self] in self?.continueGuidance() }
            self.watcher.start()
        }
    }

    private func continueGuidance() {
        // Goo's own dashboard coming forward is not the user making progress.
        guard !AXScanner.frontmostIsGoo else {
            watchWhenQuiet = true
            armWatcherAfterSettle()
            return
        }
        guidance.spendFollowUp()
        send(transcript: Prompt.screenChanged, heard: Turn.screenChangedHeard)
    }

    private func deliverNextStep() {
        guard let walk = walkthrough, let step = walk.current else {
            walkthrough = nil
            awaitScreenChange()
            return
        }

        // The rest of the answer was written about a screen that is no longer
        // there. Saying it anyway is where Goo's repeating came from: the user
        // has moved on, and hears an instruction for the window they left.
        //
        // Both readings of "moved on" end here. If they did what was asked and
        // the app changed because of it, the next step still has to be measured
        // against the new window; if they went somewhere unrelated, there is
        // nothing to carry on with. The model can tell those apart from one
        // look, and Goo cannot tell them apart at all.
        let now = ScreenContext(
            app: AXScanner.frontmostAppName, windowTitle: AXScanner.focusedWindowTitle)
        if !AXScanner.frontmostIsGoo,
           !walk.stillApplies(in: now) || !stillOnScreen(step) {
            walkthrough = nil
            watcher.stop()
            markOverlay.hide()
            guard guidance.isFollowing else { return }
            guidance.spendFollowUp()
            send(transcript: Prompt.screenChanged, heard: Turn.screenChangedHeard)
            return
        }

        speak(step.spoken)
        if !step.targets.isEmpty {
            mark(step.targets)
        }
        walk.advance()
        // Give the synthesizer a beat before watching again, so Goo's own
        // marker does not read as the user making progress.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.walkthrough != nil else { return }
            self.awaitProgress()
        }
    }

    /// Whether a step's control is still there to be pointed at.
    ///
    /// A label that has gone means the coordinates behind it are pointing at
    /// whatever happens to occupy that spot now, which is worse than not
    /// pointing at all.
    private func stillOnScreen(_ step: WalkStep) -> Bool {
        step.stillOnScreen(givenLabels: AXScanner.focusedWindowElements().map(\.label))
    }

    func endWalkthrough() {
        watcher.stop()
        walkthrough = nil
    }

    /// The user reaching for the hotkey means they are driving again.
    private func stopFollowing() {
        lastTurnApp = nil
        lastMarked = nil
        lastMarkedApp = nil
        ledger.clear()
        watcher.stop()
        walkthrough = nil
        watchWhenQuiet = false
        guidance.stop()
    }

    func speak(_ text: String) {
        guard !text.isEmpty else { return }
        ledger.record(spoken: text, target: segments.compactMap {
            if case .point(let tag) = $0 { return tag.label } else { return nil }
        }.last)
        if let turn = currentTurn {
            log.update(turn) { existing in
                existing.answer += (existing.answer.isEmpty ? "" : " ") + text
            }
        }
        state = .speaking
        speaker.say(text)
    }

    // MARK: - Pointer companion

    private func refreshHUD() {
        // Before the setting, not after it. What follows this line draws an
        // orb; `settleWhileIdle` does not draw anything, and a toggle that
        // reads "Show the pointer companion" has no business deciding when
        // the audio path is corrected or when a stale conversation is
        // replaced.
        //
        // It was after it. The cost of that was written down here and left
        // as an open question — with the HUD off, neither the recycle nor
        // the settle ever ran, so the mic correction was paid between the
        // chord and the first word instead of in dead time, and a session
        // went on growing past the 24 turns `isWorthRecycling` exists to
        // cap. "Nobody has run with the HUD off long enough to say what that
        // feels like" is not a thing to find out by shipping it: a cosmetic
        // setting silently holding two pieces of housekeeping is the same
        // shape as a guard that was really a constant, which cost this
        // project two hundred turns once already.
        if case .idle = state { settleWhileIdle() }

        guard Settings.shared.hudEnabled else {
            hud.hide()
            return
        }
        switch state {
        case .idle:
            hud.setLevel(0)
            // Whether a resting orb is drawn is the HUD's call now (see
            // `OrbPresence`): under Always, the default, it stays; under Only
            // when I call Goo it goes a couple of seconds after the turn, and
            // the menu bar and notch mark are what say Goo is alive. A
            // walkthrough in progress stays either way.
            hud.show(guidance.isFollowing || watcher.isWatching ? .following : .resting)
        case .listening:
            hud.show(.listening)
        case .thinking:
            hud.show(.thinking)
        case .speaking:
            hud.show(.speaking)
        }
    }

    /// The CLI going away mid-session used to be silent.
    ///
    /// Which is the worst way for it to fail: the hotkey still works, Goo still
    /// listens, and then nothing happens — indistinguishable from Goo having
    /// ignored you, and the transcript records a question with no answer. It
    /// comes back on its own once, because a process that died from a bad
    /// update or an OOM will usually start; if that does not take, it says so
    /// out loud, since that is the only channel the user is actually attending
    /// to.
    private func handleBackendLoss(status: Int32) {
        // Whatever the backend died of and whoever killed it, the turns it was
        // carrying died with it, so this comes before the question of whether
        // the death is worth reacting to. A clean exit is Goo shutting the
        // process down on purpose — and it can still be shut down with a turn
        // in flight, which would leave a slot in the queue that nothing will
        // ever arrive to take.
        forgetOwedResults()

        // A clean exit is Goo shutting it down on purpose.
        guard status != 0, !isQuitting else { return }

        if backendRestarts < 1 {
            backendRestarts += 1
            guard session?.start() == true else { return announceBackendLoss() }
            publish()
            return
        }
        announceBackendLoss()
    }

    private func announceBackendLoss() {
        state = .idle
        // The process died twice and took its reason with it — stderr is not
        // kept — so this cannot say which of the causes it was. It names the
        // ones that are the user's to fix before the one that is Goo's.
        speaker.say("I have lost my connection to Claude Code. "
            + "Check that you are online and signed in, then restart the session from the panel.")
    }

    /// Starts the conversation again once it has grown long, in a gap when
    /// nobody is waiting.
    ///
    /// Never while following someone: guidance is exactly when a two second
    /// pause would be felt, and exactly when Goo is most useful.
    private func recycleSessionIfStale() {
        guard let session, session.isWorthRecycling,
              !guidance.isFollowing, walkthrough == nil, !watcher.isWatching
        else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            // Still worth recycling, asked again a second later. Nothing
            // deduplicates these blocks, and `refreshHUD` is called from
            // `state`'s `didSet`, which fires on every assignment rather than
            // on every change — so two assignments inside this second queue
            // two of these, and without this clause the second one would
            // recycle the conversation the first one had just created,
            // throwing away a fresh context and a warm process. `recycle`
            // resets `turnsTaken`, so asking again is the whole fix.
            //
            // Found in review of the commit that moved this call out from
            // behind `hudEnabled`: the stacking was always possible, and that
            // commit is what made it reachable with the HUD off as well.
            guard let self, session.isWorthRecycling,
                  case .idle = self.state, !self.guidance.isFollowing
            else { return }
            // Idle is not the same as nothing outstanding: escape while
            // thinking, or a barge-in the user then said nothing into, both
            // leave a turn unanswered and the state back at `.idle`. The
            // restart kills those turns like any other.
            self.forgetOwedResults()
            session.recycle()
            self.publish()
        }
    }

    /// The housekeeping that belongs in dead time, done whether or not there
    /// is an orb to draw.
    ///
    /// Both of these pay their cost where nobody is waiting, which is the
    /// whole claim: `settle()` blocks the main thread for a measured 55 to
    /// 562ms — the high end twice what it was written against, and past the
    /// 400ms budget in `waitForTheDeviceToComeBack` — and a session recycle
    /// spends a couple of seconds starting a process. Neither is anything to
    /// pay in front of somebody, and idle is when there is nobody to pay it
    /// in front of.
    ///
    /// Only at `.idle`, which is where they were before and for the same
    /// reason. `refreshHUD` runs on every state change, so this is the end
    /// of a turn rather than a loop.
    private func settleWhileIdle() {
        recycleSessionIfStale()
        speech.settle()
    }

    /// Keeps the notch panel showing what Goo is doing.
    private func refreshNotch() {
        let busy: Bool
        let caption: String
        switch state {
        case .idle:
            busy = false
            caption = ""
        case .listening:
            busy = true
            caption = liveCaption.isEmpty ? "Listening…" : liveCaption
        case .thinking:
            busy = true
            caption = "Thinking…"
        case .speaking:
            busy = true
            caption = spokenSentence.isEmpty ? "Speaking…" : spokenSentence
        }
        notch.setBusy(busy, caption: caption)
    }

    // MARK: - Dashboard

    private func writeDiagnostics() {
        Diagnostics.hotkeyMonitorArmed = Permission.accessibility.isGranted
        Diagnostics.write(
            state: stateDescription,
            sessionRunning: session?.isRunning ?? false,
            voice: speaker.currentVoiceName)
    }

    func publish() {
        model.turns = log.turns
        model.conversations = log.conversations()
        model.currentConversationID = log.currentConversation
        model.agentRuns = Edition.current.shown(log.agentRuns)
        model.stateText = stateDescription
        model.sessionRunning = session?.isRunning ?? false
        model.sessionID = sessionID
        model.medianFirstToken = log.medianFirstToken
        // Counted apart, because they answer different questions. Controls are
        // what Goo can point at here; menu entries are mostly shortcuts it can
        // recite, and adding them to the count would say a window is readable
        // when it is not.
        let menus = offeredElements.filter { $0.role.hasPrefix("AXMenu") }
        model.controlsOffered = offeredElements.count - menus.count
        model.menusOffered = menus.count
        model.conversationTurns = session?.turnsTaken ?? 0
        model.following = guidance.isFollowing
        model.taskGoal = ledger.goal
        model.taskSteps = ledger.done
        model.permissions = Permission.allCases.map { ($0.title, $0.isGranted) }
    }

    // MARK: - Menu bar

    /// Adds or removes the menu bar item to match the displays attached now.
    /// See `MenuBarItem` for the rule; called at launch and on every display
    /// change, because a laptop docked with its lid shut loses its notch.
    private func syncStatusItem() {
        let notches = NotchPanelController.displaysHaveNotch
        let wanted = MenuBarItem.wanted(displaysHaveNotch: notches)
        if wanted, statusItem == nil {
            buildStatusItem()
            Log.ui.notice("menu bar item shown notches=\(notches, privacy: .public)")
        } else if !wanted, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            statusWave = nil
            Log.ui.notice("menu bar item removed notches=\(notches, privacy: .public)")
        }
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: StatusMarkView.preferredWidth)
        if let button = item.button {
            let wave = StatusMarkView(frame: button.bounds.insetBy(dx: 0, dy: 4))
            wave.autoresizingMask = [.width, .height]
            button.addSubview(wave)
            button.image = nil
            statusWave = wave
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        refreshStatusItem()
    }

    private func refreshStatusItem() {
        guard statusItem != nil else { return }
        switch state {
        case .idle: statusWave?.mode = .idle
        case .listening: statusWave?.mode = .listening
        case .thinking: statusWave?.mode = .thinking
        case .speaking: statusWave?.mode = .speaking
        }
        statusItem?.button?.toolTip = liveCaption.isEmpty
            ? "Goo — \(TalkChord.current.description)" : liveCaption
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        menu.addItem(disabled(stateDescription))
        if let turn = log.latestTurn {
            menu.addItem(disabled("You: \(truncate(turn.heard))"))
            if !turn.answer.isEmpty {
                menu.addItem(disabled("Goo: \(truncate(turn.answer))"))
            }
        }

        menu.addItem(.separator())
        // Only offered while there is something to stop, so the menu does not
        // carry a dead command all day.
        if isBusy {
            let stopItem = NSMenuItem(
                title: "Stop", action: #selector(stopFromMenu), keyEquivalent: "\u{1b}")
            stopItem.keyEquivalentModifierMask = []
            stopItem.target = self
            menu.addItem(stopItem)
        }

        let dashboardItem = NSMenuItem(
            title: "Open Goo…", action: #selector(openDashboard), keyEquivalent: "d")
        dashboardItem.target = self
        menu.addItem(dashboardItem)

        let settingsItem = NSMenuItem(
            title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        if NotchPanelController.notchAvailable {
            menu.addItem(disabled("Point at the notch to see what Goo is doing"))
        }

        if Settings.shared.hudEnabled {
            let orbItem = NSMenuItem(
                title: hud.hiddenByUser ? "Show the Orb" : "Hide the Orb",
                action: #selector(toggleOrb), keyEquivalent: "o")
            orbItem.keyEquivalentModifierMask = [.control, .option, .command]
            orbItem.target = self
            menu.addItem(orbItem)
        }

        let setupItem = NSMenuItem(
            title: "Setup…", action: #selector(openWelcome), keyEquivalent: "")
        setupItem.target = self
        menu.addItem(setupItem)

        let newConversation = NSMenuItem(
            title: "New Conversation", action: #selector(startNewConversation), keyEquivalent: "n")
        newConversation.target = self
        menu.addItem(newConversation)

        menu.addItem(disabled(TalkChord.current.description))
        menu.addItem(disabled("Voice: \(speaker.currentVoiceName)"))

        if !VoiceCatalog.hasNaturalVoice {
            let nudge = NSMenuItem(
                title: "Get a natural voice (free)…",
                action: #selector(openSpokenContent), keyEquivalent: "")
            nudge.target = self
            menu.addItem(nudge)
        }

        if !Permissions.missing.isEmpty {
            menu.addItem(.separator())
            let count = Permissions.missing.count
            menu.addItem(disabled(
                "\(count) permission\(count == 1 ? "" : "s") still needed — open Setup"))
        }

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Goo", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private var stateDescription: String {
        switch state {
        case .idle:
            let running = log.agentRuns.filter(\.isRunning).count
            if running > 0 { return "\(running) agent run\(running == 1 ? "" : "s") in flight" }
            return "Ready"
        case .listening(.talk): return "Listening…"
        case .listening(.dictate): return "Dictating…"
        case .thinking: return "Thinking…"
        case .speaking: return "Speaking…"
        }
    }

    /// Hides the orb until Goo is next called, or brings it back. The same
    /// thing as ⌥-clicking it; see `CursorHUD.hiddenByUser`.
    @objc private func toggleOrb() {
        // With the companion switched off there is nothing to hide, and a
        // flag set now would surprise whoever switches it back on.
        guard Settings.shared.hudEnabled else { return }
        hud.setHiddenByUser(!hud.hiddenByUser)
    }

    @objc private func stopFromMenu() {
        cancelCurrentTurn()
    }

    /// Whether there is anything to stop.
    private var isBusy: Bool {
        if case .idle = state { return guidance.isFollowing || walkthrough != nil }
        return true
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func truncate(_ text: String, limit: Int = 60) -> String {
        text.count <= limit ? text : String(text.prefix(limit)) + "…"
    }

    // MARK: - Actions

    /// A click on the Dock icon, which only exists while a window is open.
    /// The setup window if it is up — during first-run setup the dashboard
    /// has nothing to show — and the dashboard otherwise. `hasVisibleWindows`
    /// is not asked: it counts the notch panel and the orbs.
    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows flag: Bool
    ) -> Bool {
        if welcome.isVisible { welcome.show() } else { openDashboard() }
        return false
    }

    @objc private func openDashboard() {
        publish()
        dashboard.show()
    }

    /// Settings live in the Goo window's sidebar, not a window of their own
    /// (owner, 2026-09-27).
    @objc private func openSettings() {
        publish()
        dashboard.show()
        model.requestedSettingsPane = .general
    }

    /// Clears the thread on both sides: the log starts a new group, and the CLI
    /// process is restarted so the model forgets too. Everything short of this
    /// continues the same conversation.
    @objc private func startNewConversation() {
        dropAgentOffer()
        stopFollowing()
        log.startNewConversation()
        restartSession()
        speaker.say("Starting fresh.")
        state = .speaking
    }

    /// Everything "Delete history…" promises: the transcript, the kept
    /// pictures, and any talk-session files the Claude CLI left. The session is
    /// restarted so the model forgets the conversation too. Running agents are
    /// left alone; their own CLI sessions live in the user's project folders
    /// and are the user's, not Goo's.
    private func deleteHistory() {
        dropAgentOffer()
        stopFollowing()
        log.forgetHistory()
        Thumbnails.deleteAll()
        sweepSessionLeftovers()
        restartSession()
        Log.ui.notice("history deleted")
        publish()
    }

    /// Conversations deleted from the dashboard, with their pictures. When
    /// the current one goes, the session restarts too, so the model does not
    /// go on remembering a conversation the user deleted.
    private func deleteConversations(_ ids: Set<UUID>) {
        let result = log.deleteConversations(ids)
        Thumbnails.delete(result.screenshots)
        if result.deletedCurrent {
            dropAgentOffer()
            stopFollowing()
            restartSession()
        }
        Log.ui.notice("deleted \(ids.count) conversations current=\(result.deletedCurrent)")
        publish()
    }

    @objc private func openWelcome() {
        wireWelcome()
        welcome.show()
    }

    @objc private func openSpokenContent() {
        openSettingsPane(named: "Spoken Content")
    }

    private func openSettingsPane(named name: String) {
        if name == "Spoken Content" {
            NSWorkspace.shared.open(URL(
                string: "x-apple.systempreferences:com.apple.preference.universalaccess?Speech")!)
            return
        }
        guard let permission = Permission.allCases.first(where: { $0.title == name }) else { return }
        Permissions.openSettings(for: permission)
    }

    /// Rebuilds the session so a change of model, effort or answer length takes
    /// effect. Those are process arguments, not something the CLI can be told
    /// mid-conversation.
    func restartSession() {
        guard let path = cliPath ?? ClaudeCLI.resolve() else { return }
        cliPath = path
        session?.stop()
        forgetOwedResults()
        sessionID = nil
        session = Backends.make(cliPath: path, onEvent: { [weak self] in self?.handle($0) },
                                onTerminate: { [weak self] status in
                                    guard let self else { return }
                                    self.sessionID = nil
                                    self.publish()
                                    self.handleBackendLoss(status: status)
                                })
        session?.start()
        publish()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Setup

    private func wireWelcome() {
        welcome.model.onGrant = { [weak self] permission in
            Permissions.request(permission) {
                // Accessibility and screen recording cannot be granted in
                // process; the prompt only offers to open the right pane.
                if !permission.isGranted {
                    Permissions.openSettings(for: permission)
                }
                self?.welcome.model.refresh()
                self?.publish()
            }
        }
        welcome.model.onOpenVoiceSettings = { [weak self] in
            self?.openSettingsPane(named: "Spoken Content")
        }
        // The installer ships inside the app, so the button needs no copy of
        // the repository. Run in Terminal because it takes minutes and prints
        // what it is downloading, and a window somebody can watch is the
        // honest place for a 500 MB download.
        welcome.model.onInstallNeuralVoice = {
            guard let script = Bundle.main.url(forResource: "install-tts", withExtension: "sh")
            else {
                Log.ui.error("install-tts.sh is not in the app bundle")
                return
            }
            TerminalCommand.run("/bin/bash \(TerminalCommand.quoted(script.path))")
        }
        welcome.model.onNeuralInstalled = { [weak self] in
            self?.speaker.useNeuralIfChosen()
        }
        welcome.model.lastTurnID = { [weak self] in
            self?.log.turns.last?.id
        }
        // The try-it page waits for a real question, so Goo has to be up.
        welcome.model.onReachTryIt = { [weak self] in
            if let path = ClaudeCLI.resolve() { self?.start(cliPath: path) }
        }
        // This was never connected, so the button that says "Start using Goo"
        // did nothing whatsoever — the window did not even close.
        welcome.model.onFinish = { [weak self] in
            guard let self else { return }
            self.welcome.close()
            if let path = ClaudeCLI.resolve() {
                self.start(cliPath: path)
            }
        }
    }

    private func showWelcomeIfNeeded() {
        // Also when setup was left part way — above all by its own "Restart
        // Goo", after which everything may be granted but the pages have not
        // finished.
        let unfinished = UserDefaults.standard.object(forKey: WelcomeModel.pageKey) != nil
        guard !Permissions.missing.isEmpty || unfinished else { return }
        welcome.show()
    }

    /// Watches for a natural voice appearing, so downloading one takes effect
    /// without the user having to come back and choose it.
    private func startVoiceWatcher() {
        guard !VoiceCatalog.hasNaturalVoice else { return }
        voiceWatcher = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] timer in
            guard VoiceCatalog.hasNaturalVoice else { return }
            timer.invalidate()
            self?.adoptBestVoice()
        }
    }

    private func adoptBestVoice() {
        guard let best = VoiceCatalog.english.first else { return }
        let current = Settings.shared.voiceIdentifier
        let currentIsCompact = current.flatMap { identifier in
            VoiceCatalog.english.first { $0.id == identifier }?.quality
        }.map { $0 != .premium && $0 != .enhanced } ?? true
        guard currentIsCompact else { return }

        Settings.shared.voiceIdentifier = best.id
        model.voiceIdentifier = best.id
        welcome.model.refresh()
        speaker.say("Found a better voice. This is \(best.name). Much nicer.")
        state = .speaking
    }

    /// What to put in front of the user when listening would not start.
    ///
    /// Only `recognizerUnavailable` was ever named here, and everything else
    /// fell through to `localizedDescription` — which for a Swift enum is the
    /// boilerplate "The operation couldn't be completed. (Goo.SpeechInput
    /// .StartError error 0.)" and says nothing at all. It was shown for a real
    /// `engineFailed` on 2026-09-14, and the actual error — the microphone
    /// refusing to do IO — was readable only in `status.json` afterwards. The
    /// dialog is the one diagnostic guaranteed to reach whoever is standing
    /// there; it has to carry the error, not announce that there was one.
    private func describeListenFailure(_ error: Error) -> String {
        guard let start = error as? SpeechInput.StartError else {
            return error.localizedDescription
        }
        switch start {
        case .recognizerUnavailable:
            return "Speech recognition is not available. Check that Microphone and "
                + "Speech Recognition are allowed in System Settings."
        case .monoFormatUnavailable:
            return "The microphone reported a format Goo cannot read, so there was "
                + "nothing to hand the recogniser."
        case .engineFailed(let underlying):
            // Domain, code and userInfo rather than localizedDescription: the
            // one that mattered carried `false condition=canPerformIO` in
            // userInfo and nothing but a number in its description.
            let ns = underlying as NSError
            var detail = "The microphone would not start. \(ns.domain) \(ns.code)"
            let notes = ns.userInfo
                .map { "\($0.key)=\($0.value)" }
                .sorted()
                .joined(separator: ", ")
            if !notes.isEmpty { detail += "\n\n\(notes)" }
            return detail + "\n\nQuitting and reopening Goo clears it."
        }
    }

    private func notify(_ title: String, detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.runModal()
    }
}
