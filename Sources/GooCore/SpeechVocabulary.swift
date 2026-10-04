import Foundation

/// Words the speech recogniser is told to expect.
///
/// On-device recognition is tuned for everyday speech, and the words people
/// say to Goo are not everyday: product names, tools, their own projects. In
/// real use under the old name "Splunk" came back as "punk" and "spunk" and
/// "Cue" as "Chemist", and the misheard words were the task an agent was sent
/// off with. `contextualStrings` is the recogniser's own way to be told.
///
/// "Goo" has not had the same live check yet — a three-letter word ending in
/// a long vowel is at least as easy to miss as "Cue" was, and it deserves its
/// own `--liveask` pass rather than trusting this comment.
public enum SpeechVocabulary {
    /// Apple suggests about a hundred; beyond that the hints start to cost
    /// accuracy rather than buy it.
    public static let limit = 100

    /// Always included, first, so a Mac with many apps and folders cannot
    /// crowd them out: Goo's own words, then the tools people ask agents
    /// about.
    static let fixed = [
        "Goo", "agent", "Claude", "Claude Code", "Sonnet", "Opus", "Haiku",
        "Splunk", "Grafana", "Prometheus", "Datadog", "Kibana", "Elasticsearch",
        "GitHub", "GitLab", "pull request", "repository", "repo",
        "Xcode", "Swift", "SwiftUI", "Python", "TypeScript", "JavaScript", "Java",
        "Kubernetes", "Docker", "Terraform", "AWS", "Vercel", "Supabase",
        "npm", "Homebrew", "Obsidian", "Notion", "Figma", "Slack",
        "logging", "README", "API", "JSON", "YAML",
    ]

    /// - Parameters:
    ///   - apps: names of the applications running now.
    ///   - folders: project folder names, as they are on disk.
    public static func phrases(apps: [String], folders: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        func add(_ phrase: String) {
            let trimmed = phrase.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("."), result.count < limit,
                  seen.insert(trimmed.lowercased()).inserted
            else { return }
            result.append(trimmed)
        }
        fixed.forEach(add)
        apps.forEach(add)
        // `invoice-api` is said "invoice api".
        folders.map { $0.replacingOccurrences(of: "-", with: " ")
                        .replacingOccurrences(of: "_", with: " ") }
            .forEach(add)
        return result
    }
}
