import Foundation

/// Translating a turn to and from an OpenAI-shaped chat endpoint.
///
/// Kept separate from anything that touches the network, because the part worth
/// being sure about is the translation: what a turn looks like on the wire, and
/// how a stream of server-sent events becomes the same run of deltas the rest
/// of Goo already understands. Both halves are ordinary string and dictionary
/// work, and both can be tested without a server.
///
/// The shape is deliberately the common one rather than any single vendor's:
/// OpenAI, Ollama, LM Studio and llama.cpp all serve `/v1/chat/completions`
/// with the same envelope, so one client reaches every local model people
/// actually run as well as the hosted ones.
public enum OpenAIProtocol {
    /// The JSON body for one turn.
    ///
    /// - Parameters:
    ///   - system: the standing instructions, sent every turn. There is no
    ///     persistent process here as there is with the Claude CLI, so the
    ///     conversation is whatever is handed over each time — which happens to
    ///     make the context bound explicit rather than something to notice going
    ///     wrong forty turns later.
    ///   - history: earlier turns, oldest first, as (role, text) pairs.
    ///   - text: what to ask now.
    ///   - image: an optional screenshot, sent as a data URI because that is the
    ///     only form these endpoints agree on.
    public static func body(
        model: String, system: String, history: [(role: String, text: String)],
        text: String, image: Data?
    ) -> [String: Any] {
        var messages: [[String: Any]] = [["role": "system", "content": system]]
        for turn in history {
            messages.append(["role": turn.role, "content": turn.text])
        }

        if let image {
            messages.append([
                "role": "user",
                "content": [
                    ["type": "text", "text": text],
                    ["type": "image_url", "image_url": [
                        "url": "data:image/jpeg;base64,\(image.base64EncodedString())",
                    ]],
                ],
            ])
        } else {
            messages.append(["role": "user", "content": text])
        }

        return ["model": model, "messages": messages, "stream": true]
    }

    /// One line of a server-sent event stream.
    public enum Chunk: Equatable {
        case delta(String)
        case done
        case ignored
    }

    /// Reads a single `data:` line.
    ///
    /// Everything else in the stream — comments, blank keep-alive lines, the
    /// role-only first chunk — is ignored rather than treated as an error. A
    /// stream that stops on the first thing it does not recognise is a stream
    /// that breaks whenever a server adds a field.
    public static func chunk(from line: String) -> Chunk {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("data:") else { return .ignored }
        let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]" else { return .done }

        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let content = delta["content"] as? String,
              !content.isEmpty
        else { return .ignored }
        return .delta(content)
    }

    /// The endpoint to post to, given whatever the user typed as a base.
    ///
    /// People write "localhost:11434", "http://localhost:11434" and the full
    /// path with equal confidence, and being wrong about it produces a silent
    /// failure that looks like the model refusing to answer.
    public static func endpoint(from base: String) -> URL? {
        var text = base.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard var url = URL(string: text) else { return nil }
        if !url.path.contains("/chat/completions") {
            let suffix = url.path.hasSuffix("/v1") ? "chat/completions" : "v1/chat/completions"
            url.appendPathComponent(suffix)
        }
        return url
    }
}
