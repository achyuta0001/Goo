import Foundation

/// Which microphone Goo opens, when the one the system would hand it costs
/// something to open.
///
/// Half of the volume-slider bug was echo cancellation writing the output
/// device's volume, and `EchoPath` closed that. The writes carried on anyway,
/// clustered on the microphone being opened at all, and the mechanism is not
/// CoreAudio's: a Bluetooth headset that is also the default output has to
/// leave A2DP for its hands-free profile the moment something wants its
/// microphone, and that profile switch is a volume change with a slider on
/// screen. Every turn. Nothing Goo does inside the engine can avoid it while
/// the headset's microphone is the one being opened.
///
/// So this asks a different question: does Goo have to use that microphone?
/// Somebody wearing a headset chose it to *listen* with. Nothing in that
/// choice says their voice should go through a narrowband hands-free channel
/// when a perfectly good microphone is built into the Mac in front of them.
///
/// The rule is deliberately narrower than "output is also the input", which
/// is what `EchoPath` asks. A USB interface is frequently both, and the
/// microphone plugged into it is one somebody went out and bought; there is
/// no profile switch there and no volume write, so there is nothing to buy by
/// moving and a real microphone to lose. Bluetooth is where the cost is, and
/// Bluetooth is where this fires.
public enum MicrophoneChoice {
    /// Which device the engine should be pointed at. Not a device id: the
    /// decision is testable and the lookup is not.
    public enum Device: Equatable, CustomStringConvertible {
        /// The microphone in the Mac, chosen over the one the system default
        /// would give.
        case builtIn
        /// Whatever the system would hand out, which is what Goo has always
        /// done and what it still does everywhere but the headset case.
        case systemDefault

        public var description: String {
            switch self {
            case .builtIn: return "built-in"
            case .systemDefault: return "system default"
            }
        }
    }

    /// - Parameters:
    ///   - outputIsAlsoTheMicrophone: the default input is the same device as
    ///     the default output, which is what makes something a headset rather
    ///     than a speaker in the room.
    ///   - outputIsBluetooth: where the profile switch — and so the cost —
    ///     lives.
    ///   - builtInAvailable: whether there is a microphone in the Mac to
    ///     prefer. A Mac mini with nothing plugged in has none, and a profile
    ///     switch is better than no input at all.
    ///   - preferBuiltIn: `goo.mic.preferBuiltIn`, for anyone who wants the
    ///     headset microphone and does not mind the slider — somebody wearing
    ///     one across the room is the case that wants it.
    public static func input(
        outputIsAlsoTheMicrophone: Bool,
        outputIsBluetooth: Bool,
        builtInAvailable: Bool,
        preferBuiltIn: Bool
    ) -> Device {
        guard preferBuiltIn, builtInAvailable,
              outputIsBluetooth, outputIsAlsoTheMicrophone
        else { return .systemDefault }
        return .builtIn
    }
}
