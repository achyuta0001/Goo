import AppKit
import GooCore

/// Runs one full turn without a microphone, so the model path can be checked
/// from a terminal: `Goo.app/Contents/MacOS/Goo --selftest "your question"`.
enum SelfTest {
    static func run(question: String) -> Never {
        // Claimed before anything else: the capture path crashes with
        // `CGS_REQUIRE_INIT` the moment it is asked for the focused window
        // rather than the whole display, because `NSWorkspace` wants a
        // window-server connection this process never opened. Found in
        // `--marktest`; the same hole was in here.
        NSApplication.shared.setActivationPolicy(.accessory)

        guard let cli = ClaudeCLI.resolve() else {
            print("FAIL: Claude Code CLI not found in \(ClaudeCLI.candidatePaths)")
            exit(1)
        }
        print("cli: \(cli)")

        // Model, effort and the context switches come from settings, as they
        // do in the app. They did not: taking the `Configuration` defaults
        // meant this harness ran at effort medium while Goo runs low, and
        // kept the coding agent's system prompt and tool schemas whatever
        // the user had chosen. A harness answering a question nobody asked.
        let settings = Settings.shared
        let runtime = FileManager.default.temporaryDirectory
        let session = ClaudeSession(
            configuration: .init(
                cliPath: cli, workingDirectory: runtime,
                systemPrompt: Prompt.talk(length: settings.answerLength),
                model: settings.assistantChoice.model,
                effort: settings.assistantChoice.effort,
                replacesSystemPrompt: settings.leanSystemPrompt,
                disablesTools: settings.disableTools))
        print("backend: model=\(settings.assistantChoice.model) effort=\((settings.assistantChoice.effort ?? "none")) "
            + "systemPrompt=\(settings.leanSystemPrompt ? "replaced" : "appended") "
            + "tools=\(settings.disableTools ? "off" : "denied")")
        print(HarnessConfig.disclosure())

        var filter = ResponseStreamFilter()
        var collected: [Segment] = []
        let started = Date()
        var firstDelta: TimeInterval?

        session.onEvent = { event in
            switch event {
            case .textDelta(let text):
                if firstDelta == nil {
                    firstDelta = Date().timeIntervalSince(started)
                    print(String(format: "first delta: %.2fs", firstDelta!))
                }
                collected += filter.append(text)

            case .result(let text, let isError, _, _):
                let tail = filter.flush()
                if !tail.isEmpty { collected.append(.text(tail)) }
                print(String(format: "total: %.2fs", Date().timeIntervalSince(started)))

                let steps = Walkthrough.steps(from: collected)
                print(steps.count > 1 ? "walkthrough of \(steps.count) steps:" : "answer:")
                for (index, step) in steps.enumerated() {
                    let target = step.target.map { " → points at \($0.label) (\(Int($0.x)),\(Int($0.y)))" } ?? ""
                    print("  \(index + 1). \(step.spoken)\(target)")
                }
                if isError { print("ERROR from CLI: \(text)") }
                exit(steps.isEmpty || isError ? 1 : 0)

            case .sessionStarted(let id):
                print("session: \(id)")
            case .toolUse, .toolCall, .unknown:
                break
            }
        }

        session.onTerminate = { status in
            print("FAIL: CLI exited with status \(status)")
            exit(1)
        }

        Task { @MainActor in
            let shot = await ScreenCapturer.capture()
            print("screenshot: \(shot.map { "\($0.image.count / 1024) KB at \(Int($0.frame.width))px" } ?? "unavailable (screen recording not granted)")")

            // The same briefing production sends, not a simplified stand-in.
            // A check that exercises different code than the app is worse than
            // no check: it passes while the real path is broken.
            let elements = AXScanner.focusedWindowElements()
            let menus = AXScanner.menuElements()
            print("ui elements: \(elements.count), menu entries: \(menus.count)")
            if !elements.isEmpty {
                print(UIElementList.render(elements, in: shot?.frame)
                    .split(separator: "\n").map { "  \($0)" }.joined(separator: "\n"))
            }
            let context = ScreenBriefing.build(
                appName: AXScanner.frontmostAppName,
                windowTitle: AXScanner.focusedWindowTitle,
                frame: shot?.frame, elements: elements, menus: menus)

            guard session.send(
                text: Prompt.compose(context: context, transcript: question),
                screenshot: shot?.image) else {
                print("FAIL: could not send the turn")
                exit(1)
            }
        }

        // A stuck turn should fail the check rather than hang a script.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            print("FAIL: timed out after 90s")
            exit(1)
        }

        RunLoop.main.run()
        fatalError("unreachable")
    }
}
