import Foundation
import GooCore

/// Talks to any endpoint that speaks the OpenAI chat shape.
///
/// The point is not OpenAI. It is that Ollama, LM Studio and llama.cpp all
/// serve the same envelope, so one client reaches every model somebody can run
/// on their own machine as well as the hosted ones — which is the whole of
/// "keep the model provider generic".
///
/// It emits the same events as the Claude session, so nothing downstream knows
/// or cares which one is answering.
final class OpenAIBackend: NSObject, AssistantBackend, URLSessionDataDelegate {
    struct Configuration {
        var endpoint: URL
        var model: String
        var systemPrompt: String
        /// Read from a file rather than stored in preferences, because a key in
        /// UserDefaults is a key in a plist anything on the machine can read.
        /// Local servers need none at all, which is the case this is for.
        var apiKeyPath: String?
    }

    var onEvent: ((ClaudeEvent) -> Void)?
    private(set) var turnsTaken = 0

    /// Rotated wherever `history` is emptied, that being the whole of what
    /// the model can still read here. Not the user's thread of talk —
    /// `Turn.conversationID` is that, it is written down, and it survives
    /// this being thrown away and replaced.
    private(set) var contextID = UUID()

    /// No. Only the last `historyDepth` messages are replayed, so anything
    /// older has gone and cannot be referred back to.
    var keepsWholeConversation: Bool { false }

    private let configuration: Configuration
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var pending = ""
    private var answer = ""

    /// Kept because there is no process holding the conversation for us. It is
    /// the same bound the Claude session gets by being restarted, made explicit.
    private var history: [(role: String, text: String)] = []
    private static let historyDepth = 12

    init(configuration: Configuration) {
        self.configuration = configuration
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    }

    var isRunning: Bool { session != nil }

    /// Nothing to start: the endpoint is either there when a turn is sent or it
    /// is not, and finding out early would only mean finding out twice.
    @discardableResult
    func start() -> Bool { session != nil }

    /// Yes. One request at a time is all this is: `send` calls `stop()` before
    /// it opens the next one, and `stop()` cancels whatever was still coming
    /// back. The conversation survives — it is kept here, in `history` — but
    /// the turn that was in flight does not, and nothing should go on waiting
    /// for its result.
    var sendCancelsOutstandingTurn: Bool { true }

    func stop() {
        task?.cancel()
        task = nil
        pending = ""
        answer = ""
    }

    /// The conversation is held here rather than by a process, so replacing it
    /// costs nothing and there is nothing to warm up again.
    var isWorthRecycling: Bool { turnsTaken >= 24 }

    @discardableResult
    func recycle() -> Bool {
        stop()
        history = []
        turnsTaken = 0
        contextID = UUID()
        return true
    }

    @discardableResult
    func send(text: String, screenshot: Data?) -> Bool {
        guard let session else { return false }
        stop()
        turnsTaken += 1

        var request = URLRequest(url: configuration.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let path = configuration.apiKeyPath,
           let key = try? String(contentsOfFile: path, encoding: .utf8)
               .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let body = OpenAIProtocol.body(
            model: configuration.model, system: configuration.systemPrompt,
            history: history, text: text, image: screenshot)
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        request.httpBody = data

        history.append((role: "user", text: text))
        onEvent?(.sessionStarted(id: configuration.model))

        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
        return true
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        pending += String(decoding: data, as: UTF8.self)
        // Events are separated by newlines and can arrive split mid-line, so
        // only whole lines are read and the remainder is kept for next time.
        while let end = pending.firstIndex(of: "\n") {
            let line = String(pending[..<end])
            pending = String(pending[pending.index(after: end)...])
            switch OpenAIProtocol.chunk(from: line) {
            case .delta(let text):
                answer += text
                onEvent?(.textDelta(text))
            case .done:
                finish(error: nil)
            case .ignored:
                continue
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error: error)
    }

    private func finish(error: Error?) {
        guard task != nil else { return }
        task = nil
        if !answer.isEmpty {
            history.append((role: "assistant", text: answer))
            if history.count > Self.historyDepth {
                history.removeFirst(history.count - Self.historyDepth)
            }
        }
        answer = ""
        // A cancellation is Goo moving on, not a failure worth speaking aloud.
        let cancelled = (error as? URLError)?.code == .cancelled
        onEvent?(.result(
            text: cancelled ? "" : (error?.localizedDescription ?? ""),
            isError: error != nil && !cancelled,
            // An OpenAI-shaped endpoint reports its own usage differently and
            // a local one often reports none at all. Absent, not zero.
            usage: nil,
            // This backend has no tools and therefore nothing to refuse.
            denials: []))
    }
}
