import AVFoundation
import GooCore

/// The voices installed on this Mac, and whether any of them are worth using.
///
/// macOS ships only `super-compact` voices by default. They are the buzzy,
/// obviously-synthetic ones. The good voices — Enhanced and Premium — are free,
/// but they are downloads the user has to ask for once.
enum VoiceCatalog {
    struct Voice: Identifiable, Hashable {
        let id: String
        let name: String
        let language: String
        let quality: AVSpeechSynthesisVoiceQuality

        var qualityLabel: String {
            switch quality {
            case .premium: return "Premium"
            case .enhanced: return "Enhanced"
            default: return "Compact"
            }
        }

        var displayName: String { "\(name) (\(qualityLabel)) · \(language)" }
    }

    /// English voices, best first. Novelty voices are filtered out: Bubbles and
    /// Bad News are not assistants.
    static var english: [Voice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .filter { !$0.identifier.contains("com.apple.speech.synthesis.voice") }
            .map { Voice(id: $0.identifier, name: $0.name, language: $0.language, quality: $0.quality) }
            .sorted { lhs, rhs in
                lhs.quality.rawValue == rhs.quality.rawValue
                    ? lhs.name < rhs.name
                    : lhs.quality.rawValue > rhs.quality.rawValue
            }
    }

    /// True when at least one Enhanced or Premium voice is installed.
    static var hasNaturalVoice: Bool {
        english.contains { $0.quality == .premium || $0.quality == .enhanced }
    }

    /// The voice Goo should use: the user's pick if it is still installed,
    /// otherwise the best available.
    static func preferred() -> AVSpeechSynthesisVoice? {
        if let chosen = Settings.shared.voiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: chosen) {
            return voice
        }
        guard let best = english.first else { return AVSpeechSynthesisVoice(language: "en-US") }
        return AVSpeechSynthesisVoice(identifier: best.id)
    }

    /// Voices worth pointing the user at, in the order they appear in Settings.
    static let suggestedDownloads = ["Ava", "Zoe", "Evan", "Nathan", "Serena"]

    /// The click path, one step per line, because a paragraph of directions is
    /// the reason nobody installs these.
    static let downloadSteps = [
        "Open System Settings › Accessibility › Spoken Content.",
        "Click the ⓘ next to System Voice, then Manage Voices.",
        "Under English, download a voice marked Premium — \(suggestedDownloads.prefix(3).joined(separator: ", ")) are the best.",
        "That is it. Goo picks it up on its own.",
    ]

    static let downloadInstructions = """
        System Settings › Accessibility › Spoken Content › System Voice › \
        Manage Voices, then download an English voice marked Premium — \
        \(suggestedDownloads.prefix(3).joined(separator: ", ")) are the best of them. \
        They are free. Pick it in Goo's Voice menu afterwards.
        """
}
