import Foundation

/// Asks the Claude Code CLI which models it offers.
///
/// A short-lived process of its own rather than a request on the warm
/// session. The warm session may not exist (another provider is chosen, the
/// CLI was just installed), it is restarted whenever a setting changes, and
/// its stdout is read by code that treats every frame as part of a turn; a
/// control reply landing in the middle of that is the sort of thing that
/// works until a turn is in flight. A second process costs a moment of
/// start-up in the background and cannot disturb anything.
///
/// The process is killed as soon as the reply arrives, and after fifteen
/// seconds whether or not it has.
public enum ModelCatalogFetcher {
    public static let timeout: TimeInterval = 15

    public enum Failure: Error, Equatable {
        case couldNotStart
        case timedOut
        /// The CLI exited, or closed its output, without a model list.
        case noModels
    }

    /// The request the CLI answers with its `/model` list.
    static let request = #"{"type":"control_request","request_id":"r1","request":{"subtype":"initialize"}}"#

    /// Runs off the calling thread and calls `completion` once, on a
    /// background queue.
    public static func fetch(
        cliPath: String,
        completion: @escaping @Sendable (Result<ModelCatalog, Failure>) -> Void
    ) {
        DispatchQueue.global(qos: .utility).async {
            completion(run(cliPath: cliPath))
        }
    }

    private final class Found: @unchecked Sendable {
        private let lock = NSLock()
        private var models: [CLIModel]?
        func set(_ value: [CLIModel]) { lock.lock(); models = value; lock.unlock() }
        func get() -> [CLIModel]? { lock.lock(); defer { lock.unlock() }; return models }
    }

    private static func run(cliPath: String) -> Result<ModelCatalog, Failure> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: cliPath)
        // Lean, as the warm session and agents start: none of the user's MCP
        // servers, plugins, slash commands or hooks. Started bare, the CLI ran
        // every SessionStart hook and answered with 300KB; this way the same
        // model list comes back in under 6KB, and a launch of Goo does not
        // quietly launch somebody's whole Claude Code setup.
        proc.arguments = [
            "-p", "--input-format", "stream-json",
            "--output-format", "stream-json", "--verbose",
            "--strict-mcp-config",
            "--mcp-config", #"{"mcpServers":{}}"#,
            "--disable-slash-commands",
            "--no-session-persistence",
            "--setting-sources", "project,local",
        ]
        proc.currentDirectoryURL = FileManager.default.temporaryDirectory
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [env["PATH"], "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"]
            .compactMap { $0 }.joined(separator: ":")
        env["HOME"] = NSHomeDirectory()
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do { try proc.run() } catch { return .failure(.couldNotStart) }

        try? inPipe.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))

        // Read on a thread of its own so the deadline below can fire while a
        // read is blocked; terminating the process ends the read.
        let found = Found()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            var buffer = Data()
            let handle = outPipe.fileHandleForReading
            reading: while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let lineData = buffer[buffer.startIndex..<newline]
                    buffer.removeSubrange(buffer.startIndex...newline)
                    if let line = String(data: lineData, encoding: .utf8),
                       let models = ModelCatalog.parse(line: line) {
                        found.set(models)
                        break reading
                    }
                }
            }
            done.signal()
        }

        let timedOut = done.wait(timeout: .now() + timeout) == .timedOut
        if proc.isRunning {
            proc.terminate()
            // A CLI stuck in a hook may not honour SIGTERM; it gets a second
            // to, and then SIGKILL, so no probe outlives the launch.
            let pid = proc.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                if proc.isRunning { kill(pid, SIGKILL) }
            }
        }
        try? inPipe.fileHandleForWriting.close()

        if let models = found.get() {
            return .success(ModelCatalog(models: models, fetchedAt: Date()))
        }
        return .failure(timedOut ? .timedOut : .noModels)
    }
}
