import AppKit
import AVFoundation
import GooCore
import Speech

/// On-device speech recognition fed from the microphone.
///
/// `requiresOnDeviceRecognition` keeps every word on the Mac: no audio leaves
/// the machine, there is no per-minute cost, and it works offline.
final class SpeechInput: NSObject {
    /// Fires as words land, for the menu-bar live caption.
    var onPartial: ((String) -> Void)?

    /// Replaceable, because switching voice processing off on a node that
    /// has had it on does not give the microphone back — see
    /// `applyVoiceProcessing(wanted:)`.
    private var engine = AVAudioEngine()

    /// Whether voice processing is on for the engine as it stands now.
    ///
    /// Tracked rather than asked, because the question is not what the node
    /// reports but whether the setting has to be changed at all — and it is
    /// the changing of it, in one direction, that does the damage.
    private var voiceProcessing = false
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var best = ""
    private var finish: ((String) -> Void)?
    private var finishTimer: Timer?

    /// When the current recognition session began, and whether it has heard a
    /// word yet.
    ///
    /// Both are about one *session*, not one listen. `SFSpeechRecognizer` ends
    /// sessions of its own accord — on sustained silence, and at a duration
    /// limit — and a watching session is replaced in place when it does, so
    /// there can be several of them inside a single stretch of listening.
    private var sessionStartedAt: Date?
    private var sessionHeardWords = false

    /// How many buffers the tap has been handed this session.
    ///
    /// The one question the log could not answer. A microphone that is open
    /// and silent and a microphone that is delivering audio the recogniser
    /// makes nothing of look identical from outside — both end as
    /// `kAFAssistantErrorDomain 1110`, no speech detected, on an engine the
    /// log says is running with the right format. Counting the buffers
    /// separates them, and they are different bugs with different fixes.
    ///
    /// Written from the audio thread and read on the main one. A count that
    /// is off by a buffer does not change which of the two it is.
    private var buffersThisSession = 0

    /// How long a session must have lasted before its ending is treated as the
    /// recogniser finishing normally rather than failing on the spot. A
    /// session that dies immediately would otherwise be reopened immediately,
    /// and the recogniser's callbacks arrive on the main queue, so that is a
    /// spin rather than a recovery.
    private static let minimumSessionBeforeRenewal: TimeInterval = 0.5

    var isListening: Bool { engine.isRunning }

    /// Announces itself once, at construction.
    ///
    /// Partly because it says what the recogniser looked like before anything
    /// touched it, and partly because it is the line that proves the rest of
    /// these reach the unified log at all. A menu-bar app launched from
    /// Finder has no standard output, and the mic path cannot be driven from
    /// a test flag — so without something written on every launch there is no
    /// way to tell an instrument that is quiet from one that is not running.
    override init() {
        super.init()
        Log.mic.notice("""
            speech input ready recognizer=\(self.recognizer != nil, privacy: .public) \
            available=\(self.recognizer?.isAvailable ?? false, privacy: .public) \
            onDevice=\(self.recognizer?.supportsOnDeviceRecognition ?? false, privacy: .public)
            """)
    }

    /// Who is waiting for the words decides the audio path.
    ///
    /// `.command` is hold-to-talk: the user presses the chord and speaks
    /// immediately, and voice processing's automatic gain has not settled in
    /// that instant — measured clipping the first word. `.watching` is
    /// barge-in: the microphone has been open for the whole length of Goo's
    /// own answer by the time the user might interrupt, so gain settled long
    /// ago, and voice processing's echo cancellation is what keeps the
    /// recogniser from hearing Goo's own voice come back through the
    /// speakers.
    enum Mode {
        case command
        case watching
    }

    private(set) var mode: Mode = .command

    enum StartError: Error {
        case recognizerUnavailable
        case engineFailed(Error)
        case monoFormatUnavailable
    }

    func start(for mode: Mode = .command) throws {
        // A previous `stop(completion:)` may still be waiting on its settle
        // timer, or on a late final result from the recogniser, when this
        // runs — grabbing the chord, or Goo starting to speak again, does not
        // wait for that to finish first. Left alone, that old completion
        // would eventually fire holding whatever `best` *this* session has
        // produced by then: someone else's words handed to whoever asked for
        // the last session's. Resolved now instead, with whatever the old
        // session actually had — `deliver()` sends it to its own caller and
        // clears `finish`/`finishTimer`/`task` before any of that is reused
        // below. A no-op, via `deliver()`'s own guard, when nothing is
        // pending.
        deliver()
        self.mode = mode
        Log.mic.notice("""
            start mode=\(String(describing: mode), privacy: .public) \
            engineRunning=\(self.engine.isRunning, privacy: .public) \
            recognizerAvailable=\(self.recognizer?.isAvailable ?? false, privacy: .public)
            """)
        guard let recognizer, recognizer.isAvailable else { throw StartError.recognizerUnavailable }

        do {
            try beginSession(for: mode, with: recognizer)
        } catch {
            guard case StartError.engineFailed(_) = error else { throw error }
            // A start that throws leaves the engine prepared but not running.
            // `stopEngine()` used to skip such an engine because it was not
            // running, so nothing ever reset it, and from then on voice
            // processing could not be toggled either — the second error in
            // the trace was `-10849`, the audio unit refusing because it was
            // already initialised. Every later turn inherited that. One
            // clean engine and one retry; a failure on top of that is real.
            rebuildEngine(reason: "a start that failed")
            Log.mic.notice("retrying on a fresh engine")
            do {
                try beginSession(for: mode, with: recognizer)
            } catch {
                rebuildEngine(reason: "a retry that failed too")
                throw error
            }
        }
    }

    /// One attempt at opening the microphone: the audio path, the recogniser
    /// session on top of it, and the engine running.
    ///
    /// Separate from `start(for:)` so it can be attempted twice against two
    /// different engines without the bookkeeping above it happening twice.
    private func beginSession(for mode: Mode, with recognizer: SFSpeechRecognizer) throws {
        // Read before `stopEngine()`, which is what makes it false.
        let interrupting = engine.isRunning
        stopEngine()
        best = ""

        // Asked fresh every session rather than cached: headphones come and
        // go mid-conversation, and the answer decides whether the user's
        // volume slider is about to move.
        let echoPath = AudioRoute.outputCanReachTheMicrophone()
        let wantsProcessing = VoiceProcessingPolicy.wanted(
            watching: mode == .watching,
            keepOn: Settings.shared.keepVoiceProcessing,
            echoPath: echoPath)
        Log.mic.notice("""
            route out=\(AudioRoute.describeOutput(), privacy: .public) \
            echoPath=\(echoPath, privacy: .public) \
            voiceProcessing=\(wantsProcessing, privacy: .public)
            """)
        applyVoiceProcessing(wanted: wantsProcessing, interrupting: interrupting)
        // Read after the toggle, not before: `applyVoiceProcessing` can
        // replace the engine, and the node belonging to the engine that was
        // there when this function started would be a node nothing is going
        // to run.
        let input = engine.inputNode
        bindPreferredMicrophone(on: input)

        try openSession(on: input, with: recognizer)

        engine.prepare()
        do {
            try engine.start()
            Log.mic.notice("engine running")
        } catch {
            // The failure this file kept no record of. Domain, code and
            // userInfo, because the one that happened carried `canPerformIO`
            // in userInfo and nothing but a number anywhere else.
            let ns = error as NSError
            Log.mic.error("""
                engine would not start: \(ns.domain, privacy: .public) \
                \(ns.code, privacy: .public) \
                \(String(describing: ns.userInfo), privacy: .public)
                """)
            input.removeTap(onBus: 0)
            task?.cancel()
            task = nil
            request = nil
            throw StartError.engineFailed(error)
        }
    }

    /// Puts the audio path into the state this mode needs, by whichever route
    /// actually works.
    ///
    /// Turning voice processing **on** is fine, and measured: the tap's format
    /// becomes nine channels at 48kHz, which `openSession` already copies
    /// channel 0 out of, and the engine runs.
    ///
    /// Turning it **off** again on the same node is not. The node does not go
    /// back to the microphone; it reports two channels at 44100, which is what
    /// `AVAudioEngine` gives an input node bound to nothing, and the engine
    /// then refuses to start at all — `canPerformIO`. From the log of
    /// 2026-09-14, one hold-to-talk after one answer:
    ///
    ///     start mode=command   voice processing off  ch=1 sr=48000  running
    ///     start mode=watching  voice processing on   ch=9 sr=48000  running
    ///     start mode=command   voice processing off  ch=2 sr=44100  would not start
    ///
    /// So the off direction is done by building a new engine instead, whose
    /// input node has voice processing off to begin with and is bound to the
    /// real device. Rebuilding only on the transition, rather than every
    /// turn, keeps it to the same rate the toggle happened at before.
    /// - Parameter interrupting: whether the engine was running when this
    ///   turn began, which means the user reached for the chord while Goo
    ///   was still speaking.
    private func applyVoiceProcessing(wanted: Bool, interrupting: Bool) {
        guard wanted != voiceProcessing else { return }
        guard wanted else {
            // Never rebuild inside an interruption.
            //
            // Tearing down a live voice-processing engine and building
            // another in the same breath leaves the device unbound, and the
            // log is unambiguous about what that costs: the formats never
            // agreed inside 400ms, the start failed with `-10868`, and the
            // engine the retry produced reported `ch=1/48000` and delivered
            // `buffers=0` for eight seconds. Goo looked like it was
            // listening and was not, which is the whole of "the second time
            // I call it, it doesn't listen".
            //
            // Leaving voice processing on costs nothing here, by barge-in's
            // own measurement. It is turned off for hold-to-talk because its
            // automatic gain has not settled and clips the first word — but
            // an interruption happens after it has been running for the
            // length of an answer, which is exactly when it has settled. The
            // nine-channel path is the one barge-in already listens on.
            //
            // The next hold that starts from a stopped engine rebuilds as
            // usual, so this corrects itself rather than latching. Read back
            // line by line and true: nothing but `rebuildEngine` clears
            // `voiceProcessing`, and `stopEngine()` — the only thing that runs
            // between the interruption and the next hold — leaves it alone, so
            // the flag is still on when `beginSession` next reads it off an
            // idle engine and `interrupting` is false.
            //
            // It does not correct itself *here*, though, which is what the log
            // says and reading did not. Over fourteen days: seven `engine
            // rebuilt: settling while idle`, four `voice processing left on`,
            // and `engine rebuilt: voice processing off` exactly zero times.
            // `settle()` runs on every idle HUD refresh and gets there within
            // seconds — on 2026-09-16 the interruption was at 22:06:44.392 and
            // the rebuild at 22:06:48.841 — so by the time a hold arrives the
            // engine is already mono and the branch below is skipped by the
            // `wanted != voiceProcessing` guard. The line to look for after an
            // interruption is the settling one; this branch is the fallback
            // for when `settle()` has not been able to run.
            if interrupting {
                Log.mic.notice("voice processing left on: interrupting a live session")
                return
            }
            rebuildEngine(reason: "voice processing off")
            waitForTheDeviceToComeBack()
            return
        }
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            voiceProcessing = true
            Log.mic.notice("voice processing on")
        } catch {
            // Carrying on without it is the right failure: being unable to
            // interrupt is smaller than refusing to listen.
            Log.mic.error("""
                voice processing would not turn on: \
                \(String(describing: error), privacy: .public)
                """)
            Diagnostics.lastListenError = "voice processing unavailable: \(error)"
        }
    }

    /// Points the engine at the microphone `MicrophoneChoice` picked, when
    /// that is not the one the system would hand out.
    ///
    /// Per-process, on this engine's input unit: the system's own default
    /// input is left exactly where the user put it. Changing *that* would be
    /// an app reaching into somebody's Sound settings to fix its own problem,
    /// and it would outlive Goo quitting.
    ///
    /// After `applyVoiceProcessing`, because a rebuild there replaces the
    /// engine and a new one comes up on the default device again.
    private func bindPreferredMicrophone(on input: AVAudioInputNode) {
        guard let device = AudioRoute.preferredInputDevice() else { return }
        let unit = input.auAudioUnit
        guard unit.deviceID != device else { return }
        do {
            try unit.setDeviceID(device)
            Log.mic.notice("microphone bound device=\(device, privacy: .public)")
            // The device changes underneath the node, and the node's two
            // formats come back separately — the same race a rebuild has, and
            // the tap downstream reads the one that lags.
            waitForTheDeviceToComeBack()
        } catch {
            // Not fatal: the system default is a working microphone, and the
            // cost of failing here is the volume slider this was meant to
            // stop, not a turn that cannot listen.
            let ns = error as NSError
            Log.mic.error("""
                microphone would not bind: \(ns.domain, privacy: .public) \
                \(ns.code, privacy: .public)
                """)
        }
    }

    /// Blocks briefly until the input node is bound to a real device again.
    ///
    /// A new `AVAudioEngine` does not come with the microphone attached. Its
    /// input node reports two channels at 44100 — what `AVAudioEngine` says
    /// when it is bound to nothing — for some time after voice processing has
    /// been torn down, and starting an engine in that state fails with
    /// `canPerformIO`. Rebuilding was written on the assumption that a fresh
    /// engine is a bound one; a log on 2026-09-14 shows two rebuilds in a row
    /// both reporting 2/44100, and an earlier one on the same day binding
    /// immediately. It is a race, and the fix has to wait rather than assume.
    ///
    /// Blocking the main thread is the lesser evil here. It happens only on a
    /// mode change, only for as long as the device actually takes, and the
    /// alternative is a turn that cannot listen at all. The budget is a
    /// guess; the log says what it really costs, which is what will settle it.
    private func waitForTheDeviceToComeBack() {
        let deadline = Date().addingTimeInterval(0.4)
        let started = Date()
        while Date() < deadline {
            let node = engine.inputNode
            let hardware = node.inputFormat(forBus: 0)
            let output = node.outputFormat(forBus: 0)
            // Both sides, not just the hardware one.
            //
            // Waiting on `inputFormat` alone was wrong and the log said so:
            // it returned bound after 293ms with `hw=ch1/48000` while the
            // node's *output* — the format the tap and the engine actually
            // use — was still the unbound 2 channels at 44100. The tap went
            // on against that and the start failed with `-10868`, and the
            // retry only worked because the output caught up in the 17ms it
            // took to get there. The two come back separately; the one that
            // matters is the one everything downstream reads.
            if hardware.channelCount > 0,
               output.channelCount == hardware.channelCount,
               output.sampleRate == hardware.sampleRate {
                let waited = Date().timeIntervalSince(started)
                // Zero is the answer worth having as much as any other: it
                // says the wait is unnecessary and can come out again.
                Log.mic.notice("input bound after \(Int(waited * 1000), privacy: .public)ms")
                return
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        let node = engine.inputNode
        Log.mic.error("""
            input never agreed within 400ms: \
            out=ch\(node.outputFormat(forBus: 0).channelCount, privacy: .public)/\
            \(node.outputFormat(forBus: 0).sampleRate, privacy: .public) \
            hw=ch\(node.inputFormat(forBus: 0).channelCount, privacy: .public)/\
            \(node.inputFormat(forBus: 0).sampleRate, privacy: .public)
            """)
    }

    /// Puts the audio path back to the one hold-to-talk wants, in dead time.
    ///
    /// An interruption deliberately keeps voice processing on, because
    /// rebuilding between the chord and the first word is what left the
    /// microphone dead. That leaves the setting on afterwards, and the next
    /// hold from an idle engine would have rebuilt in the one place a
    /// rebuild must not happen — inside a turn, where it blocks the main
    /// thread for as long as the device takes to come back, and where it has
    /// already been seen not to come back at all.
    ///
    /// This is where that rebuild happens, and the log now says so rather than
    /// the reading: fourteen days of it hold seven `engine rebuilt: settling
    /// while idle` and not one `engine rebuilt: voice processing off`. Every
    /// correction has been paid for in dead time, which is the whole claim.
    ///
    /// What it costs when it runs, measured across those seven: 55, 252, 257,
    /// 269, 371 and 562ms of blocked main thread. The high end is twice the
    /// 190–293ms this was written against and well past the 400ms budget in
    /// `waitForTheDeviceToComeBack`, which is an argument for it staying out
    /// here and not an argument against the wait.
    ///
    /// Doing it while Goo is idle costs the user nothing: there is no turn
    /// waiting on it, and if the device takes its time nobody is listening
    /// for a first word. Called when the app settles.
    func settle() {
        guard voiceProcessing, !engine.isRunning, finish == nil else { return }
        Log.mic.notice("settling: putting voice processing back off while idle")
        rebuildEngine(reason: "settling while idle")
        waitForTheDeviceToComeBack()
    }

    /// Throws the audio path away and builds a new one.
    ///
    /// The tap, the request and the task all belong to the engine being
    /// dropped, so they go with it: `stopEngine()` first, and the recogniser
    /// session is reopened by whoever called this, against the new node.
    private func rebuildEngine(reason: String) {
        stopEngine()
        task?.cancel()
        task = nil
        request = nil
        engine = AVAudioEngine()
        voiceProcessing = false
        Log.mic.notice("engine rebuilt: \(reason, privacy: .public)")
    }

    /// Opens a recognition session on the input node: a fresh request, the tap
    /// that feeds it, and the task that reads it back.
    ///
    /// Separate from `start(for:)` because a session is not the same thing as
    /// a listen. The engine, the tap and the microphone can all be perfectly
    /// healthy while the recogniser has decided it is finished, and while Goo
    /// is watching for an interruption that is the ordinary case rather than a
    /// rare one — most answers are not talked over, and sustained silence is
    /// exactly what ends a session. So the recogniser is replaceable on its
    /// own, without the engine being stopped and started underneath it.
    /// What is on this Mac right now: the apps that have windows, and the
    /// folders beside the one agents work in, which is where somebody's
    /// projects usually are.
    ///
    /// Cached for half a minute: a watching listen renews its session every
    /// time the recogniser ends one on its own, and the answer does not change
    /// between renewals.
    ///
    /// Folders only when somebody picked the agent folder and it is not home
    /// itself. The default is home, whose siblings are the other accounts in
    /// `/Users` — no use as hints, and not something to hand a recogniser
    /// that may not be on this Mac.
    private static var cachedVocabulary: (words: [String], at: Date)?

    private static func vocabulary() -> [String] {
        if let cached = cachedVocabulary, Date().timeIntervalSince(cached.at) < 30 {
            return cached.words
        }
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
        var folders: [String] = []
        let agentFolder = Settings.shared.agentDirectory.standardizedFileURL
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL
        if Settings.shared.agentDirectoryWasPicked, agentFolder != home {
            folders = ((try? FileManager.default.contentsOfDirectory(
                at: agentFolder.deletingLastPathComponent(),
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .map(\.lastPathComponent)
                .sorted()
        }
        let words = SpeechVocabulary.phrases(apps: apps, folders: folders)
        cachedVocabulary = (words, Date())
        return words
    }

    private func openSession(on input: AVAudioInputNode, with recognizer: SFSpeechRecognizer) throws {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Spoken text arrives as an unbroken run of words otherwise. It matters
        // twice over: dictation types what comes out, so the user gets a
        // paragraph with no full stops, and the model reads the same run and
        // has to guess where one thought ended and the next began.
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        // The names people say to Goo that everyday recognition gets wrong:
        // tools, apps, their own projects. See `SpeechVocabulary`.
        request.contextualStrings = Self.vocabulary()

        // Voice processing, when it is on, changes the tap's format to nine
        // channels, not one, and the recogniser wants mono — feed it the nine
        // straight and it never raises, it just never hears anything either.
        // An AVAudioConverter downmix comes back silent too, because this
        // format carries no channel layout for the matrix to work from. So
        // each buffer is copied by hand instead: channel 0 out of however
        // many, into a fresh mono buffer. That happens unconditionally, mode
        // or no — copying channel 0 of an already-mono buffer is a no-op, and
        // a second path here would only be a second way to get it wrong.
        // Measured at 0.018ms per callback — free at any rate buffers can
        // plausibly arrive at.
        //
        // The tap is reinstalled with each session rather than left in place
        // and pointed at the new request, because it runs on the audio thread:
        // capturing one request for the life of one tap means that thread only
        // ever reads something that cannot change under it.
        let nativeFormat = input.outputFormat(forBus: 0)
        // Logged every session rather than only on failure: nine channels
        // where one was expected is what a dead microphone looked like the
        // last time, and it cannot be seen from anywhere else. Both formats,
        // because they disagree exactly when the node has come unbound from
        // the device — which is the state everything else here goes wrong in.
        let hardwareFormat = input.inputFormat(forBus: 0)
        Log.mic.notice("""
            session format ch=\(nativeFormat.channelCount, privacy: .public) \
            sr=\(nativeFormat.sampleRate, privacy: .public) \
            hw=ch\(hardwareFormat.channelCount, privacy: .public)/\
            \(hardwareFormat.sampleRate, privacy: .public) \
            onDevice=\(recognizer.supportsOnDeviceRecognition, privacy: .public)
            """)

        input.removeTap(onBus: 0)
        // No format is passed.
        //
        // Handing `installTap` a format it disagrees with does not return an
        // error, it raises an Objective-C exception, and Swift cannot catch
        // that — the process dies. It killed Goo twice on 2026-09-14, both
        // times on the hold after an answer, with `AVAudioEngineImpl::
        // InstallTapOnNode` at the top of the trace and "Goo just closes
        // itself" as the report.
        //
        // The format was read from this same node three lines earlier, so the
        // disagreement is not a mistake in what was read: the node can rebind
        // between the read and the install, and a race that ends in abort()
        // cannot be guarded by reading more carefully. Passing nil asks the
        // node for its own format at the moment of installation, which is the
        // one value that cannot be stale.
        //
        // The mono buffer is then built from what actually arrives.
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let src = buffer.floatChannelData?[0],
                  let monoFormat = AVAudioFormat(
                    standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
                  let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameCapacity)
            else { return }
            mono.frameLength = buffer.frameLength
            if let dst = mono.floatChannelData?[0] {
                memcpy(dst, src, Int(buffer.frameLength) * MemoryLayout<Float>.size)
            }
            request.append(mono)
            self?.buffersThisSession += 1
            self?.report(level: Self.loudness(of: buffer))
        }

        task?.cancel()
        sessionStartedAt = Date()
        sessionHeardWords = false
        buffersThisSession = 0
        // Adopted only once the tap is installed and nothing above can still
        // throw. A renewal that failed after claiming `self.request` would
        // leave it naming a request with no tap and no task while the engine
        // kept running — `isListening` still true, so `beginWatching()` never
        // reopens, and the microphone stays lit over a recogniser that cannot
        // hear. That is the failure this whole session-renewal path exists to
        // end, and claiming the field early is a way to reintroduce it.
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            // `request` here is the local just captured above, not
            // `self.request` — so once a later session has moved
            // `self.request` on to its own fresh instance, this stale
            // callback (a cancelled task's recogniser can still deliver one
            // more result after `cancel()`) no longer matches and is
            // dropped, rather than overwriting `self.best` or firing
            // `onPartial` on behalf of a session that has already ended. It
            // guards the in-place renewal below as much as it guards a fresh
            // `start()`.
            guard let self, self.request === request else { return }
            if let result {
                self.best = result.bestTranscription.formattedString
                if !self.best.isEmpty { self.sessionHeardWords = true }
                self.onPartial?(self.best)
            }

            // The recogniser says it is finished with this session in two
            // ways, and both have to be heard. A final result is the one
            // everybody expects; an error is the other, and "no speech
            // detected" — the end of every answer nobody interrupts — arrives
            // that way, often with no result beside it at all.
            let ended = error != nil || (result?.isFinal ?? false)
            // Neither `append(_:)` nor a mismatched buffer format raises —
            // the recogniser just stays quiet and this is where that finally
            // surfaces, so it is worth writing down rather than discarding.
            // Except for the one case that is not a failure at all: see
            // `isRoutineWatchingSilence`.
            if let error, !self.isRoutineWatchingSilence(ended: ended) {
                Diagnostics.lastListenError = "\(error)"
            }
            guard ended else { return }
            if self.finish != nil {
                self.deliver()
                return
            }
            self.renewSessionIfWatching()
        }
    }

    /// The recogniser ended a watching session by itself and nobody is waiting
    /// on a transcript. There is nothing to hand back and nothing to close
    /// down: open another session and carry on listening.
    ///
    /// Without this the microphone stays open and lit, `isListening` stays
    /// true, and barge-in is silently dead for the rest of the answer —
    /// `beginWatching()` will not run again, because `state` never leaves
    /// `.speaking`.
    ///
    /// `best` is deliberately carried across, not cleared. A session's first
    /// partial assigns it whole (`best = formattedString`), so nothing stale
    /// can survive into words the user actually says, or reach the decider;
    /// and while it holds, it is the only copy of an interruption already
    /// under way. Clearing it can only throw those words away — the case
    /// being a session that ends between the trigger firing and the silence
    /// timeout, with the user's own sentence sitting in it.
    private func renewSessionIfWatching() {
        guard case .watching = mode, engine.isRunning,
              let recognizer, recognizer.isAvailable
        else { return }
        guard let started = sessionStartedAt,
              Date().timeIntervalSince(started) >= Self.minimumSessionBeforeRenewal
        else { return }
        do {
            try openSession(on: engine.inputNode, with: recognizer)
        } catch {
            Log.mic.error("""
                watching session would not reopen: \
                \(String(describing: error), privacy: .public)
                """)
            Diagnostics.lastListenError = "could not reopen the watching recogniser: \(error)"
        }
    }

    /// Whether an error is a watching session ending the way they normally
    /// end, rather than something having gone wrong.
    ///
    /// Precisely: Goo was listening only in case it was talked over, the
    /// session is over, nobody is waiting on a transcript, and it never heard
    /// a single word from first buffer to last. That is what "no speech
    /// detected" is, and it happens at the end of every answer the user sits
    /// quietly through — which is most of them.
    ///
    /// `lastListenError` is the one channel this project has for noticing a
    /// microphone that has genuinely stopped working, and a field that accuses
    /// it after every uninterrupted answer is worse than no field at all.
    /// Everything else is still written down: an error once words have been
    /// heard, an error that is not the end of the session, an error while
    /// somebody is waiting for a transcript, and every error at all in
    /// hold-to-talk.
    private func isRoutineWatchingSilence(ended: Bool) -> Bool {
        guard case .watching = mode else { return false }
        return ended && finish == nil && !sessionHeardWords
    }

    /// Ends capture and hands back the final transcript.
    ///
    /// The recogniser usually needs a moment after the audio stops to settle on
    /// its last words, so the best partial is used if it does not.
    func stop(completion: @escaping (String) -> Void) {
        guard engine.isRunning || task != nil else {
            completion("")
            return
        }
        finish = completion
        stopEngine()
        request?.endAudio()

        finishTimer?.invalidate()
        finishTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
            self?.deliver()
        }
    }

    func cancel() {
        finishTimer?.invalidate()
        finishTimer = nil
        finish = nil
        stopEngine()
        task?.cancel()
        task = nil
        request = nil
        best = ""
        sessionStartedAt = nil
        sessionHeardWords = false
        mode = .command
    }

    private func deliver() {
        guard let finish else { return }
        self.finish = nil
        finishTimer?.invalidate()
        finishTimer = nil
        let text = best.trimmingCharacters(in: .whitespacesAndNewlines)
        task?.cancel()
        task = nil
        request = nil
        DispatchQueue.main.async { finish(text) }
    }

    /// Stops the engine and puts it back in a state something else can start.
    ///
    /// `stop()` runs whether or not the engine is running, which the
    /// `isRunning` guard here used to prevent. An engine that threw out of
    /// `start()` is prepared and not running, so that guard skipped exactly
    /// the engine most in need of stopping, and it stayed wedged for the life
    /// of the process.
    ///
    /// `reset()` was here too for one build, and was a regression: the first
    /// start on a fresh engine worked and every later one came back with a
    /// running engine, the right one-channel format, and no audio at all —
    /// `kAFAssistantErrorDomain 1110`, no speech detected, on a microphone
    /// that was plainly open. Resetting a stopped engine tears down
    /// input-node state that starting it again does not rebuild.
    ///
    /// It was never what fixed the wedge anyway. `rebuildEngine(reason:)`
    /// replaces the engine outright, so resetting the one being thrown away
    /// bought nothing and cost every second turn.
    private func stopEngine() {
        if engine.isRunning {
            Log.mic.notice("""
                engine stopping buffers=\(self.buffersThisSession, privacy: .public) \
                heardWords=\(self.sessionHeardWords, privacy: .public)
                """)
        }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }

    /// Fires with how loudly the user is speaking, once for every buffer the
    /// microphone tap delivers, so the orb can answer their voice rather than
    /// a timer.
    ///
    /// No rate is claimed here, and the tap says none either. The engine is
    /// asked for 1024-frame buffers and is free to hand over whatever size it
    /// likes; the file used to assert two different rates for this one
    /// callback, "roughly ten times a second" and "roughly sixty times a
    /// second", and neither was measured. What matters is settled either way:
    /// the work per buffer is 0.018ms, measured, so the rate cannot make it
    /// expensive.
    var onLevel: ((Float) -> Void)?

    /// Smoothed, because raw loudness from a microphone is mostly noise: it
    /// swings the width of the scale between two consecutive buffers, and
    /// anything driven straight from it jitters rather than moves. Rising fast
    /// and falling slowly is how a level meter has always been built — the ear
    /// notices the start of a word, not the end of one.
    private var smoothedLevel: Float = 0

    private func report(level: Float) {
        let rising = level > smoothedLevel
        smoothedLevel += (level - smoothedLevel) * (rising ? 0.5 : 0.12)
        let value = smoothedLevel
        DispatchQueue.main.async { [weak self] in self?.onLevel?(value) }
    }

    /// Loudness of one buffer, as a fraction of the useful range.
    ///
    /// Root mean square in decibels, because loudness is logarithmic and a
    /// linear amplitude spends nine tenths of its range on sounds nobody can
    /// hear. Fifty decibels below full scale is a quiet room; ten below is
    /// somebody talking at a laptop.
    private static func loudness(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }

        var sum: Float = 0
        for index in 0..<count { sum += samples[index] * samples[index] }
        let rms = (sum / Float(count)).squareRoot()
        guard rms > 0 else { return 0 }

        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels + 50) / 40))
    }

}
