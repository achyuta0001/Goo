import AppKit
import GooCore

/// Exercises the full guided loop from a terminal: ask once, then follow the
/// screen without being asked again.
///
/// Run it, then go and do what it tells you. Each time the screen settles, it
/// should come back with the next step on its own — which is the whole thing
/// this mode exists to prove.
enum GuideTest {
    private static var session: ClaudeSession?
    private static var filter = ResponseStreamFilter()
    private static var segments: [Segment] = []
    private static var guidance = Guidance()
    private static let watcher = UIWatcher()
    private static var round = 0

    static func run(question: String) -> Never {
        // Claimed before anything else: the capture path crashes with
        // `CGS_REQUIRE_INIT` the moment it is asked for the focused window
        // rather than the whole display, because `NSWorkspace` wants a
        // window-server connection this process never opened. Found in
        // `--marktest`; the same hole was in here.
        NSApplication.shared.setActivationPolicy(.accessory)

        guard let cli = ClaudeCLI.resolve() else {
            print("FAIL: Claude Code CLI not found")
            exit(1)
        }

        // Model, effort and the context switches come from settings, as they
        // do in the app. They did not: taking the `Configuration` defaults
        // meant this harness ran at effort medium while Goo runs low, and
        // kept the coding agent's system prompt and tool schemas whatever
        // the user had chosen. A harness answering a question nobody asked.
        let settings = Settings.shared
        let session = ClaudeSession(
            configuration: .init(
                cliPath: cli,
                workingDirectory: FileManager.default.temporaryDirectory,
                systemPrompt: Prompt.talk(length: settings.answerLength),
                model: settings.assistantChoice.model,
                effort: settings.assistantChoice.effort,
                replacesSystemPrompt: settings.leanSystemPrompt,
                disablesTools: settings.disableTools))
        print("backend: model=\(settings.assistantChoice.model) effort=\((settings.assistantChoice.effort ?? "none")) "
            + "systemPrompt=\(settings.leanSystemPrompt ? "replaced" : "appended") "
            + "tools=\(settings.disableTools ? "off" : "denied")")
        print(HarnessConfig.disclosure())
        session.onEvent = { event in handle(event) }
        self.session = session

        watcher.onChange = {
            print("\n[screen changed — following up on my own]")
            ask(Prompt.screenChanged)
        }

        print("you: \(question)")
        ask(question)

        DispatchQueue.main.asyncAfter(deadline: .now() + 300) {
            print("\nstopped after five minutes")
            exit(0)
        }
        RunLoop.main.run()
        fatalError("unreachable")
    }

    private static func ask(_ transcript: String) {
        round += 1
        filter = ResponseStreamFilter()
        segments = []
        watcher.stop()

        Task { @MainActor in
            let shot = await ScreenCapturer.capture()
            // The briefing the app actually sends, coordinates measured on the
            // picture and all. A harness that assembles its own is a harness
            // that passes while the real path is broken — which the screen
            // briefing has been rewritten under twice today.
            let (elements, hidden) = AXScanner.scanFocusedWindow()
            let context = ScreenBriefing.build(
                appName: AXScanner.frontmostAppName,
                windowTitle: AXScanner.focusedWindowTitle,
                frame: shot?.frame,
                elements: elements,
                menus: AXScanner.menuElements(),
                otherWindows: AXScanner.otherWindowTitles(),
                outOfView: hidden)
            _ = session?.send(
                text: Prompt.compose(context: context, transcript: transcript),
                screenshot: shot?.image)
        }
    }

    private static func handle(_ event: ClaudeEvent) {
        switch event {
        case .textDelta(let text):
            segments += filter.append(text)

        case .result:
            let tail = filter.flush()
            if !tail.isEmpty { segments.append(.text(tail)) }

            let steps = Walkthrough.steps(from: segments)
            // A shortcut hands over an action as squarely as a marker does, and
            // Goo prefers saying one. The app counts it; the harness did not,
            // so a run that answered "press command N" ended itself and
            // reported that there was nothing left to point at.
            let spoken = steps.map(\.spoken).joined(separator: " ")
            let hadTarget = steps.contains { $0.target != nil }
                || KeyEquivalent.appears(in: spoken)
            for step in steps {
                let target = step.target.map {
                    " → points at \($0.label) (\(Int($0.x)),\(Int($0.y)))"
                } ?? ""
                print("goo [\(round)]: \(step.spoken)\(target)")
            }

            guidance.noteTarget(steps.compactMap(\.target).first)
            let awaits = Walkthrough.awaitsUser(segments)
            if awaits { print("      (model asked to stay with you)") }
            if guidance.shouldFollowUp(
                modelAwaitsUser: awaits, answerHadTarget: hadTarget, userAskedForSteps: true) {
                guidance.spendFollowUp()
                print("      …watching. Go do it — I'll carry on by myself.")
                watcher.start()
            } else {
                print(hadTarget
                    ? "\ndone: ran out of follow-ups"
                    : "\ndone: nothing left to point at, so guidance ended")
                exit(0)
            }

        case .sessionStarted, .toolUse, .toolCall, .unknown:
            break
        }
    }
}
