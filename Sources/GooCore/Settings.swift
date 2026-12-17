import Foundation

/// Who answers.
///
/// Claude Code is the default and the reason Goo exists: it runs on a
/// subscription the user already has, with no key to paste anywhere. The other
/// is for anyone who would rather nothing left their machine, or who already
/// pays for something else.
public enum Provider: String, CaseIterable, Identifiable, Sendable {
    case claudeCode
    case openAICompatible

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .openAICompatible: return "Local or OpenAI-compatible"
        }
    }
}

/// How much Goo sends of the screen.
public enum ScreenshotScope: String, CaseIterable, Identifiable, Sendable {
    /// Everything on the display the pointer is on.
    case display
    /// Only the window in front, which is faster, cheaper, sharper, and does
    /// not show Goo the rest of what is open.
    case focusedWindow

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .display: return "Whole screen"
        case .focusedWindow: return "Focused window only"
        }
    }
}

/// How much Goo says.
public enum AnswerLength: String, CaseIterable, Identifiable, Sendable {
    case brief, normal, detailed
    public var id: String { rawValue }
    public var title: String { rawValue }

    var instruction: String {
        switch self {
        case .brief:
            return "One short sentence. Under fifteen words. Say only the answer."
        case .normal:
            return "One or two short sentences. Under thirty words unless they ask for detail."
        case .detailed:
            return "Up to four sentences. Explain why, not just what, when it helps them learn."
        }
    }
}

/// Which synthesizer Goo speaks with.
public enum VoiceEngine: String, CaseIterable, Identifiable, Sendable {
    /// `AVSpeechSynthesizer` and the system voices. Instant, always available.
    case apple
    /// A local neural model. Better stress and phrasing, needs an install.
    case neural

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .apple: return "System voice"
        case .neural: return "Neural (Kokoro)"
        }
    }
}

/// Everything the user can change, persisted in `UserDefaults`.
public final class Settings {
    public static let shared = Settings()

    private enum Key {
        static let voiceIdentifier = "goo.voice.identifier"
        static let speakingRate = "goo.voice.rate"
        static let agentDirectory = "goo.agentWorkingDirectory"
        static let hudEnabled = "goo.hud.enabled"
        static let bargeInEnabled = "goo.bargeIn.enabled"
        static let talkChord = "goo.hotkey.talkChord"
        static let moveCursor = "goo.pointer.moveCursor"
        static let voiceEngine = "goo.voice.engine"
        static let neuralVoice = "goo.voice.neuralVoice"
        static let model = "goo.model"
        static let effort = "goo.effort"
        static let agentModel = "goo.agentModel"
        static let agentEffort = "goo.agentEffort"
        static let modelCatalog = "goo.modelCatalog"
        static let leanSystemPrompt = "goo.leanSystemPrompt"
        static let disableTools = "goo.disableTools"
        static let screenshotScope = "goo.screenshotScope"
        static let answerLength = "goo.answerLength"
        static let autoFollow = "goo.autoFollow"
        static let followBudget = "goo.followBudget"
        static let provider = "goo.provider"
        static let mayPress = "goo.mayPress"
        static let instantCommands = "goo.instantCommands"
        static let screenshotOnlyWhenChanged = "goo.screenshot.onlyWhenChanged"
        static let providerEndpoint = "goo.provider.endpoint"
        static let providerModel = "goo.provider.model"
        static let providerKeyPath = "goo.provider.keyPath"
        static let orbScale = "goo.orb.scale"
        static let screenshotMaxWidth = "goo.screenshot.maxWidth"
        static let orbAnchorPrefix = "goo.orb.anchor."
        static let keepVoiceProcessing = "goo.mic.keepVoiceProcessing"
        static let preferBuiltInMicrophone = "goo.mic.preferBuiltIn"
        static let privateApps = "goo.privateApps"
        static let presentingApps = "goo.presentingApps"
        static let orbVisibility = "goo.orb.visibility"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.speakingRate: 0.47,
            Key.hudEnabled: true,
            Key.bargeInEnabled: true,
            Key.moveCursor: false,
            Key.voiceEngine: VoiceEngine.neural.rawValue,
            Key.neuralVoice: "af_heart",
            Key.model: "sonnet",
            // Registered here as well as in the getter, and this is the one
            // that counts: a registered default is returned by
            // `string(forKey:)`, so the `?? .low` below never fires and a
            // change made only there does nothing at all.
            Key.effort: "low",
            Key.screenshotScope: ScreenshotScope.focusedWindow.rawValue,
            Key.answerLength: AnswerLength.normal.rawValue,
            Key.autoFollow: true,
            Key.followBudget: 60,
            // Off until `--marktest` says the answers survive it. Registered
            // rather than left to the getter's fallback, which is the trap
            // the effort key was caught in above.
            Key.leanSystemPrompt: false,
            Key.disableTools: false,
            // Full size. It was 0.6 while the drops sat in a 62pt lens; with
            // the lens gone the drops are the whole orb, and at 0.6 the big
            // one was about seven points across — too small to see.
            Key.orbScale: 1.0,
            // What every recorded turn was taken at. A setting so a smaller
            // picture can be tried against `--marktest` without a rebuild.
            Key.screenshotMaxWidth: 1100,
            Key.keepVoiceProcessing: true,
            // See `MicrophoneChoice`: on by default, because the cost it
            // avoids is a slider on the user's screen every single turn.
            Key.preferBuiltInMicrophone: true,
            // Registered, so the list is the defaults until somebody edits it
            // and exactly what they left it as afterwards. See `PrivateApps`.
            Key.privateApps: PrivateApps.defaults.map(\.bundleID),
            // Registered for the same reason. See `PresentingApps`.
            Key.presentingApps: PresentingApps.defaults.map(\.bundleID),
            // Registered, for the reason the effort key is: the getter's
            // fallback never fires once a default is registered.
            Key.orbVisibility: OrbVisibility.always.rawValue,
            // On: scrolling and switching tabs only move the view, and the
            // chords that change content still wait on `mayPress`. See
            // `InstantCommand`.
            Key.instantCommands: true,
            // On: a picture the model already has is not sent twice. Every
            // doubt sends it again; see `FrameGate`.
            Key.screenshotOnlyWhenChanged: true,
        ])
    }

    /// The Claude Code model the assistant answers with, as the CLI's own
    /// `value` for it: an alias such as `sonnet`, or a full identifier.
    ///
    /// A string, not an enum, because the list belongs to the CLI (see
    /// `ModelCatalog`). Nothing needed migrating: the old enum stored its raw
    /// values `haiku`, `sonnet`, `opus` and `fable`, and those are already
    /// valid `--model` arguments, so an existing install reads back exactly
    /// what it wrote. A value the CLI no longer offers is kept, not replaced;
    /// the picker says so.
    public var model: String {
        get {
            let stored = defaults.string(forKey: Key.model) ?? ""
            return stored.isEmpty ? "sonnet" : stored
        }
        set { defaults.set(newValue, forKey: Key.model) }
    }

    /// The model background agents run on. Empty means "the same as the
    /// assistant", which is what agents did before they had a choice.
    public var agentModel: String {
        get { defaults.string(forKey: Key.agentModel) ?? "" }
        set { defaults.set(newValue, forKey: Key.agentModel) }
    }

    /// The effort agents run at. Empty means "the same as the assistant".
    public var agentEffort: String {
        get { defaults.string(forKey: Key.agentEffort) ?? "" }
        set { defaults.set(newValue, forKey: Key.agentEffort) }
    }

    /// The models last fetched from the Claude Code CLI, or the built-in
    /// list when none ever has been. Read from the cache on every call, so
    /// it is cheap to ask for and never blocks on the CLI.
    public var modelCatalog: ModelCatalog {
        get {
            defaults.data(forKey: Key.modelCatalog).flatMap(ModelCatalog.decode)
                ?? .fallback
        }
        set { defaults.set(newValue.encoded(), forKey: Key.modelCatalog) }
    }

    /// What the assistant's process is started with: the model, and the
    /// effort clamped to what that model takes.
    public var assistantChoice: ModelCatalog.Choice {
        modelCatalog.choice(model: model, effort: effort)
    }

    /// What an agent's process is started with.
    public var agentChoice: ModelCatalog.Choice {
        modelCatalog.agentChoice(
            assistantModel: model, assistantEffort: effort,
            agentModel: agentModel, agentEffort: agentEffort)
    }

    /// Low by default.
    ///
    /// Effort buys deliberation, and deliberation is time spent before the
    /// first word is spoken. The questions Goo is asked — what is on screen,
    /// what do I press next — are not the kind that get better for being
    /// thought about longer, and the median wait before Goo said anything was
    /// two and a half seconds. Anyone who wants more can raise it in the
    /// dashboard, where it has been a control since it existed.
    /// Whether Goo may press a control when asked to in so many words.
    ///
    /// Off unless turned on. Pointing at the wrong thing wastes a moment;
    /// pressing the wrong thing does something to somebody's machine, and the
    /// two do not deserve the same default.
    public var mayPress: Bool {
        get { defaults.bool(forKey: Key.mayPress) }
        set { defaults.set(newValue, forKey: Key.mayPress) }
    }

    /// Whether Goo does simple commands itself — "scroll down", "next tab",
    /// "open Safari" — rather than asking the model. A spelled-out key chord
    /// also needs `mayPress`.
    public var instantCommands: Bool {
        get { defaults.bool(forKey: Key.instantCommands) }
        set { defaults.set(newValue, forKey: Key.instantCommands) }
    }

    /// Whether a picture identical to the last one sent in the same model
    /// context is left out, with the briefing saying so. See `FrameGate`.
    public var screenshotOnlyWhenChanged: Bool {
        get { defaults.bool(forKey: Key.screenshotOnlyWhenChanged) }
        set { defaults.set(newValue, forKey: Key.screenshotOnlyWhenChanged) }
    }

    public var provider: Provider {
        get { Provider(rawValue: defaults.string(forKey: Key.provider) ?? "") ?? .claudeCode }
        set { defaults.set(newValue.rawValue, forKey: Key.provider) }
    }

    /// Where the OpenAI-shaped endpoint lives. Defaults to Ollama's, which is
    /// what people who run models on their own machine mostly have.
    public var providerEndpoint: String {
        get { defaults.string(forKey: Key.providerEndpoint) ?? "localhost:11434" }
        set { defaults.set(newValue, forKey: Key.providerEndpoint) }
    }

    public var providerModel: String {
        get { defaults.string(forKey: Key.providerModel) ?? "llava" }
        set { defaults.set(newValue, forKey: Key.providerModel) }
    }

    /// A path to a file holding an API key, for endpoints that want one. A path
    /// rather than the key itself: preferences are a plist anything on the
    /// machine can read.
    public var providerKeyPath: String {
        get { defaults.string(forKey: Key.providerKeyPath) ?? "" }
        set { defaults.set(newValue, forKey: Key.providerKeyPath) }
    }

    /// The stored preference: one of the CLI's effort levels, as a string,
    /// which is what the old enum stored too. It may name a level the chosen
    /// model does not take; `assistantChoice` clamps it on the way to the
    /// command line and leaves this alone.
    public var effort: String {
        get {
            let stored = defaults.string(forKey: Key.effort) ?? ""
            return stored.isEmpty ? "low" : stored
        }
        set { defaults.set(newValue, forKey: Key.effort) }
    }

    /// Whether Goo's prompt replaces Claude Code's own rather than being
    /// appended to it.
    ///
    /// Worth 8,430 tokens of context on every turn of every session,
    /// measured. Off by default because the saving is certain and the
    /// behaviour is not — see `ClaudeSession.Configuration`.
    public var leanSystemPrompt: Bool {
        get { defaults.bool(forKey: Key.leanSystemPrompt) }
        set { defaults.set(newValue, forKey: Key.leanSystemPrompt) }
    }

    /// Whether the built-in tools are switched off rather than merely denied.
    ///
    /// Worth about 6,856 tokens of context a turn, measured. Goo denies all
    /// eleven already, so nothing it can do changes — only what it carries.
    public var disableTools: Bool {
        get { defaults.bool(forKey: Key.disableTools) }
        set { defaults.set(newValue, forKey: Key.disableTools) }
    }

    /// Bundle identifiers whose windows are cut out of every picture. See
    /// `PrivateApps`.
    public var privateApps: [String] {
        get { defaults.stringArray(forKey: Key.privateApps) ?? [] }
        set { defaults.set(newValue, forKey: Key.privateApps) }
    }

    /// Bundle identifiers the orb stays out of unless Goo is called. See
    /// `PresentingApps`.
    public var presentingApps: [String] {
        get { defaults.stringArray(forKey: Key.presentingApps) ?? [] }
        set { defaults.set(newValue, forKey: Key.presentingApps) }
    }

    /// Whether the pointer orb is on screen only when Goo is called, or all
    /// the time. See `OrbPresence` for the rules that hold either way.
    public var orbVisibility: OrbVisibility {
        get { OrbVisibility(rawValue: defaults.string(forKey: Key.orbVisibility) ?? "") ?? .always }
        set { defaults.set(newValue.rawValue, forKey: Key.orbVisibility) }
    }

    public var screenshotScope: ScreenshotScope {
        get {
            ScreenshotScope(rawValue: defaults.string(forKey: Key.screenshotScope) ?? "")
                ?? .focusedWindow
        }
        set { defaults.set(newValue.rawValue, forKey: Key.screenshotScope) }
    }

    public var answerLength: AnswerLength {
        get {
            AnswerLength(rawValue: defaults.string(forKey: Key.answerLength) ?? "") ?? .normal
        }
        set { defaults.set(newValue.rawValue, forKey: Key.answerLength) }
    }

    /// Whether Goo watches the screen and volunteers the next step.
    public var autoFollow: Bool {
        get { defaults.bool(forKey: Key.autoFollow) }
        set { defaults.set(newValue, forKey: Key.autoFollow) }
    }

    /// How many times it will do so before stopping.
    public var followBudget: Int {
        get { max(1, defaults.integer(forKey: Key.followBudget)) }
        set { defaults.set(max(1, newValue), forKey: Key.followBudget) }
    }

    /// Which synthesizer speaks.
    public var voiceEngine: VoiceEngine {
        get { VoiceEngine(rawValue: defaults.string(forKey: Key.voiceEngine) ?? "") ?? .neural }
        set { defaults.set(newValue.rawValue, forKey: Key.voiceEngine) }
    }

    /// Which neural voice, when the neural engine is in use.
    public var neuralVoice: String {
        get { defaults.string(forKey: Key.neuralVoice) ?? "af_heart" }
        set { defaults.set(newValue, forKey: Key.neuralVoice) }
    }

    /// The chosen voice, or nil to let Goo pick the best installed one.
    public var voiceIdentifier: String? {
        get { defaults.string(forKey: Key.voiceIdentifier) }
        set { defaults.set(newValue, forKey: Key.voiceIdentifier) }
    }

    /// How large the orb is drawn, as a fraction of the size it shipped at.
    ///
    /// Read once when the window is built, so a change takes effect on the
    /// next launch rather than under the pointer. Clamped because the orb is
    /// the only part of the interface that is always on screen: at zero there
    /// is nothing left to find it by, and a large one is a plate of light over
    /// somebody's work.
    public var orbScale: OrbGeometry.Scale {
        get { OrbGeometry.Scale(Self.clampOrbScale(CGFloat(defaults.double(forKey: Key.orbScale)))) }
        set { defaults.set(Double(Self.clampOrbScale(newValue.factor)), forKey: Key.orbScale) }
    }

    /// Whether echo cancellation stays on between turns. See
    /// `VoiceProcessingPolicy` for what turning it off costs — 433ms of a held
    /// chord, and a step in the system volume every time it flips.
    public var keepVoiceProcessing: Bool {
        get { defaults.bool(forKey: Key.keepVoiceProcessing) }
        set { defaults.set(newValue, forKey: Key.keepVoiceProcessing) }
    }

    /// Whether Goo records from the Mac's own microphone when the output is a
    /// Bluetooth headset that is also the default input. See
    /// `MicrophoneChoice` for what it buys and what it costs.
    public var preferBuiltInMicrophone: Bool {
        get { defaults.bool(forKey: Key.preferBuiltInMicrophone) }
        set { defaults.set(newValue, forKey: Key.preferBuiltInMicrophone) }
    }

    /// The width a picture is scaled to before it goes up, in pixels.
    ///
    /// Clamped at both ends. Below 640 a menu item stops being legible; above
    /// 1568 the model scales the picture down itself, so the extra pixels are
    /// upload time bought for nothing.
    public var screenshotMaxWidth: Int {
        get { Self.clampScreenshotWidth(defaults.integer(forKey: Key.screenshotMaxWidth)) }
        set { defaults.set(Self.clampScreenshotWidth(newValue), forKey: Key.screenshotMaxWidth) }
    }

    private static func clampScreenshotWidth(_ width: Int) -> Int {
        min(1568, max(640, width))
    }

    private static func clampOrbScale(_ factor: CGFloat) -> CGFloat {
        min(1.5, max(0.4, factor))
    }

    /// Where the agent orbs sit on one display.
    ///
    /// Per display, because a laptop screen and a desk monitor are different
    /// places to work and the orb belongs somewhere different on each. A
    /// display that is no longer attached simply has no entry, and the
    /// default answers — which is the same thing as falling back.
    public func orbAnchor(forDisplay id: String) -> OrbAnchor {
        defaults.string(forKey: Key.orbAnchorPrefix + id)
            .flatMap(OrbAnchor.init(stored:)) ?? .default
    }

    public func setOrbAnchor(_ anchor: OrbAnchor, forDisplay id: String) {
        defaults.set(anchor.storedValue, forKey: Key.orbAnchorPrefix + id)
    }

    /// 0 is slowest, 1 is fastest, in `AVSpeechUtterance` terms.
    public var speakingRate: Float {
        get { defaults.float(forKey: Key.speakingRate) }
        set { defaults.set(min(1, max(0, newValue)), forKey: Key.speakingRate) }
    }

    public var agentDirectory: URL {
        get {
            defaults.string(forKey: Key.agentDirectory).map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.homeDirectoryForCurrentUser
        }
        set { defaults.set(newValue.path, forKey: Key.agentDirectory) }
    }

    /// Whether anybody ever chose where agents run.
    ///
    /// The getter above falls back to the home directory, which makes a
    /// deliberate choice of `$HOME` and never having thought about it look
    /// identical — and they are not the same consent. Read as "is the key
    /// set", which is the note's own suggestion: a marker rather than an
    /// inference.
    public var agentDirectoryWasPicked: Bool {
        defaults.string(forKey: Key.agentDirectory) != nil
    }

    /// Raw value of the modifier chord that starts a turn. Holding it plus
    /// shift dictates instead, so the chord itself never contains shift.
    public var talkChordRawValue: String {
        get { defaults.string(forKey: Key.talkChord) ?? "control+option" }
        set { defaults.set(newValue, forKey: Key.talkChord) }
    }

    /// Whether Goo moves the real pointer to what it is pointing at. Off by
    /// default: the orb travelling to a target says the same thing without
    /// taking the mouse out of the user's hand.
    public var moveCursor: Bool {
        get { defaults.bool(forKey: Key.moveCursor) }
        set { defaults.set(newValue, forKey: Key.moveCursor) }
    }

    public var hudEnabled: Bool {
        get { defaults.bool(forKey: Key.hudEnabled) }
        set { defaults.set(newValue, forKey: Key.hudEnabled) }
    }

    /// Whether talking over Goo stops it.
    ///
    /// On by default, and refusable on purpose: this is the one setting that
    /// changes *when the microphone is open*. Goo listens while it speaks so it
    /// can be interrupted, and someone who would rather it did not should be
    /// able to say so — recognition stays on-device either way.
    public var bargeInEnabled: Bool {
        get { defaults.bool(forKey: Key.bargeInEnabled) }
        set { defaults.set(newValue, forKey: Key.bargeInEnabled) }
    }

    /// Where transcripts, logs, and the runtime session live.
    public static var supportDirectory: URL {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Goo", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
