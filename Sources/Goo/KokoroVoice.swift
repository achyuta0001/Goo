import AVFoundation
import GooCore

/// Speech from a local neural model, kept warm in a worker process.
///
/// `AVSpeechSynthesizer` cannot vary stress within a phrase, which is the
/// ceiling every prosody trick eventually hits. Kokoro can, so the shaping this
/// class does is deliberately minimal: normalize the text, set a speed, and let
/// the model decide how the sentence should land.
///
/// The model takes a moment to load and about a third of a second per sentence,
/// so the worker stays alive for the session and the next sentence is
/// synthesized while the current one is still playing.
final class KokoroVoice: NSObject, AVAudioPlayerDelegate {
    /// Where an install puts its pieces.
    struct Install {
        let python: URL
        let server: URL
        let model: URL
        let voices: URL
    }

    var onFinishedAll: (() -> Void)?

    private let install: Install
    let voiceName: String

    private var process: Process?
    private var stdin: FileHandle?
    private var readBuffer = Data()
    private let ioQueue = DispatchQueue(label: "com.goo.kokoro")

    /// Sentences waiting to be synthesized, in the order they were asked for.
    private var pending: [String] = []
    /// Synthesized audio waiting its turn to play.
    private var ready: [(url: URL, pause: TimeInterval)] = []
    private var synthesizing: String?
    private var player: AVAudioPlayer?
    private var generation = 0

    init?(voiceName: String = "af_heart") {
        guard let install = KokoroVoice.locateInstall() else { return nil }
        self.install = install
        self.voiceName = voiceName
        super.init()
    }

    /// True once the first clip has actually reached the speakers.
    var hasStartedPlaying: Bool { player != nil }

    var isSpeaking: Bool {
        player?.isPlaying == true || !ready.isEmpty || !pending.isEmpty || synthesizing != nil
    }

    /// How loud the clip playing now is, 0 to 1 — what the orb's ribbons weave
    /// with while Goo talks. Zero between clips, which is the pause it is.
    var outputLevel: Float {
        guard let player, player.isPlaying else { return 0 }
        player.updateMeters()
        return SpeechLevel.fromDecibels(player.averagePower(forChannel: 0))
    }

    // MARK: - Speaking

    /// - Returns: false when the worker could not be started, so the caller can
    ///   fall back rather than leave the user in silence.
    @discardableResult
    func speak(_ text: String) -> Bool {
        let spoken = SpeechText.normalize(text)
        guard !spoken.isEmpty else { return true }
        guard start() else { return false }

        // Synthesis time scales with sentence length, so the very first clip of
        // an answer is cut short at its first natural boundary. Audio starts
        // roughly twice as soon, and the remainder is synthesized underneath it
        // — the listener hears one continuous sentence either way.
        if isIdle, let (head, tail) = KokoroVoice.splitForFastStart(spoken) {
            pending.append(head)
            pending.append(tail)
        } else {
            pending.append(spoken)
        }
        pumpSynthesis()
        return true
    }

    private var isIdle: Bool {
        player == nil && ready.isEmpty && pending.isEmpty && synthesizing == nil
    }

    /// Splits a long opening sentence at its first comma or dash, provided both
    /// halves are substantial enough to sound deliberate.
    static func splitForFastStart(_ text: String, minimumLength: Int = 45) -> (String, String)? {
        guard text.count >= minimumLength else { return nil }

        let breakCharacters: [Character] = [",", ";", ":", "\u{2014}", "\u{2013}"]
        let head = text.prefix(text.count * 2 / 3)
        guard let index = head.lastIndex(where: { breakCharacters.contains($0) }) else {
            return nil
        }

        let firstPart = String(text[..<text.index(after: index)])
            .trimmingCharacters(in: .whitespaces)
        let rest = String(text[text.index(after: index)...])
            .trimmingCharacters(in: .whitespaces)

        // A stub on either side would be worse than not splitting.
        guard firstPart.count >= 12, rest.count >= 12 else { return nil }
        return (firstPart, rest)
    }

    /// Drops everything queued and stops mid-word, for barge-in.
    func stop() {
        generation += 1
        pending.removeAll()
        ready.removeAll()
        synthesizing = nil
        player?.stop()
        player = nil
    }

    /// Keeps exactly one request in flight: the worker is single-threaded, and
    /// queuing more would not make it faster.
    private func pumpSynthesis() {
        guard synthesizing == nil, !pending.isEmpty, start() else { return }
        let text = pending.removeFirst()
        synthesizing = text

        let request: [String: Any] = [
            "text": text,
            "voice": voiceName,
            "speed": KokoroVoice.speed(for: Settings.shared.speakingRate),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              var line = String(data: data, encoding: .utf8)
        else {
            synthesizing = nil
            return
        }
        line += "\n"
        do {
            try stdin?.write(contentsOf: Data(line.utf8))
        } catch {
            synthesizing = nil
            stop()
        }
    }

    private func finished(synthesizing text: String, url: URL?) {
        synthesizing = nil
        if let url {
            // A clause split for a fast start is still mid-sentence, so it gets
            // a joining beat rather than a full stop.
            let pause = text.hasSuffix(",") || text.hasSuffix(";") || text.hasSuffix(":")
                ? 0.12
                : SpeechText.pause(after: text)
            ready.append((url, pause))
        }
        // Start the next one immediately: synthesis for sentence two should
        // happen while sentence one is still being heard.
        pumpSynthesis()
        playNextIfIdle()
    }

    private func playNextIfIdle() {
        guard player?.isPlaying != true, !ready.isEmpty else { return }
        let next = ready.removeFirst()
        do {
            let player = try AVAudioPlayer(contentsOf: next.url)
            player.delegate = self
            player.volume = 1.0
            // For the orb's speaking ripple: see `outputLevel`.
            player.isMeteringEnabled = true
            player.prepareToPlay()
            self.player = player
            player.play()
        } catch {
            try? FileManager.default.removeItem(at: next.url)
            playNextIfIdle()
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if let url = player.url {
            try? FileManager.default.removeItem(at: url)
        }
        self.player = nil

        let pause = ready.first?.pause ?? 0
        let generationAtFinish = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + min(pause, 0.4)) { [weak self] in
            guard let self, self.generation == generationAtFinish else { return }
            if self.ready.isEmpty && self.pending.isEmpty && self.synthesizing == nil {
                self.onFinishedAll?()
            } else {
                self.playNextIfIdle()
            }
        }
    }

    // MARK: - Worker

    /// Loads the model before it is needed, so the first question of a session
    /// does not wait for it.
    func warmUp() {
        start()
    }

    @discardableResult
    private func start() -> Bool {
        if process?.isRunning == true { return true }

        let proc = Process()
        proc.executableURL = install.python
        proc.arguments = [install.server.path, install.model.path, install.voices.path]

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        // The library logs to stderr; none of it is ours to relay.
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.ioQueue.async { self?.consume(data) }
        }

        do {
            try proc.run()
        } catch {
            return false
        }

        process = proc
        stdin = inPipe.fileHandleForWriting
        readBuffer.removeAll()
        return true
    }

    func shutdown() {
        stop()
        if let stdin {
            try? stdin.write(contentsOf: Data("{\"quit\":true}\n".utf8))
        }
        process?.terminate()
        process = nil
        stdin = nil
    }

    private func consume(_ data: Data) {
        readBuffer.append(data)
        while let newline = readBuffer.firstIndex(of: UInt8(ascii: "\n")) {
            let lineData = readBuffer[readBuffer.startIndex..<newline]
            readBuffer.removeSubrange(readBuffer.startIndex...newline)
            guard let line = String(data: lineData, encoding: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
                  let reply = object as? [String: Any]
            else { continue }

            // The load banner has no path and answers no request.
            if reply["ready"] as? Bool == true { continue }

            let path = reply["path"] as? String
            DispatchQueue.main.async { [weak self] in
                guard let self, let text = self.synthesizing else { return }
                self.finished(synthesizing: text, url: path.map(URL.init(fileURLWithPath:)))
            }
        }
    }

    // MARK: - Install

    /// Maps the app's speaking-rate setting onto Kokoro's speed, where 1.0 is
    /// the model's natural pace.
    static func speed(for rate: Float) -> Double {
        Double(1.0 + (rate - 0.47) * 1.2)
    }

    static var directory: URL {
        Settings.supportDirectory.appendingPathComponent("tts", isDirectory: true)
    }

    /// Returns the install only when every piece of it is present.
    static func locateInstall() -> Install? {
        let base = directory
        let python = base.appendingPathComponent("venv/bin/python")
        let model = base.appendingPathComponent("kokoro-v1.0.onnx")
        let voices = base.appendingPathComponent("voices-v1.0.bin")

        // The worker ships inside the app so it stays in step with this code.
        guard let server = Bundle.main.url(forResource: "kokoro_server", withExtension: "py")
                ?? bundledServerFallback()
        else { return nil }

        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: python.path),
              fm.fileExists(atPath: model.path),
              fm.fileExists(atPath: voices.path)
        else { return nil }

        return Install(python: python, server: server, model: model, voices: voices)
    }

    static var isInstalled: Bool { locateInstall() != nil }

    /// Running from a build directory rather than the assembled app.
    private static func bundledServerFallback() -> URL? {
        let candidate = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/kokoro_server.py")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    /// The voices the shipped model file provides.
    static let availableVoices = [
        "af_heart", "af_bella", "af_nicole", "af_sarah", "af_sky",
        "am_michael", "am_adam", "am_echo", "am_onyx",
        "bf_emma", "bf_isabella", "bm_george", "bm_lewis",
    ]
}
