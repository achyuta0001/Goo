import Foundation

/// One model the Claude Code CLI offers, as its `/model` picker lists it.
///
/// Only what Goo uses is decoded. The whole `initialize` reply runs to about
/// 300KB, nearly all of it commands and agents Goo has no use for, and the
/// model list is a few hundred bytes of that.
public struct CLIModel: Codable, Equatable, Identifiable, Sendable {
    /// What goes after `--model`: an alias such as `default`, `opus` or
    /// `sonnet`, or a full identifier such as `claude-fable-5-1`.
    public let value: String
    /// The identifier the alias currently stands for.
    public let resolvedModel: String?
    public let displayName: String
    public let description: String
    /// Whether `--effort` means anything to this model. Haiku, for one, has
    /// none; the CLI leaves the key out rather than sending `false`.
    public let supportsEffort: Bool?
    public let supportedEffortLevels: [String]?

    public var id: String { value }

    public init(
        value: String, resolvedModel: String? = nil, displayName: String,
        description: String = "", supportsEffort: Bool? = nil,
        supportedEffortLevels: [String]? = nil
    ) {
        self.value = value
        self.resolvedModel = resolvedModel
        self.displayName = displayName
        self.description = description
        self.supportsEffort = supportsEffort
        self.supportedEffortLevels = supportedEffortLevels
    }

    /// The effort levels this model accepts, weakest first as the CLI lists
    /// them. Empty when the model takes none, which is also what a missing
    /// `supportsEffort` means: an entry that does not say it can is treated as
    /// one that cannot, since sending `--effort` to a model that rejects it
    /// fails the whole turn.
    public var effortLevels: [String] {
        guard supportsEffort == true else { return [] }
        return supportedEffortLevels ?? []
    }
}

/// The models on offer, and when Goo last asked the CLI for them.
///
/// Fetched once per launch (see `ModelCatalogFetcher`), cached in
/// `UserDefaults` so the picker is full the moment the app opens and stays
/// full offline, and replaced by `fallback` only when nothing has ever been
/// fetched. Goo does not keep a list of its own models any more: a list
/// written into the app is out of date the day the CLI learns a new one.
public struct ModelCatalog: Codable, Equatable, Sendable {
    public var models: [CLIModel]
    /// When the list came from the CLI. Nil for the built-in fallback, which
    /// is also how the settings pane knows not to claim otherwise.
    public var fetchedAt: Date?

    public init(models: [CLIModel], fetchedAt: Date? = nil) {
        self.models = models
        self.fetchedAt = fetchedAt
    }

    /// Effort levels in the order the CLI ranks them. Only used to decide
    /// which supported level is nearest an unsupported one; what is *offered*
    /// always comes from the model's own list.
    static let effortOrder = ["low", "medium", "high", "xhigh", "max"]

    /// What the picker shows when the CLI has never been asked, or could not
    /// be. Aliases only, because an alias is the one thing that stays valid
    /// as models change underneath it.
    public static let fallback = ModelCatalog(models: [
        CLIModel(value: "default", displayName: "Default",
                 description: "The model Claude Code picks for you",
                 supportsEffort: true, supportedEffortLevels: effortOrder),
        CLIModel(value: "sonnet", displayName: "Sonnet",
                 description: "Efficient for routine tasks",
                 supportsEffort: true, supportedEffortLevels: effortOrder),
        CLIModel(value: "opus", displayName: "Opus",
                 description: "For complex work",
                 supportsEffort: true, supportedEffortLevels: effortOrder),
        CLIModel(value: "haiku", displayName: "Haiku",
                 description: "Fastest for quick answers"),
        CLIModel(value: "fable", displayName: "Fable",
                 description: "For your toughest challenges",
                 supportsEffort: true, supportedEffortLevels: effortOrder),
    ])

    // MARK: Parsing

    private struct Reply: Decodable {
        struct Outer: Decodable {
            struct Inner: Decodable { let models: [CLIModel]? }
            let response: Inner?
        }
        let type: String
        let response: Outer?
    }

    /// The models in one line of the CLI's output, or nil if the line is not
    /// a `control_response` carrying a non-empty list. Nil for anything else,
    /// not an error: the stream has other lines and most of them are not ours.
    public static func parse(line: String) -> [CLIModel]? {
        // Cheap test first. The reply is one enormous line and every other
        // line is small; only the one with the marker is worth decoding.
        guard line.contains("control_response"),
              let data = line.data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              reply.type == "control_response",
              let models = reply.response?.response?.models, !models.isEmpty
        else { return nil }
        return models
    }

    // MARK: Cache

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }

    public static func decode(_ data: Data) -> ModelCatalog? {
        guard let catalog = try? JSONDecoder().decode(ModelCatalog.self, from: data),
              !catalog.models.isEmpty else { return nil }
        return catalog
    }

    // MARK: Choosing

    public func model(for value: String) -> CLIModel? {
        models.first { $0.value == value }
    }

    /// The list for a picker, with the stored value in it even when the CLI
    /// no longer offers it.
    ///
    /// Kept and labelled rather than silently replaced: somebody who chose a
    /// model that has since been retired should be told it is gone, not find
    /// their choice quietly changed to something else.
    public func options(including stored: String) -> [CLIModel] {
        guard !stored.isEmpty, model(for: stored) == nil else { return models }
        return models + [CLIModel(
            value: stored, displayName: "\(stored) (not offered by this Claude Code)")]
    }

    /// The effort levels a model takes. A model the catalog lists without
    /// effort, as Haiku is, takes none, so nothing is sent for it.
    ///
    /// A model the catalog does not list at all is given every level: the
    /// catalog cannot say, and dropping `--effort` would quietly change what
    /// somebody on an older stored value got before the catalog existed. The
    /// CLI is the judge of a level it does not take.
    public func effortLevels(for modelValue: String) -> [String] {
        guard let model = model(for: modelValue) else { return Self.effortOrder }
        return model.effortLevels
    }

    /// The level to send for a stored preference: the preference itself when
    /// the model takes it, otherwise the nearest one it does, preferring the
    /// lower. Nil when the model takes no effort at all.
    ///
    /// The stored preference is never touched. Somebody who picks `max` for
    /// Opus and later tries a model without it should find `max` waiting
    /// when they come back.
    public static func clamp(_ stored: String, to levels: [String]) -> String? {
        guard !levels.isEmpty else { return nil }
        if levels.contains(stored) { return stored }
        guard let rank = effortOrder.firstIndex(of: stored) else {
            return levels.contains("medium") ? "medium" : levels[0]
        }
        let ranked = levels.compactMap { level in
            effortOrder.firstIndex(of: level).map { (level, $0) }
        }
        if let below = ranked.filter({ $0.1 < rank }).max(by: { $0.1 < $1.1 }) {
            return below.0
        }
        return ranked.min(by: { $0.1 < $1.1 })?.0 ?? levels[0]
    }

    /// What one CLI process is started with.
    public struct Choice: Equatable, Sendable {
        public let model: String
        /// Nil when the model takes no effort, so no `--effort` is passed.
        public let effort: String?

        public init(model: String, effort: String?) {
            self.model = model
            self.effort = effort
        }
    }

    /// The assistant's model and effort, ready for the command line.
    public func choice(model: String, effort: String) -> Choice {
        Choice(model: model,
               effort: Self.clamp(effort, to: effortLevels(for: model)))
    }

    /// The agent's model and effort. An empty agent setting means "the same as
    /// the assistant", each one separately: an agent may run a bigger model at
    /// the assistant's effort, or the reverse.
    public func agentChoice(
        assistantModel: String, assistantEffort: String,
        agentModel: String, agentEffort: String
    ) -> Choice {
        choice(model: agentModel.isEmpty ? assistantModel : agentModel,
               effort: agentEffort.isEmpty ? assistantEffort : agentEffort)
    }
}
