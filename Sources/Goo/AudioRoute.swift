import CoreAudio
import GooCore
import Foundation

/// Whether Goo's own voice can reach the microphone.
///
/// Echo cancellation exists for one arrangement: sound leaving the built-in
/// speakers and arriving back at the built-in microphone, where a barge-in
/// listener would otherwise hear Goo and interrupt Goo on Goo's own voice. On
/// headphones that path is all but gone — the speakers are on somebody's ears
/// — and switching the voice processor on anyway costs them the system volume.
/// See `VoiceProcessingPolicy`.
///
/// The headphone jack is the case worth knowing about: wired headphones report
/// the built-in transport like the speakers do, and are told apart only by the
/// device's data source.
enum AudioRoute {
    private static let headphones: UInt32 = 0x6864706E  // 'hdpn'

    /// Cautious when it cannot tell. An unknown route is assumed to echo,
    /// because cancelling an echo that is not there costs a volume slider and
    /// failing to cancel one that is costs Goo interrupting itself every time
    /// it speaks.
    static func outputCanReachTheMicrophone() -> Bool {
        guard let device = defaultOutputDevice() else { return true }
        guard let transport = value(kAudioDevicePropertyTransportType, of: device) else {
            return true
        }
        let builtIn = transport == kAudioDeviceTransportTypeBuiltIn
        // Read only where it means something: the jack tells the speakers from
        // headphones on a built-in device, and says nothing about a headset.
        let jack = builtIn && value(kAudioDevicePropertyDataSource, of: device) == headphones
        return EchoPath.canReachMicrophone(
            transportIsBuiltIn: builtIn,
            dataSourceIsHeadphones: jack,
            outputIsAlsoTheMicrophone: device == defaultInputDevice())
    }

    /// Whether the thing playing is also the thing listening, which is what
    /// makes a wireless device a headset rather than a speaker in the room.
    private static func defaultInputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    /// What the route is, for the log — the one place this decision can be
    /// checked after the fact.
    static func describeOutput() -> String {
        guard let device = defaultOutputDevice(),
              let transport = value(kAudioDevicePropertyTransportType, of: device)
        else { return "unknown" }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            let source = value(kAudioDevicePropertyDataSource, of: device)
            return source == headphones ? "headphone jack" : "built-in speakers"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return "bluetooth"
        case kAudioDeviceTransportTypeUSB: return "usb"
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI: return "display"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return "virtual"
        default: return "other"
        }
    }

    /// The microphone Goo should open, or nil to take whatever the system
    /// hands out.
    ///
    /// See `MicrophoneChoice` for why this is not simply "the default input".
    /// The short of it: opening a Bluetooth headset's microphone drags the
    /// device out of A2DP into its hands-free profile, and the profile switch
    /// is a volume change with a slider on screen, every turn.
    static func preferredInputDevice() -> AudioDeviceID? {
        let output = defaultOutputDevice()
        let transport = output.flatMap { value(kAudioDevicePropertyTransportType, of: $0) }
        let bluetooth = transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
        let builtIn = builtInInputDevice()
        let choice = MicrophoneChoice.input(
            outputIsAlsoTheMicrophone: output != nil && output == defaultInputDevice(),
            outputIsBluetooth: bluetooth,
            builtInAvailable: builtIn != nil,
            preferBuiltIn: Settings.shared.preferBuiltInMicrophone)
        Log.mic.notice("microphone \(choice.description, privacy: .public)")
        return choice == .builtIn ? builtIn : nil
    }

    /// What the microphone decision looks like on this machine, in a line, for
    /// `--mictest` and for anyone checking a headset by hand.
    ///
    /// Opens nothing: the whole point is that this can be read without the
    /// microphone being started, which is the act that moves the volume.
    static func describeMicrophone() -> String {
        let output = defaultOutputDevice()
        let input = defaultInputDevice()
        let transport = output.flatMap { value(kAudioDevicePropertyTransportType, of: $0) }
        let bluetooth = transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
        let sameDevice = output != nil && output == input
        let builtIn = builtInInputDevice()
        let choice = MicrophoneChoice.input(
            outputIsAlsoTheMicrophone: sameDevice,
            outputIsBluetooth: bluetooth,
            builtInAvailable: builtIn != nil,
            preferBuiltIn: Settings.shared.preferBuiltInMicrophone)
        return """
            output: \(describeOutput())
            output is also the microphone: \(sameDevice)
            built-in microphone: \(builtIn.map(String.init) ?? "none found")
            goo.mic.preferBuiltIn: \(Settings.shared.preferBuiltInMicrophone)
            Goo will record from: \(choice)
            """
    }

    /// The microphone in the Mac itself: a device on the built-in transport
    /// with something to record from.
    ///
    /// The input scope is what tells it from the speakers, which sit on the
    /// same transport and answer the same transport question.
    private static func builtInInputDevice() -> AudioDeviceID? {
        allDevices().first { device in
            guard value(kAudioDevicePropertyTransportType, of: device)
                == kAudioDeviceTransportTypeBuiltIn else { return false }
            return inputChannelCount(of: device) > 0
        }
    }

    private static func allDevices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return [] }
        var devices = [AudioDeviceID](
            repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devices) == noErr
        else { return [] }
        return devices
    }

    /// How many channels a device can record. Read off the stream
    /// configuration, which is a variable-length structure rather than a
    /// number, and is the only honest way to ask: plenty of output-only
    /// devices answer other input questions perfectly happily.
    private static func inputChannelCount(of device: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
              size > 0
        else { return 0 }
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, buffer) == noErr
        else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(
            buffer.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func value(
        _ selector: AudioObjectPropertySelector, of device: AudioDeviceID
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }
}
