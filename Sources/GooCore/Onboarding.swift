import Foundation

/// Whether Claude Code is signed in, as `claude auth status` reports it.
///
/// Finding the program is not the same as being able to use it: somebody who
/// installed it and never ran it has a CLI that refuses every request, and
/// the setup window showed them a green tick.
public enum ClaudeSignIn: Equatable {
    case signedIn(email: String?, plan: String?)
    case signedOut
    /// Could not tell — the command is missing from an older CLI, or failed.
    /// Said as nothing rather than as a problem.
    case unknown

    /// Reads the JSON `claude auth status` prints.
    public static func parse(_ data: Data) -> ClaudeSignIn {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let loggedIn = object["loggedIn"] as? Bool
        else { return .unknown }
        guard loggedIn else { return .signedOut }
        let plan = (object["subscriptionType"] as? String)
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return .signedIn(email: object["email"] as? String, plan: plan)
    }

    public var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }

    /// One line for the setup window.
    public var summary: String {
        switch self {
        case .signedIn(let email, let plan):
            var line = "Signed in"
            if let email { line += " as \(email)" }
            if let plan { line += " · \(plan) plan" }
            return line
        case .signedOut:
            return "Installed, but not signed in. Goo needs your Claude account to answer."
        case .unknown:
            return ""
        }
    }
}

/// Whether the setup window should offer to restart Goo.
///
/// Screen Recording and Accessibility granted while Goo is running do not
/// reach the running process; it has to start again. The window said so in a
/// line of small print and left the user to find a dock-less app and quit it.
public enum RestartAdvice {
    /// The permissions that only take effect in a new process, by
    /// `Permission.rawValue`.
    public static let needsRestart: Set<String> = ["screenRecording", "accessibility"]

    /// - Parameters:
    ///   - grantedAtOpen: each permission's state when the window opened.
    ///   - grantedNow: each permission's state now.
    public static func needed(grantedAtOpen: [String: Bool], grantedNow: [String: Bool]) -> Bool {
        needsRestart.contains { name in
            grantedAtOpen[name] == false && grantedNow[name] == true
        }
    }
}
