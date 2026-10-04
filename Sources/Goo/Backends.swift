import Foundation
import GooCore

/// Chooses who answers, in one place a test can reach.
///
/// The choice was made inside the app delegate, which meant the only way to
/// exercise it was to run the whole assistant and speak to it. Everything else
/// about a backend is now checkable — the request shape, the stream parsing,
/// the transport against a stub — while the decision of which one gets built
/// was the one part nobody could look at.
enum Backends {
    static func make(
        cliPath: String,
        onEvent: @escaping (ClaudeEvent) -> Void,
        onTerminate: ((Int32) -> Void)? = nil
    ) -> AssistantBackend {
        let settings = Settings.shared

        guard settings.provider == .openAICompatible,
              let endpoint = OpenAIProtocol.endpoint(from: settings.providerEndpoint)
        else {
            let session = ClaudeSession(configuration: .init(
                cliPath: cliPath,
                workingDirectory: Settings.supportDirectory,
                systemPrompt: Prompt.talk(length: settings.answerLength),
                model: settings.assistantChoice.model,
                effort: settings.assistantChoice.effort,
                replacesSystemPrompt: settings.leanSystemPrompt,
                disablesTools: settings.disableTools))
            session.onEvent = onEvent
            session.onTerminate = onTerminate
            return session
        }

        let keyPath = settings.providerKeyPath
        let backend = OpenAIBackend(configuration: .init(
            endpoint: endpoint,
            model: settings.providerModel,
            systemPrompt: Prompt.talk(length: settings.answerLength),
            apiKeyPath: keyPath.isEmpty ? nil : keyPath))
        backend.onEvent = onEvent
        return backend
    }

    /// What the current settings would build, for saying so out loud.
    static var description: String {
        let settings = Settings.shared
        switch settings.provider {
        case .claudeCode:
            return "Claude Code, \(settings.assistantChoice.model) at \((settings.assistantChoice.effort ?? "none")) effort"
        case .openAICompatible:
            return "\(settings.providerModel) at \(settings.providerEndpoint)"
        }
    }
}
