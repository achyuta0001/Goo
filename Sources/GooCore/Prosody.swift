import Foundation

/// One piece of a sentence, with how it should be said.
public struct SpokenChunk: Equatable {
    public let text: String
    /// Added to the user's chosen speaking rate.
    public let rateOffset: Float
    public let pitch: Float
    /// Silence held after this chunk, before the next one starts.
    public let pauseAfter: TimeInterval
    /// Speakers taper off slightly as a thought closes.
    public let volume: Float

    public init(
        text: String, rateOffset: Float, pitch: Float, pauseAfter: TimeInterval,
        volume: Float = 1.0
    ) {
        self.text = text
        self.rateOffset = rateOffset
        self.pitch = pitch
        self.pauseAfter = pauseAfter
        self.volume = volume
    }
}

/// Shapes a sentence the way a person says it rather than the way a machine
/// reads it.
///
/// A synthesizer given one rate and one pitch for a whole sentence produces the
/// flat, evenly-paced delivery that reads as artificial no matter how good the
/// voice is. People do three things it does not: their pitch falls across a
/// statement and rises at the end of a question, they slow down on the last few
/// words, and they pause *inside* sentences, not only between them.
///
/// `AVSpeechSynthesizer` has no inline pause or pitch contour, so the sentence
/// is split at its natural joints and each piece is spoken as its own utterance
/// with its own settings. The joints are chosen conservatively: splitting in
/// the wrong place sounds worse than not splitting at all.
public enum Prosody {
    /// Words that begin a new breath group, where a speaker naturally pauses
    /// before carrying on.
    private static let breathWords: Set<String> = [
        "but", "so", "then", "though", "although", "because", "unless",
        "otherwise", "instead", "however", "and then", "or",
    ]

    /// Short acknowledgements that land on their own, with a beat after them.
    private static let openers: Set<String> = [
        "yeah", "yep", "yes", "no", "nope", "sure", "right", "okay", "ok",
        "ah", "oh", "well", "hmm", "got it", "looks like", "seems like",
    ]

    /// Question words whose questions fall at the end rather than rising.
    private static let whWords: Set<String> = [
        "what", "where", "when", "why", "who", "whom", "whose", "which", "how",
    ]

    /// How a question ends depends on what kind of question it is.
    enum Ending {
        /// "Is that the one?" — the voice goes up.
        case rising
        /// "Where is it?" and every statement — the voice comes down.
        case falling
    }

    /// - Parameter sentenceIndex: position in a multi-sentence answer. Speakers
    ///   do not start every sentence on the same note, and hearing them do so
    ///   over and over is one of the plainer tells.
    public static func chunks(for sentence: String, sentenceIndex: Int = 0) -> [SpokenChunk] {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let ending = self.ending(of: trimmed)
        var pieces = split(trimmed)

        // Splitting a short sentence gains nothing and risks a stutter.
        if pieces.count > 1, wordCount(trimmed) < 7 {
            pieces = [trimmed]
        }

        // Each sentence begins a touch above or below the last one.
        let baseline = Float(0.018 * sin(Double(sentenceIndex) * 1.7))

        return pieces.enumerated().map { index, piece in
            let isLast = index == pieces.count - 1
            let position = pieces.count > 1 ? Double(index) / Double(pieces.count - 1) : 1.0

            return SpokenChunk(
                text: piece,
                rateOffset: rate(isLast: isLast, position: position, piece: piece),
                pitch: baseline + pitch(
                    piece: piece, index: index, position: position,
                    isLast: isLast, ending: ending, groupCount: pieces.count),
                pauseAfter: pause(piece: piece, index: index, isLast: isLast, pieces: pieces),
                volume: volume(position: position))
        }
    }

    /// English lifts the voice on a yes/no question and drops it on a
    /// what/where/how one. Raising both is the single most obviously wrong
    /// thing a synthesizer can do with a question mark.
    static func ending(of sentence: String) -> Ending {
        guard sentence.hasSuffix("?") else { return .falling }
        let firstWord = sentence
            .trimmingCharacters(in: CharacterSet(charactersIn: " \"'("))
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.!?'\"")) }
        return whWords.contains(firstWord ?? "") ? .falling : .rising
    }

    // MARK: - Contours

    /// Speakers slow down as they finish a thought. The effect is small and
    /// almost entirely subconscious, which is exactly why its absence is
    /// noticeable. Long or unusual words also get a little more room.
    private static func rate(isLast: Bool, position: Double, piece: String) -> Float {
        let base: Float = isLast ? -0.030 : Float(0.012 - 0.010 * position)
        let longWords = piece.split(separator: " ").filter { $0.count >= 9 }.count
        return base - Float(min(2, longWords)) * 0.008
    }

    /// A thought closes a little quieter than it opened.
    private static func volume(position: Double) -> Float {
        Float(1.0 - 0.07 * position)
    }

    /// Pitch drifts down across a sentence, but not in a straight line.
    ///
    /// Each breath group starts above where the previous one ended and then
    /// declines again — linguists call it downstep with reset, and it is what
    /// keeps a long sentence from sounding like a slide whistle running out.
    /// The overall trend is still downward.
    private static func pitch(
        piece: String, index: Int, position: Double, isLast: Bool,
        ending: Ending, groupCount: Int
    ) -> Float {
        if index == 0, isOpener(piece) {
            // An acknowledgement sits a little above the sentence it precedes.
            return 1.05
        }
        if isLast {
            switch ending {
            case .rising: return 1.085
            case .falling: return Float(1.035 - 0.085)
            }
        }
        let declination = 1.035 - 0.085 * position
        // The reset: a small lift at the start of each new group, fading as the
        // sentence goes on so the trend still lands where it should.
        let reset = groupCount > 1 && index > 0 ? 0.022 * (1.0 - position) : 0
        return Float(declination + reset)
    }

    private static func pause(
        piece: String, index: Int, isLast: Bool, pieces: [String]
    ) -> TimeInterval {
        if isLast { return SpeechText.pause(after: piece) }
        if index == 0, isOpener(piece) { return 0.26 }
        // The beat before the last item of a list is longer than the ones
        // between the earlier items — "A, B, and C".
        if index == pieces.count - 2,
           pieces[index + 1].lowercased().hasPrefix("and ") { return 0.2 }
        if piece.hasSuffix(",") { return 0.17 }
        if piece.hasSuffix(";") || piece.hasSuffix(":") { return 0.22 }
        return 0.11
    }

    // MARK: - Splitting

    /// Cuts a sentence at punctuation and before the words that start a new
    /// breath group, keeping the punctuation with the piece it followed.
    private static func split(_ sentence: String) -> [String] {
        var pieces: [String] = []
        var current: [String] = []

        let words = sentence.split(separator: " ").map(String.init)
        for (index, word) in words.enumerated() {
            let bare = word.lowercased().trimmingCharacters(
                in: CharacterSet(charactersIn: ",;:.!?\"'"))

            // Break before a breath word, but never leave a stub in front of it.
            if index > 0, breathWords.contains(bare), current.count >= 3 {
                pieces.append(current.joined(separator: " "))
                current = []
            }

            current.append(word)

            // Break after a comma, colon, semicolon or dash, provided enough
            // has accumulated to be worth saying on its own. A one-word
            // acknowledgement is the exception: "Yeah," standing alone before
            // the rest of the sentence is the whole point of the beat.
            if word.hasSuffix(",") || word.hasSuffix(";") || word.hasSuffix(":")
                || word.hasSuffix("—") || word.hasSuffix("–") {
                let joined = current.joined(separator: " ")
                if index < words.count - 1, current.count >= 2 || isOpener(joined) {
                    pieces.append(joined)
                    current = []
                }
            }
        }

        if !current.isEmpty {
            pieces.append(current.joined(separator: " "))
        }
        return pieces.isEmpty ? [sentence] : pieces
    }

    private static func isOpener(_ piece: String) -> Bool {
        let bare = piece.lowercased().trimmingCharacters(
            in: CharacterSet(charactersIn: " ,.!?"))
        return openers.contains(bare)
    }

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }
}
