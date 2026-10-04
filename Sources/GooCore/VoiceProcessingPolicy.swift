import Foundation

/// Whether the microphone keeps echo cancellation on between turns.
///
/// Voice processing is wanted while Goo is speaking, so the microphone that is
/// open for barge-in does not hear Goo's own voice. It was therefore switched
/// on for a watching session and off again for the next hold — and switching
/// it *off* cannot be done in place. It needs a new engine, whose input node
/// has it off from the start, and that rebuild runs at the moment the user has
/// already started talking:
///
///     23:04:59.126  start mode=command
///     23:04:59.312  engine rebuilt: voice processing off
///     23:04:59.546  input bound after 233ms
///     23:04:59.559  engine running
///
/// Four hundred and thirty-three milliseconds between the chord going down and
/// anything being captured. That is the swallowed first word, and it is not a
/// race or a rare path: it happens whenever somebody answers Goo quickly.
/// `settle()` was built to pay this cost in dead time and cannot help, because
/// it runs when Goo reaches idle and the chord arrived while Goo was still
/// speaking.
///
/// The same toggle moves the system volume. `AUVoiceProcessingIO` ducks other
/// audio while it is active, so every transition is an audible step in
/// whatever else is playing — four of them in twenty-four seconds of ordinary
/// use.
///
/// So the default is to leave it on. Nothing is rebuilt, nothing flaps, and
/// the first word survives.
///
/// And on headphones it is not switched on at all. Measured 2026-09-20:
/// starting the voice processor writes the *output device's* volume —
/// `AudioObjectSetPropertyData` on `['volm', 'outp']` against the headset's
/// own UID — which is the system volume slider appearing on screen and the
/// level moving under the user's hand. That is the price of echo
/// cancellation, and on headphones there is almost nothing to cancel: the
/// speakers are on somebody's ears rather than pointed at the microphone. The
/// built-in speakers keep it, because there the echo is real and barge-in
/// would otherwise trigger on Goo's own voice.
///
/// What this costs is unmeasured, which is why `keepOn` exists rather than the
/// old behaviour simply being deleted: hold-to-talk was written for a mono
/// input with no automatic gain control, and whether echo cancellation and AGC
/// hurt recognition on a held chord has never been tested against real speech.
/// `goo.mic.keepVoiceProcessing` turns this back off for anyone who wants to
/// hear the difference.
public enum VoiceProcessingPolicy {
    /// - Parameters:
    ///   - watching: whether the microphone is open while Goo speaks, which is
    ///     the case echo cancellation exists for.
    ///   - keepOn: whether to leave it on once on, rather than switching it
    ///     per mode.
    ///   - echoPath: whether Goo's own voice can reach the microphone at all —
    ///     true for the built-in speakers, false for headphones of any kind.
    public static func wanted(watching: Bool, keepOn: Bool, echoPath: Bool) -> Bool {
        // Nothing to cancel, and cancelling it anyway costs the user their
        // volume. See the note above.
        guard echoPath else { return false }
        return keepOn || watching
    }
}
