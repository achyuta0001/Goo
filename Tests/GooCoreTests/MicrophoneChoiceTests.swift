import XCTest
@testable import GooCore

/// Which microphone Goo records from when the output is a headset.
///
/// The case this exists for is one arrangement: a Bluetooth headset that is
/// both the default output and the default input. Opening its microphone
/// forces the device out of A2DP into its hands-free profile, and that switch
/// is itself a volume change with a slider on screen — which is the half of
/// the volume bug that survived turning the voice processor off.
final class MicrophoneChoiceTests: XCTestCase {
    func testABluetoothHeadsetHandsTheMicrophoneBackToTheMac() {
        XCTAssertEqual(
            MicrophoneChoice.input(
                outputIsAlsoTheMicrophone: true, outputIsBluetooth: true,
                builtInAvailable: true, preferBuiltIn: true),
            .builtIn)
    }

    func testAUsbInterfaceKeepsItsOwnMicrophone() {
        // The reason to move is the profile switch, and a wired interface has
        // none. Somebody with a microphone plugged into an audio interface
        // chose that microphone; taking it away and recording the laptop
        // instead would be a downgrade nobody asked for.
        XCTAssertEqual(
            MicrophoneChoice.input(
                outputIsAlsoTheMicrophone: true, outputIsBluetooth: false,
                builtInAvailable: true, preferBuiltIn: true),
            .systemDefault)
    }

    func testBluetoothSpeakersAreLeftAloneBecauseTheyAreNotTheMicrophone() {
        // A speaker in the room is not listening, so nothing is being taken
        // out of A2DP and there is nothing to move away from.
        XCTAssertEqual(
            MicrophoneChoice.input(
                outputIsAlsoTheMicrophone: false, outputIsBluetooth: true,
                builtInAvailable: true, preferBuiltIn: true),
            .systemDefault)
    }

    func testWithNoBuiltInMicrophoneTheHeadsetKeepsTheJob() {
        // A Mac mini with nothing plugged in has no microphone to prefer.
        // Better a profile switch than no input at all.
        XCTAssertEqual(
            MicrophoneChoice.input(
                outputIsAlsoTheMicrophone: true, outputIsBluetooth: true,
                builtInAvailable: false, preferBuiltIn: true),
            .systemDefault)
    }

    func testTheSettingTurnsTheWholeRuleOff() {
        // For anyone who wants the headset microphone and does not mind the
        // slider — a headset worn away from the Mac is the obvious case.
        XCTAssertEqual(
            MicrophoneChoice.input(
                outputIsAlsoTheMicrophone: true, outputIsBluetooth: true,
                builtInAvailable: true, preferBuiltIn: false),
            .systemDefault)
    }

    func testTheChoiceSaysWhyItWentTheWayItDid() {
        // The log line is how this gets checked after the fact, the way
        // `route out=… echoPath=…` is.
        XCTAssertEqual(
            MicrophoneChoice.input(
                outputIsAlsoTheMicrophone: true, outputIsBluetooth: true,
                builtInAvailable: true, preferBuiltIn: true).description,
            "built-in")
        XCTAssertEqual(
            MicrophoneChoice.input(
                outputIsAlsoTheMicrophone: false, outputIsBluetooth: false,
                builtInAvailable: true, preferBuiltIn: true).description,
            "system default")
    }
}
