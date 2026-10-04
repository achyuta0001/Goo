import Foundation

/// Decides when talking over Goo counts as an interruption, and when the
/// interruption has finished being said.
///
/// The trigger is recognised words rather than loudness. A cough, a door or a
/// keyboard produce no transcript and are ignored — and because the
/// interruption *becomes* the next question, a false trigger costs twice: it
/// kills the answer and sends noise to the model.
///
/// Nothing here touches audio or AppKit, which is the point: the rule most
/// likely to be wrong is the one that can be tested at a desk.
public struct BargeIn {
    public enum Decision: Equatable {
        /// Not an interruption, or nothing has changed.
        case ignore
        /// Stop speaking, now.
        case fire
        /// They have stopped talking; send what they said as the turn.
        case send
    }

    /// Two rather than one, because a single stray token is the shape a
    /// mis-recognition takes. A starting guess, to be argued with using real
    /// transcripts rather than defended.
    private let minimumWords: Int

    /// How long a transcript must stand unchanged before the turn is sent.
    private let silence: TimeInterval

    private var fired = false
    private var sent = false
    private var lastChange: TimeInterval?

    /// A running record of the words heard since the last `fire` (or since
    /// `reset`) — not the turn payload. The caller does not read this after
    /// a `.send`: it takes the recogniser's own final transcript instead,
    /// via `speech.stop { … }`. That also means nothing here stops a
    /// `heard` call that arrives after `.send` from overwriting this string
    /// with words that will never be surfaced — harmless only because
    /// nobody reads `transcript` past that point today.
    private(set) public var transcript = ""

    public init(minimumWords: Int = 2, silence: TimeInterval = 1.0) {
        self.minimumWords = minimumWords
        self.silence = silence
    }

    /// A partial transcript arrived.
    public mutating func heard(_ transcript: String, at time: TimeInterval) -> Decision {
        let words = transcript.split(whereSeparator: { $0.isWhitespace })
        guard words.count >= minimumWords else { return .ignore }

        if transcript != self.transcript {
            self.transcript = transcript
            lastChange = time
        }

        guard !fired else { return .ignore }
        fired = true
        return .fire
    }

    /// No new words have arrived; has the user stopped talking?
    public mutating func tick(at time: TimeInterval) -> Decision {
        guard fired, !sent, let lastChange else { return .ignore }
        guard time - lastChange >= silence else { return .ignore }
        sent = true
        return .send
    }

    public mutating func reset() {
        fired = false
        sent = false
        lastChange = nil
        transcript = ""
    }
}
