import Foundation

/// Which Goo this binary is: the free one, or Pro.
///
/// Decided at compile time, not by a setting, so the free build carries no
/// switch to flip back on.
/// This repository is the free edition. Goo Pro, a paid build that comes
/// later and adds background agents, is built from a separate one.
public enum Edition: String, Sendable {
    case free
    case pro

    public static let current: Edition = {
        return .free
    }()

    /// Whether "agent, …" hands work to a background Claude Code run.
    public var hasAgents: Bool { self == .pro }

    /// The agent runs this edition shows. The log on disk can hold runs from
    /// an earlier build that had agents — the public 0.2.0 did — and the free
    /// edition shows none of them rather than a sidebar section, a detail view
    /// and a delete path for a feature it does not have. They stay on disk.
    public func shown<Run>(_ runs: [Run]) -> [Run] { hasAgents ? runs : [] }
}
