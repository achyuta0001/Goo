import AVFoundation
import GooCore

/// Speaks the assistant's answers, one sentence at a time as they stream in.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()

    var onFinishedAll: (() -> Void)? {
        didSet { neural?.onFinishedAll = onFinishedAll }
    }
    /// Fires as each sentence starts, so the on-screen caption can follow along.
    var onSentenceStarted: ((String) -> Void)?

    /// The neural engine, when it is installed and selected. Built lazily so a
    /// machine without the model never pays for it.
    private var neural: KokoroVoice?

    private var queued = 0
    /// Counts sentences within an answer, so consecutive ones do not all start
    /// on the same note.
    private var sentenceIndex = 0

    override init() {
        super.init()
        synthesizer.delegate = self
        useNeuralIfChosen()
    }

    /// Picks up a change of engine, or a neural install that has just appeared.
    func useNeuralIfChosen() {
        let wanted = Settings.shared.voiceEngine == .neural && KokoroVoice.isInstalled
        if wanted, neural == nil || neural?.voiceName != Settings.shared.neuralVoice {
            neural?.shutdown()
            neural = KokoroVoice(voiceName: Settings.shared.neuralVoice)
            neural?.onFinishedAll = onFinishedAll
            neural?.warmUp()
        } else if !wanted, neural != nil {
            neural?.shutdown()
            neural = nil
        }
    }

    var isSpeaking: Bool {
        neural?.isSpeaking ?? synthesizer.isSpeaking
    }

    /// When the system voice last started a word. It says where each word
    /// begins but not how loud it is, so the level is a pulse per word.
    private var lastWordAt: TimeInterval?

    /// How loud Goo is talking, 0 to 1, for the orb's speaking ribbons.
    /// The speaking motion used to ride the microphone — the user being quiet — so the
    /// one state about Goo's voice moved to everything but.
    var outputLevel: Float {
        if let neural { return neural.outputLevel }
        guard synthesizer.isSpeaking, let lastWordAt else { return 0 }
        return SpeechLevel.wordPulse(
            secondsSinceWord: ProcessInfo.processInfo.systemUptime - lastWordAt)
    }

    var currentVoiceName: String {
        if neural != nil {
            return "\(Settings.shared.neuralVoice) (neural)"
        }
        return VoiceCatalog.preferred().map { voice in
            let quality = VoiceCatalog.english.first { $0.id == voice.identifier }?.qualityLabel
            return quality.map { "\(voice.name) (\($0))" } ?? voice.name
        } ?? "System default"
    }

    func say(_ text: String) {
        // The neural model does its own phrasing and stress, so the chunking
        // below — which exists to fake those on a synthesizer that cannot do
        // them — would only get in its way.
        // Falling back rather than failing silently: a worker that will not
        // start must not mean the user simply hears nothing.
        if let neural {
            if neural.speak(text) { return }
            neural.shutdown()
            self.neural = nil
        }

        let spoken = SpeechText.normalize(text)
        guard !spoken.isEmpty else { return }

        // The sentence is spoken as several utterances rather than one, because
        // that is the only way to get a pitch contour and a pause inside a
        // sentence out of AVSpeechSynthesizer. Each piece carries its own
        // settings, so the delivery falls, slows and breathes the way a person's
        // does instead of running flat to the full stop.
        let voice = VoiceCatalog.preferred()
        let baseRate = Settings.shared.speakingRate

        for chunk in Prosody.chunks(for: spoken, sentenceIndex: sentenceIndex) {
            let utterance = AVSpeechUtterance(string: chunk.text)
            utterance.voice = voice

            // A little noise on top of the contour. People never repeat a
            // measurement exactly, and the regularity is what gives a
            // synthesizer away once the contour is right.
            let jitter = Speaker.jitter()
            utterance.rate = baseRate + chunk.rateOffset + Float(jitter.rate)
            utterance.pitchMultiplier = chunk.pitch + Float(jitter.pitch)
            utterance.postUtteranceDelay = chunk.pauseAfter
            utterance.volume = chunk.volume

            queued += 1
            synthesizer.speak(utterance)
        }
        sentenceIndex += 1
    }

    /// Small per-sentence variation. Wide enough to break the monotone, narrow
    /// enough that no single sentence sounds wrong on its own.
    private static func jitter() -> (rate: Double, pitch: Double) {
        (rate: Double.random(in: -0.008...0.008), pitch: Double.random(in: -0.015...0.015))
    }

    /// Speaks a sample in a given voice, for the picker.
    /// Speaks a sample in the neural voice named, for the picker.
    func previewNeural(_ voiceName: String) {
        let sample = "Yeah, that's the one — top left, just under the menu bar."
        guard let engine = KokoroVoice(voiceName: voiceName) else { return }
        neural?.stop()
        // Weak, because the engine holds this closure: capturing it strongly
        // is a cycle, and every voice previewed in the picker would leak one —
        // each of which owns a Python worker with a 310MB model behind it.
        engine.onFinishedAll = { [weak engine] in engine?.shutdown() }
        engine.speak(sample)
        previewEngine = engine
    }

    private var previewEngine: KokoroVoice?

    func preview(voiceIdentifier: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let sample = "Yeah, that's the one — top left, just under the menu bar."
        let voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier)
        for chunk in Prosody.chunks(for: sample) {
            let utterance = AVSpeechUtterance(string: chunk.text)
            utterance.voice = voice
            utterance.rate = Settings.shared.speakingRate + chunk.rateOffset
            utterance.pitchMultiplier = chunk.pitch
            utterance.postUtteranceDelay = chunk.pauseAfter
            synthesizer.speak(utterance)
        }
    }

    /// Cuts the current answer off mid-word, for barge-in when the user starts
    /// talking again.
    func stop() {
        queued = 0
        sentenceIndex = 0
        neural?.stop()
        synthesizer.stopSpeaking(at: .immediate)
    }

    func shutdown() {
        neural?.shutdown()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        onSentenceStarted?(utterance.speechString)
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        lastWordAt = ProcessInfo.processInfo.systemUptime
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        queued = max(0, queued - 1)
        if queued == 0 {
            onFinishedAll?()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        queued = max(0, queued - 1)
    }
}
