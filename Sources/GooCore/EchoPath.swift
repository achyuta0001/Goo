import Foundation

/// Whether sound leaving Goo can arrive back at the microphone.
///
/// This decides whether echo cancellation is worth its price, and the price is
/// real: starting the voice processor writes the output device's own volume,
/// which is a slider appearing on somebody's screen and their level moving
/// under their hand.
///
/// The first version asked one question — is this the built-in speakers — and
/// called everything else headphones. Far too wide. A Bluetooth speaker on a
/// desk, a USB interface feeding monitors, a display's speakers over HDMI: each
/// has a loud path straight back to the microphone, and each would have lost
/// echo cancellation and begun interrupting Goo on Goo's own voice, which is
/// the failure the whole mechanism exists to prevent.
///
/// What actually means headphones is narrower, and it is two things: the
/// headphone jack, or a wireless device that is *also* the microphone. The
/// second is what a headset is and what a speaker is not — a speaker in a room
/// is rarely the thing listening.
public enum EchoPath {
    /// - Parameters:
    ///   - transportIsBuiltIn: the device hangs off the Mac itself, which
    ///     covers both the internal speakers and the headphone jack.
    ///   - dataSourceIsHeadphones: for a built-in device, whether something is
    ///     plugged into the jack.
    ///   - outputIsAlsoTheMicrophone: the default input is this same device,
    ///     which is what makes a wireless device a headset rather than a
    ///     speaker.
    public static func canReachMicrophone(
        transportIsBuiltIn: Bool,
        dataSourceIsHeadphones: Bool,
        outputIsAlsoTheMicrophone: Bool
    ) -> Bool {
        if transportIsBuiltIn { return !dataSourceIsHeadphones }
        // Anything else is assumed to be in the room and audible to the
        // microphone unless it is demonstrably worn: the two mistakes are not
        // symmetrical. Cancelling an echo that is not there costs a volume
        // slider; failing to cancel one that is costs Goo interrupting itself
        // every time it speaks.
        return !outputIsAlsoTheMicrophone
    }
}
