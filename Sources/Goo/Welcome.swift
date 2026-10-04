import AppKit
import Combine
import SwiftUI
import GooCore

/// Setup state, refreshed while the window is open.
///
/// macOS never tells an app that a permission was granted, so the only way to
/// reflect reality is to keep asking. Polling a handful of cheap checks once a
/// second is what makes the window feel alive instead of stale.
final class WelcomeModel: ObservableObject {
    struct Row: Identifiable {
        let id: String
        let title: String
        let reason: String
        let granted: Bool
    }

    @Published var rows: [Row] = []
    @Published var claudeReady = false
    @Published var claudePath: String?
    /// Whether that CLI is signed in. Found out in the background: it is a
    /// process start, and the window refreshes every second.
    @Published var signIn: ClaudeSignIn = .unknown
    /// Screen Recording or Accessibility was granted since Goo started, and
    /// does nothing until it starts again.
    @Published var restartNeeded = false
    @Published var hasNaturalVoice = false
    /// Whether the local neural voice is on disk. Optional, and the window
    /// says so: without it Goo speaks with a macOS voice.
    @Published var neuralInstalled = KokoroVoice.isInstalled
    /// Just the keys, "⌃⌥", for sentences that say "hold".
    @Published var chordSymbols = TalkChord.current.symbols

    var onGrant: ((Permission) -> Void)?
    var onOpenVoiceSettings: (() -> Void)?
    var onInstallNeuralVoice: (() -> Void)?
    /// The neural voice finished installing while the window was open, so
    /// the speaker can switch to it without a restart.
    var onNeuralInstalled: (() -> Void)?
    var onFinish: (() -> Void)?

    private var timer: Timer?
    private var signInCheckedAt: Date?
    private var checkingSignIn = false
    /// Each permission as it was when Goo started, which is what the running
    /// process has. Taken when the model is made — with the app — rather than
    /// on the first refresh, which can come long after launch.
    private let grantedAtLaunch = Dictionary(
        uniqueKeysWithValues: Permission.allCases.map { ($0.rawValue, $0.isGranted) })

    var allGranted: Bool { rows.allSatisfy(\.granted) }

    /// The page on screen. Saved as it changes, so the pages resume where
    /// they left off after "Restart Goo".
    @Published var page: SetupPage = .welcome
    /// A question was answered while the try-it page was up.
    @Published var tried = false
    /// The newest turn in the transcript, to notice the first question asked
    /// on the try-it page.
    var lastTurnID: (() -> UUID?)?
    /// Goo has to be listening for the try-it page to mean anything.
    var onReachTryIt: (() -> Void)?
    private var turnAtTryIt: UUID?
    /// Set on arriving at a page whose job is not yet done, so granting it
    /// moves on by itself — but going Back to a done page does not bounce.
    private var advancesWhenDone = false
    static let pageKey = "setupPage"

    func granted(_ permission: Permission) -> Bool {
        rows.first { $0.id == permission.rawValue }?.granted ?? false
    }

    var state: SetupState {
        SetupState(
            hearGranted: granted(.microphone) && granted(.speechRecognition),
            seeGranted: granted(.screenRecording) && granted(.accessibility),
            restartNeeded: restartNeeded,
            claudeReady: claudeReady,
            voiceReady: neuralInstalled || hasNaturalVoice)
    }

    func go(to page: SetupPage) {
        self.page = page
        UserDefaults.standard.set(page.rawValue, forKey: Self.pageKey)
        advancesWhenDone = !SetupFlow.isDone(page, in: state)
        if page == .tryIt {
            tried = false
            turnAtTryIt = lastTurnID?()
            onReachTryIt?()
        }
    }

    func goNext() {
        if let next = SetupFlow.next(after: page, in: state) { go(to: next) } else { finish() }
    }

    func goBack() {
        if let previous = SetupFlow.previous(before: page, in: state) { go(to: previous) }
    }

    func resume() {
        go(to: SetupFlow.resume(
            saved: UserDefaults.standard.object(forKey: Self.pageKey) as? Int, in: state))
    }

    /// Done with setup: the next "Setup…" starts from the first page.
    func finish() {
        UserDefaults.standard.removeObject(forKey: Self.pageKey)
        onFinish?()
    }

    /// Moves on from a page as soon as what it asked for is granted, and
    /// notices the first question on the try-it page.
    private func followPage() {
        if advancesWhenDone, SetupFlow.isDone(page, in: state) {
            advancesWhenDone = false
            goNext()
        }
        if page == .tryIt, !tried, let newest = lastTurnID?(), newest != turnAtTryIt {
            tried = true
        }
    }

    /// Off for `--welcomeshot`, which sets the fields itself to draw states
    /// this Mac is not in.
    var polls = true

    func startPolling() {
        guard polls else { return }
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    /// Asks `claude auth status`, at most every few seconds while signed out
    /// — so signing in is noticed while the window is open — and once a
    /// minute once signed in.
    private func checkSignIn(with path: String) {
        let wait: TimeInterval = signIn.isSignedIn ? 60 : 3
        if checkingSignIn { return }
        if let at = signInCheckedAt, Date().timeIntervalSince(at) < wait { return }
        checkingSignIn = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Self.readSignIn(path: path)
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingSignIn = false
                self.signInCheckedAt = Date()
                self.signIn = result
                self.claudeReady = self.claudePath != nil && result != .signedOut
            }
        }
    }

    private static func readSignIn(path: String) -> ClaudeSignIn {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["auth", "status"]
        var env = ProcessInfo.processInfo.environment
        // Launched by launchd, so no shell PATH: the CLI's own runtime has to
        // be findable, the same reason every CLI Goo launches sets this.
        env["PATH"] = [env["PATH"], "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
            .compactMap { $0 }.joined(separator: ":")
        process.environment = env
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return .unknown }
        // An auth check can touch the network. If it hangs, this thread would
        // never return, `checkingSignIn` would stay set, and the row would sit
        // on `.unknown` — shown as ready — for the life of the app.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            if process.isRunning { process.terminate() }
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ClaudeSignIn.parse(data)
    }

    /// Starts a new copy of Goo and quits this one.
    func restart() {
        let path = Bundle.main.bundlePath
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        // After this process has gone, or the new one finds it still running
        // and `open` just brings the old one forward.
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        do { try relaunch.run() } catch {
            Log.ui.error("could not relaunch: \(error.localizedDescription)")
            return
        }
        NSApp.terminate(nil)
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        rows = Permission.allCases.map {
            Row(id: $0.rawValue, title: $0.title, reason: $0.reason, granted: $0.isGranted)
        }
        let granted = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.granted) })
        restartNeeded = RestartAdvice.needed(grantedAtOpen: grantedAtLaunch, grantedNow: granted)
        claudePath = ClaudeCLI.resolve()
        if let claudePath { checkSignIn(with: claudePath) } else { signIn = .unknown }
        // Ready means able to answer, not merely installed. Unknown counts as
        // ready: an older CLI without `auth status` should not be shown as
        // broken when it may be fine.
        claudeReady = claudePath != nil && signIn != .signedOut
        hasNaturalVoice = VoiceCatalog.hasNaturalVoice
        let neuralNow = KokoroVoice.isInstalled
        if neuralNow, !neuralInstalled { onNeuralInstalled?() }
        neuralInstalled = neuralNow
        chordSymbols = TalkChord.current.symbols
        followPage()
    }
}

/// First-run setup, one page at a time: one thing asked for per page, one
/// prominent button, and the page moves on by itself once it is granted.
struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                page
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 36)
                    .padding(.top, 40)
                    .padding(.bottom, 20)
            }
            .id(model.page)
            .transition(.opacity)
            Divider()
            footer
        }
        .frame(width: 520, height: 480)
        .animation(.smooth(duration: 0.25), value: model.page)
        .onAppear { model.startPolling() }
        .onDisappear { model.stopPolling() }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .welcome: welcomePage
        case .hear: hearPage
        case .see: seePage
        case .restart: restartPage
        case .claude: claudePage
        case .voice: voicePage
        case .tryIt: tryItPage
        }
    }

    // MARK: Pages

    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppMark(size: 64)
            PageTitle("Welcome to Goo",
                      detail: "Ask about anything on your screen. Goo answers out loud and shows you where.")
            // What leaves the Mac, said before anything is sent. Decided
            // 2026-09-26: disclosure here as well as the controls in Settings.
            VStack(alignment: .leading, spacing: 6) {
                Text("What leaves this Mac").font(.subheadline.weight(.semibold))
                VStack(alignment: .leading, spacing: 4) {
                    Text("• Your voice becomes text on this Mac. Audio never leaves it.")
                    Text("• What you say, and usually a picture of your screen, go to "
                        + "Anthropic under your Claude plan's terms. Goo skips the picture "
                        + "when a question is clearly not about the screen.")
                    Text("• Password managers are never in the picture. Add others, like a "
                        + "banking app, in Settings ▸ Privacy.")
                }
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var hearPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageSymbol("mic.fill")
            PageTitle("Let Goo hear you",
                      detail: "You talk while holding \(model.chordSymbols). What you say becomes text on this Mac.")
            permissionRows([.microphone, .speechRecognition])
        }
    }

    private var seePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageSymbol("macwindow")
            PageTitle("Let Goo see your screen",
                      detail: "So it can answer about what is in front of you, and point at it.")
            permissionRows([.screenRecording, .accessibility])
            Text("macOS opens System Settings for these. Turn Goo on in the list, then come back.")
                .font(.caption).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var restartPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageSymbol("arrow.clockwise")
            PageTitle("Restart Goo to finish",
                      detail: "Screen Recording and Accessibility only reach Goo once it starts again. "
                        + "Setup picks up where you left off.")
        }
    }

    private var claudePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageSymbol("sparkles")
            PageTitle("Connect Claude",
                      detail: "Goo answers with Claude Code, on your Claude subscription. No API key, no extra cost.")
            HStack(alignment: .top, spacing: 10) {
                StatusGlyph(done: model.claudeReady)
                VStack(alignment: .leading, spacing: 3) {
                    if let path = model.claudePath {
                        // Unknown says nothing of its own: an older CLI
                        // without `auth status` may be fine.
                        Text(model.signIn.summary.isEmpty ? "Claude Code found" : model.signIn.summary)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(path).font(.caption.monospaced()).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.head)
                    } else {
                        Text("Claude Code isn't installed").font(.callout)
                        Text("Install it with npm install -g @anthropic-ai/claude-code, then run claude once "
                            + "to sign in. This page notices by itself.")
                            .font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var voicePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageSymbol("waveform")
            PageTitle("Choose a voice",
                      detail: "Optional. Goo works without either of these, with a plainer voice.")
            neuralVoiceRow
            if !model.neuralInstalled { macVoiceRow }
        }
    }

    private var tryItPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageSymbol(model.tried ? "checkmark.circle.fill" : "hand.wave.fill")
            if model.tried {
                PageTitle("That's it",
                          detail: "Goo lives in the notch. Hover there for the model and the window; "
                            + "hold \(model.chordSymbols) whenever you have a question.")
            } else {
                PageTitle("Try it",
                          detail: "Hold \(model.chordSymbols) and ask “what am I looking at?”")
                if model.state.seeGranted {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Listening for your first question…")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    // Without Accessibility the chord can't be noticed at
                    // all, so waiting here would wait forever.
                    Text("Goo can't notice the keys until it's allowed to see your screen. "
                        + "Go Back to that page, or finish setup now and allow it later in Settings.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Parts

    private func permissionRows(_ permissions: [Permission]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(permissions, id: \.self) { permission in
                HStack(alignment: .top, spacing: 10) {
                    StatusGlyph(done: model.granted(permission))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(permission.title).font(.callout)
                        Text(permission.reason.prefix(1).uppercased() + permission.reason.dropFirst() + ".")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// The local neural voice: the better one, and a download somebody
    /// should choose knowing its size.
    private var neuralVoiceRow: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusGlyph(done: model.neuralInstalled)
            VStack(alignment: .leading, spacing: 4) {
                Text("Natural voice").font(.callout)
                Text(model.neuralInstalled
                    ? "Installed. Runs on this Mac, offline."
                    : "About 500 MB, downloaded once. Runs on this Mac, offline.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.neuralInstalled {
                    Button("Install in Terminal…") { model.onInstallNeuralVoice?() }
                        .controlSize(.small)
                    Text("Goo switches to it by itself when the install finishes.")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
    }

    /// The macOS voice Goo falls back to, which sounds synthetic until a
    /// better one is downloaded in System Settings.
    private var macVoiceRow: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusGlyph(done: model.hasNaturalVoice)
            VStack(alignment: .leading, spacing: 4) {
                Text("macOS voice").font(.callout)
                Text(model.hasNaturalVoice
                    ? "A natural macOS voice is installed."
                    : "Only compact voices are installed, which is why Goo sounds synthetic.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.hasNaturalVoice {
                    ForEach(Array(VoiceCatalog.downloadSteps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(index + 1).").font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Text(step).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button("Open Spoken Content Settings") { model.onOpenVoiceSettings?() }
                        .controlSize(.small)
                }
            }
        }
    }

    // MARK: Footer

    /// The one prominent button a page has, and what it does.
    private var primary: (title: String, action: () -> Void) {
        switch model.page {
        case .welcome:
            return ("Continue", model.goNext)
        case .hear:
            return askFor([.microphone, .speechRecognition])
        case .see:
            return askFor([.screenRecording, .accessibility])
        case .restart:
            return ("Restart Goo", model.restart)
        case .claude:
            if model.claudePath != nil, model.signIn == .signedOut {
                return ("Sign In…", {
                    // The path already found, not `claude`: Terminal's shell
                    // may not have the PATH it was installed on.
                    if let path = model.claudePath {
                        TerminalCommand.run(
                            "'\(path.replacingOccurrences(of: "'", with: #"'\''"#))' auth login")
                    }
                })
            }
            return ("Continue", model.goNext)
        case .voice:
            return ("Continue", model.goNext)
        case .tryIt:
            return (model.tried ? "Done" : "Skip", model.finish)
        }
    }

    /// "Allow Microphone" for the first one not granted, or Continue.
    private func askFor(_ permissions: [Permission]) -> (title: String, action: () -> Void) {
        guard let missing = permissions.first(where: { !model.granted($0) }) else {
            return ("Continue", model.goNext)
        }
        return ("Allow \(missing.title)", { model.onGrant?(missing) })
    }

    /// A quiet way past a page whose primary button asks for something.
    private var skipTitle: String? {
        switch model.page {
        case .hear, .see, .claude: return primary.title == "Continue" ? nil : "Not Now"
        case .restart: return "Later"
        case .tryIt: return nil
        default: return nil
        }
    }

    private var footer: some View {
        let position = SetupFlow.position(of: model.page, in: model.state)
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(0..<position.count, id: \.self) { index in
                    Circle()
                        .fill(index == position.index ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(position.index + 1) of \(position.count)")
            Spacer()
            if SetupFlow.previous(before: model.page, in: model.state) != nil {
                Button("Back") { model.goBack() }
            }
            if let skipTitle {
                Button(skipTitle) { model.goNext() }
            }
            let primary = primary
            Button(primary.title, action: primary.action)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

private struct PageTitle: View {
    let title: String
    let detail: String

    init(_ title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.largeTitle.weight(.semibold))
            Text(detail).font(.title3).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PageSymbol: View {
    let name: String
    init(_ name: String) { self.name = name }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 34, weight: .medium))
            .foregroundStyle(.tint)
            .frame(height: 44)
            .accessibilityHidden(true)
    }
}

private struct StatusGlyph: View {
    let done: Bool

    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
            .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .font(.system(size: 15))
            .frame(width: 18)
            .accessibilityLabel(done ? "Done" : "Not yet")
    }
}

/// Keeps the welcome window alive between openings.
final class WelcomeWindowController {
    private var window: NSWindow?
    let model = WelcomeModel()

    /// Whether the setup window is up, so a Dock click during first-run setup
    /// brings it back rather than an empty dashboard.
    var isVisible: Bool { window?.isVisible == true || window?.isMiniaturized == true }

    func show() {
        // Only a fallback: `AppDelegate.wireWelcome` sets one that also starts
        // Goo, and replacing it here meant finishing setup never did.
        if model.onFinish == nil { model.onFinish = { [weak self] in self?.close() } }
        // Where setup left off, read against what is granted now — only when
        // the window comes up, not when it is already showing: a Dock click
        // on an open window would otherwise re-enter the try-it page and wipe
        // out "That's it".
        if window?.isVisible != true {
            model.refresh()
            model.resume()
        }

        if let window {
            DockIcon.opened("welcome", window: window)
            window.makeKeyAndOrderFront(nil)
            model.startPolling()
            return
        }

        let hosting = NSHostingController(rootView: WelcomeView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.title = "Welcome to Goo"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        // The red button closes the window without going through `close()`,
        // and the one-second poll would otherwise run for the life of the app.
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in self?.model.stopPolling() }

        DockIcon.opened("welcome", window: window)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        model.stopPolling()
        window?.orderOut(nil)
        // Put away rather than closed, so no close notification comes.
        DockIcon.closed("welcome")
    }
}


/// The app's own icon, so the setup window shows the thing that is on disk
/// rather than a stand-in symbol. Falls back to the symbol when there is no
/// bundle to read it from — `swift run` has no icon.
struct AppMark: View {
    let size: CGFloat

    var body: some View {
        if let icon = NSImage(named: NSImage.applicationIconName) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: size, height: size)
        } else {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: size * 0.85))
                .foregroundStyle(.tint)
        }
    }
}
