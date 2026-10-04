import Foundation

/// A long-lived Claude Code process in streaming JSON mode.
///
/// Keeping one process alive is what makes the assistant feel live: a cold
/// `claude -p` spends several seconds booting, while a warm session answers in
/// about a second. The process is respawned lazily if it dies.
public final class ClaudeSession: AssistantBackend {
    public struct Configuration {
        public var cliPath: String
        public var workingDirectory: URL
        public var systemPrompt: String
        public var model: String?
        public var effort: String?
        public var disallowedTools: [String]

        /// Which of the user's settings files to load, or nil to load them all.
        ///
        /// The one that matters is hooks. MCP servers and skills are already
        /// switched off, but a SessionStart hook belongs to settings and runs
        /// on every `claude` invocation — including this one — so a house style
        /// meant for reading code comes out of the speakers. Recorded from a
        /// real run: "Command N open new Finder window, works from anywhere, no
        /// menu click need."
        ///
        /// A turn reminder was fighting that, and losing, because the hook's
        /// text arrives inside the conversation where it sits closer to the
        /// model's attention than any instruction of ours.
        public var settingSources: String?

        /// Whether Goo's prompt replaces Claude Code's own or is added to it.
        ///
        /// Appending carries the whole coding-agent preamble — tool guidance,
        /// environment sections, git status, memory paths — into a session
        /// that has every tool disallowed and never sees a repository.
        /// Measured against an otherwise identical invocation: 15,763 tokens
        /// of context appending, 7,333 replacing. **8,430 tokens on every
        /// turn of every session**, re-read for as long as the conversation
        /// lives.
        ///
        /// Off by default all the same. The saving is certain and the
        /// behaviour is not: the default prompt may carry something Goo has
        /// been relying on without anyone deciding to, and a voice assistant
        /// that answers slightly worse for a third of the tokens is not
        /// obviously a better one. `--marktest` is what settles it.
        public var replacesSystemPrompt: Bool

        /// Whether the built-in tools are switched off rather than denied.
        ///
        /// `--disallowedTools` stops a tool being *used*. It does not stop
        /// its schema being *sent*: Goo denies all eleven and still carries
        /// every definition into every turn. `--tools ""` removes them.
        ///
        /// Measured on otherwise identical invocations:
        ///
        ///     append + disallowedTools   15,756 tokens
        ///     replace + disallowedTools   7,326
        ///     replace + tools disabled      470
        ///
        /// Goo has never called a tool — it cannot, they are all denied — so
        /// the schemas are ~6,856 tokens of context bought for nothing, on
        /// every turn, re-read for the life of the conversation.
        ///
        /// Separate from `replacesSystemPrompt` on purpose. Both strip the
        /// coding agent's scaffolding and will likely be used together, but
        /// if one of them changes how the model answers, two switches say
        /// which one did and a single switch does not.
        public var disablesTools: Bool

        public init(
            cliPath: String,
            workingDirectory: URL,
            systemPrompt: String,
            model: String? = "sonnet",
            effort: String? = "medium",
            disallowedTools: [String] = [
                "Read", "Write", "Edit", "Bash", "Glob", "Grep",
                "WebFetch", "WebSearch", "Task", "TodoWrite", "NotebookEdit",
            ],
            settingSources: String? = "",
            replacesSystemPrompt: Bool = false,
            disablesTools: Bool = false
        ) {
            self.disablesTools = disablesTools
            self.replacesSystemPrompt = replacesSystemPrompt
            self.settingSources = settingSources
            self.cliPath = cliPath
            self.workingDirectory = workingDirectory
            self.systemPrompt = systemPrompt
            self.model = model
            self.effort = effort
            self.disallowedTools = disallowedTools
        }

        var arguments: [String] {
            // MCP servers and skills belong to the user's own Claude Code
            // setup; loading them here costs seconds of start-up and buys a
            // voice assistant nothing.
            var args = [
                "-p",
                "--input-format", "stream-json",
                "--output-format", "stream-json",
                "--verbose",
                "--include-partial-messages",
                "--strict-mcp-config",
                "--mcp-config", #"{"mcpServers":{}}"#,
                "--disable-slash-commands",
                // Every turn carries a picture of the screen, and the CLI
                // otherwise writes each one, full size, into a session file
                // under ~/.claude/projects that nothing ever deletes. Goo
                // never resumes this session, so the copy is kept for no one
                // — and it made "the newest 40 are kept" untrue.
                "--no-session-persistence",
                replacesSystemPrompt ? "--system-prompt" : "--append-system-prompt",
                systemPrompt,
            ]
            if let settingSources {
                args += ["--setting-sources", settingSources]
            }
            if let model {
                args += ["--model", model]
            }
            if let effort {
                args += ["--effort", effort]
            }
            if disablesTools {
                // Naming the denied ones as well would be noise: there is
                // nothing left to deny.
                args += ["--tools", ""]
            } else if !disallowedTools.isEmpty {
                args += ["--disallowedTools"] + disallowedTools
            }
            return args
        }
    }

    /// Called on the main queue for every decoded frame.
    public var onEvent: ((ClaudeEvent) -> Void)?
    /// Called on the main queue when the process exits unexpectedly.
    public var onTerminate: ((Int32) -> Void)?

    private let configuration: Configuration
    private var process: Process?
    private var stdin: FileHandle?
    private var readBuffer = Data()

    /// Set while Goo is shutting the process down on purpose.
    private var stoppingDeliberately = false
    private let queue = DispatchQueue(label: "com.goo.session")

    public init(configuration: Configuration) {
        self.configuration = configuration
    }

    /// Turns sent since the process started.
    public private(set) var turnsTaken = 0

    /// Which model context this process is holding — what the model can
    /// still read, not `Turn.conversationID`, the user's thread of talk,
    /// which is written down and outlives any number of processes.
    ///
    /// Rotated where the context actually ends, which is where a process is
    /// spawned — not at the several call sites that ask for one. `send`
    /// spawns lazily when the last process died, so a turn can begin with a
    /// fresh, empty context without anything above having been told a restart
    /// happened; a flag cleared by hand at the restart paths misses exactly
    /// that case.
    public private(set) var contextID = UUID()

    /// Yes: one process reading one stdin, with nothing trimmed on the way
    /// past. The CLI's own compaction is the one thing that could rewrite
    /// what was said earlier, and `isWorthRecycling` replaces the
    /// context at 24 turns — well short of it — which rotates the id
    /// above anyway.
    public var keepsWholeConversation: Bool { true }

    /// Whether the conversation has grown long enough to be worth replacing.
    ///
    /// Every turn carries a screenshot and stays in the context for the rest of
    /// the session, so a long conversation costs more, answers slower, and —
    /// measured, not supposed — follows its instructions less well. The <next>
    /// tag was emitted on six of the first twenty turns of a recorded session
    /// and none of the following thirty-seven: one line of a system prompt
    /// cannot compete with forty turns of history sitting closer to the
    /// model's attention.
    ///
    /// Nothing of value is lost by starting again. What the user is doing is in
    /// the picture, and what they are trying to achieve is in the ledger sent
    /// with every turn, which is a better summary of a task than its own
    /// transcript.
    public var isWorthRecycling: Bool { turnsTaken >= 24 }

    public var isRunning: Bool {
        process?.isRunning ?? false
    }

    /// No. A question is a line written to a stdin that is already carrying a
    /// conversation, and writing the next one does not withdraw the last: both
    /// are answered, in the order they were asked, down the same stdout.
    ///
    /// That is the property the interruption handling is built on — it is how
    /// Goo knows that the first result back belongs to the answer the user
    /// talked over and the second to what they said instead — so it is stated
    /// here rather than assumed at the far end.
    public var sendCancelsOutstandingTurn: Bool { false }

    /// Starts the process if it is not already up.
    @discardableResult
    public func start() -> Bool {
        if isRunning { return true }
        stop()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: configuration.cliPath)
        proc.arguments = configuration.arguments
        proc.currentDirectoryURL = configuration.workingDirectory

        var env = ProcessInfo.processInfo.environment
        // The CLI shells out to `node` and friends, which a launchd-started app
        // would otherwise be unable to find.
        let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = [env["PATH"], extraPath].compactMap { $0 }.joined(separator: ":")
        env["HOME"] = NSHomeDirectory()
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async { self?.consume(data) }
        }

        proc.terminationHandler = { [weak self] finished in
            guard let self else { return }
            outPipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                // A process Goo asked to stop has not gone wrong. Reporting a
                // deliberate shutdown as a termination would make every recycle
                // look like a crash to whoever is listening for one.
                guard !self.stoppingDeliberately else {
                    self.stoppingDeliberately = false
                    return
                }
                self.onTerminate?(finished.terminationStatus)
            }
        }

        do {
            try proc.run()
        } catch {
            return false
        }

        process = proc
        stdin = inPipe.fileHandleForWriting
        // A fresh process is a fresh context, whoever asked for it and
        // whether or not they know they did. The conversation above it does
        // not restart; the model's memory of it does.
        contextID = UUID()
        return true
    }

    public func stop() {
        turnsTaken = 0
        stoppingDeliberately = process?.isRunning == true
        if let process, process.isRunning {
            process.terminate()
        }
        try? stdin?.close()
        process = nil
        stdin = nil
        readBuffer.removeAll()
    }

    /// Sends one user turn, starting the process first if needed.
    /// Replaces the conversation with a fresh one.
    ///
    /// Only ever called when Goo has nothing to do: the restart costs a couple
    /// of seconds of model warm-up, which is invisible between questions and
    /// unforgivable in the middle of one.
    @discardableResult
    public func recycle() -> Bool {
        stop()
        return start()
    }

    @discardableResult
    public func send(text: String, screenshot: Data? = nil) -> Bool {
        turnsTaken += 1
        guard start(), let line = UserTurn.encode(text: text, imageData: screenshot),
              let data = (line + "\n").data(using: .utf8), let stdin
        else { return false }
        do {
            try stdin.write(contentsOf: data)
            return true
        } catch {
            // A broken pipe means the CLI went away between the check and the
            // write; the next turn will start a fresh process.
            stop()
            return false
        }
    }

    private func consume(_ data: Data) {
        readBuffer.append(data)
        while let newline = readBuffer.firstIndex(of: UInt8(ascii: "\n")) {
            let lineData = readBuffer[readBuffer.startIndex..<newline]
            readBuffer.removeSubrange(readBuffer.startIndex...newline)
            guard let line = String(data: lineData, encoding: .utf8) else { continue }
            let event = ClaudeEvent.decode(line: line)
            if case .unknown = event { continue }
            DispatchQueue.main.async { [weak self] in
                self?.onEvent?(event)
            }
        }
    }
}
