import AppKit
import SwiftUI
import GooCore

/// Goo's settings, in one place, the way every Mac app keeps them.
///
/// There used to be two settings surfaces and they disagreed: the notch's
/// Settings tab had the model, effort and answer length, and the window's
/// Voice & Keys had the chord, the voice and the agent folder. Nobody could
/// guess which to open for what. Now there is one: a Settings section in the
/// Goo window's sidebar, one grouped form per pane, like System Settings.
enum SettingsPane: Int, CaseIterable {
    case general, voice, model, privacy, advanced

    var title: String {
        switch self {
        case .general: return "General"
        case .voice: return "Voice"
        case .model: return "Model"
        case .privacy: return "Privacy"
        case .advanced: return "Advanced"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .voice: return "waveform"
        case .model: return "sparkles"
        case .privacy: return "hand.raised"
        case .advanced: return "wrench.and.screwdriver"
        }
    }
}

/// One pane, filling the Goo window's detail column.
struct SettingsPaneView: View {
    let pane: SettingsPane
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            switch pane {
            case .general: GeneralPane(model: model)
            case .voice: VoicePane(model: model)
            case .model: ModelPane(model: model)
            case .privacy: PrivacyPane(model: model)
            case .advanced: AdvancedPane(model: model)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Form {
            Section {
                Picker("Hold to talk", selection: $model.talkChord) {
                    ForEach(TalkChord.allCases) { chord in
                        Text(chord.symbols).tag(chord)
                    }
                }
            } header: {
                Text("Talking")
            } footer: {
                Text(model.talkChord.description)
            }

            Section {
                Toggle("Show the pointer companion", isOn: $model.hudEnabled)
                if model.hudEnabled {
                    Picker("Show it", selection: $model.orbVisibility) {
                        ForEach(OrbVisibility.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                }
                Toggle("Move my pointer to what Goo points at", isOn: $model.moveCursor)
                Toggle("Let Goo click when I ask", isOn: $model.mayPress)
                Toggle("Do simple commands without asking Claude", isOn: $model.instantCommands)
            } header: {
                Text("Pointing")
            } footer: {
                Text("The companion never appears over full-screen video or slides unless "
                     + "you have just called Goo, and never over a private app. "
                     + "To put it away until you next call Goo, hold \u{2325} and click it, "
                     + "or press \u{2303}\u{2325}\u{2318}O. "
                     + "Goo glides the real cursor onto the target only if you turn that on, "
                     + "and lets go the instant you move the mouse. It presses a control "
                     + "only when you say \u{201C}click it\u{201D}. "
                     + "Simple commands \u{2014} \u{201C}scroll down\u{201D}, "
                     + "\u{201C}next tab\u{201D}, \u{201C}zoom in\u{201D}, "
                     + "\u{201C}open Safari\u{201D} \u{2014} are done at once, with no "
                     + "picture taken. Pressing keys you name, like "
                     + "\u{201C}press command T\u{201D}, also needs clicking turned on.")
            }

            if model.hudEnabled {
                Section {
                    ForEach(model.presentingApps, id: \.self) { id in
                        LabeledContent(PrivateAppName.of(id)) {
                            Button {
                                model.presentingApps.removeAll { $0 == id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Show the companion over this app again")
                            .accessibilityLabel("Stop hiding the companion over \(PrivateAppName.of(id))")
                        }
                    }
                    Button("Add App\u{2026}") {
                        if let id = PrivateAppName.pick(), !model.presentingApps.contains(id) {
                            model.presentingApps.append(id)
                        }
                    }
                } header: {
                    Text("Hide the companion over")
                } footer: {
                    Text("For slides, meetings and sharing your screen. While one of these "
                         + "is in front the companion stays away, and comes back when you call Goo.")
                }
            }

            Section {
                Toggle("Follow along on screen", isOn: $model.autoFollow)
                if model.autoFollow {
                    LabeledContent("Steps before it stops") {
                        HStack(spacing: 8) {
                            Slider(value: $model.followBudget, in: 5...120, step: 5)
                                .frame(width: 180)
                            Text("\(Int(model.followBudget))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("Walkthroughs")
            } footer: {
                Text("Goo says one step, waits for the screen to change, then says the next.")
            }


            Section {
                Toggle("Open Goo at login", isOn: $model.launchAtLogin)
                if let error = model.loginItemError {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Voice

private struct VoicePane: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Form {
            Section {
                Picker("Speak with", selection: $model.voiceEngine) {
                    ForEach(VoiceEngine.allCases) { engine in
                        Text(engine.title).tag(engine)
                    }
                }
                if model.voiceEngine == .neural && !model.neuralInstalled {
                    Label("Not installed yet. Install it from Setup, then reopen Settings.",
                          systemImage: "arrow.down.circle")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text(model.voiceEngine == .neural
                     ? "A local neural model that varies stress within a phrase. Runs "
                       + "offline; the first sentence takes about a second longer to start."
                     : "Apple\u{2019}s synthesizer. Instant, but every syllable carries the "
                       + "same weight.")
            }

            if model.voiceEngine == .neural && model.neuralInstalled {
                Section("Natural voice") {
                    Picker("Voice", selection: $model.neuralVoice) {
                        ForEach(model.neuralVoices, id: \.self) { voice in
                            Text(voice).tag(voice)
                        }
                    }
                    Button("Preview") { model.onPreviewNeuralVoice?(model.neuralVoice) }
                }
            }

            Section {
                Picker("Voice", selection: $model.voiceIdentifier) {
                    ForEach(model.availableVoices) { voice in
                        Text(voice.displayName).tag(voice.id)
                    }
                }
                Button("Preview") { model.onPreviewVoice?(model.voiceIdentifier) }
                Slider(value: $model.speakingRate, in: 0.35...0.7) {
                    Text("Speaking rate")
                } minimumValueLabel: {
                    Image(systemName: "tortoise")
                } maximumValueLabel: {
                    Image(systemName: "hare")
                }
                if !model.hasNaturalVoice {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Only compact voices are installed", systemImage: "waveform.slash")
                        Text(model.voiceDownloadHint)
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Open Spoken Content Settings…") {
                            model.onOpenPermission?("Spoken Content")
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("macOS voice")
            }

            Section {
                Toggle("Stop when I talk", isOn: $model.bargeInEnabled)
            } footer: {
                Text("The microphone stays open while Goo is speaking, so you can interrupt "
                     + "it. Recognition stays on this Mac.")
            }
        }
    }
}

// MARK: - Model

private struct ModelPane: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Form {
            Section {
                Picker("Answers from", selection: $model.provider) {
                    ForEach(Provider.allCases) { Text($0.title).tag($0) }
                }
                if model.provider == .openAICompatible {
                    TextField("Address", text: $model.providerEndpoint,
                              prompt: Text("localhost:11434"))
                        .onSubmit { model.onSessionSettingChanged?() }
                    TextField("Model name", text: $model.providerModel,
                              prompt: Text("llava"))
                        .onSubmit { model.onSessionSettingChanged?() }
                } else {
                    Picker("Assistant model", selection: $model.model) {
                        ForEach(model.catalog.options(including: model.model)) { entry in
                            ModelRow(model: entry).tag(entry.value)
                        }
                    }
                    if !model.assistantEffortLevels.isEmpty {
                        Picker("Effort", selection: Binding(
                            get: { model.assistantEffort },
                            set: { model.effort = $0 })
                        ) {
                            ForEach(model.assistantEffortLevels, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
            } footer: {
                Text(model.provider == .openAICompatible
                     ? "Press Return in a field to connect."
                     : "Runs on the Claude Code CLI and your Claude subscription. No API key.")
            }


            Section {
                Picker("Answer length", selection: $model.answerLength) {
                    ForEach(AnswerLength.allCases) { Text($0.title).tag($0) }
                }
                Picker("What Goo sees", selection: $model.screenshotScope) {
                    ForEach(ScreenshotScope.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Send a picture only when the screen changed",
                       isOn: $model.screenshotOnlyWhenChanged)
            } footer: {
                Text("Changing the model, effort or length restarts the conversation with Claude. "
                     + "When the screen looks just as it did in the last picture Claude was "
                     + "sent, Goo says so instead of sending it again.")
            }
        }
    }

    /// Plain about where the list came from, and honest when it did not.
    private var catalogFootnote: String {
        guard let fetched = model.catalog.fetchedAt else {
            return "Models from a built-in list. Claude Code has not been asked yet."
        }
        return "Models from Claude Code, \(fetched.formatted(date: .abbreviated, time: .shortened))."
    }
}

/// A model in a picker: its name, and what Claude Code says about it beneath.
private struct ModelRow: View {
    let model: CLIModel

    var body: some View {
        if model.description.isEmpty {
            Text(model.displayName)
        } else {
            VStack(alignment: .leading) {
                Text(model.displayName)
                Text(model.description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Privacy

private struct PrivacyPane: View {
    @ObservedObject var model: DashboardModel

    /// Counted when the pane appears, not in `body`: reading a directory on
    /// every redraw is a file system call behind an animation.
    @State private var kept: (pictures: Int, bytes: Int)?
    @State private var confirmingDelete = false

    var body: some View {
        Form {
            Section {
                ForEach(model.permissions, id: \.name) { permission in
                    LabeledContent {
                        if permission.granted {
                            Text("Allowed").foregroundStyle(.secondary)
                        } else {
                            Button("Open System Settings…") {
                                model.onOpenPermission?(permission.name)
                            }
                        }
                    } label: {
                        Label {
                            Text(permission.name)
                        } icon: {
                            Image(systemName: permission.granted
                                ? "checkmark.circle.fill" : "exclamationmark.circle")
                                .foregroundStyle(permission.granted
                                    ? Color.accentColor : Color.secondary)
                        }
                    }
                }
            } header: {
                Text("Permissions")
            } footer: {
                Text("Speech is recognised on this Mac. Nothing is recorded unless you are "
                     + "holding the talk keys.")
            }

            Section {
                if let kept {
                    Text(Retention.line(
                        pictures: kept.pictures, bytes: kept.bytes,
                        path: Thumbnails.directory.path))
                        .textSelection(.enabled)
                } else {
                    Text("Counting\u{2026}").foregroundStyle(.secondary)
                }
                HStack {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Thumbnails.directory])
                    }
                    // Asked for by the owner on 2026-09-26, reversing the
                    // earlier "tell me, don't ask me". Confirmed first: it
                    // cannot be undone.
                    Button("Delete History…", role: .destructive) { confirmingDelete = true }
                }
                .confirmationDialog(
                    "Delete Goo's history?", isPresented: $confirmingDelete
                ) {
                    Button("Delete", role: .destructive) {
                        model.onDeleteHistory?()
                        kept = Thumbnails.kept()
                    }
                } message: {
                    Text("Every conversation and every kept picture of your screen "
                         + "are deleted from this Mac. This cannot be undone.")
                }
            } header: {
                Text("What is kept")
            } footer: {
                Text(Retention.policy(keepingNewest: Thumbnails.keepNewest))
            }

            Section {
                ForEach(model.privateApps, id: \.self) { id in
                    LabeledContent(PrivateAppName.of(id)) {
                        Button {
                            model.privateApps.removeAll { $0 == id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Stop hiding this app")
                        .accessibilityLabel("Stop hiding \(PrivateAppName.of(id))")
                    }
                }
                Button("Add App…") {
                    if let id = PrivateAppName.pick(), !model.privateApps.contains(id) {
                        model.privateApps.append(id)
                    }
                }
            } header: {
                Text("Private apps")
            } footer: {
                Text("Windows of these apps are cut out of every picture Goo takes, "
                    + "and when one is in front Goo does not read its controls or title.")
            }
        }
        .task { kept = Thumbnails.kept() }
    }
}

// MARK: - Advanced

/// What used to be the dashboard's Health section. Useful when something is
/// wrong, which is not what the main window is for.
private struct AdvancedPane: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Form {
            Section("Claude session") {
                LabeledContent("State", value: model.stateText)
                LabeledContent("Process") {
                    Text(model.sessionRunning ? "Running" : "Idle, starts on demand")
                }
                if let id = model.sessionID {
                    LabeledContent("Session ID") {
                        Text(id).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                LabeledContent("Median first token") {
                    Text(model.medianFirstToken.map { String(format: "%.2fs", $0) } ?? "\u{2014}")
                        .monospacedDigit()
                }
                LabeledContent("Turns in this conversation") {
                    Text("\(model.conversationTurns)").monospacedDigit()
                }
                Button("Restart Session") { model.onRestartSession?() }
            }

            Section {
                LabeledContent("Controls in view") {
                    Text(model.controlsOffered == 0
                         ? "None \u{2014} Goo cannot point here"
                         : "\(model.controlsOffered) \u{00B7} \(model.menusOffered) menus")
                        .monospacedDigit()
                }
            } header: {
                Text("Last screen")
            } footer: {
                Text("If Goo will not point at anything, this is usually why: the window "
                     + "exposes nothing it can read.")
            }
        }
    }
}

/// A private app's name as the user knows it, and a way to add one.
enum PrivateAppName {
    /// The installed app's display name, then the name Goo ships for a
    /// default, then the bare identifier — an app not installed here is still
    /// on the list, and still hidden if it ever is.
    static func of(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
        }
        return (PrivateApps.defaults + PresentingApps.defaults)
            .first { $0.bundleID == bundleID }?.name ?? bundleID
    }

    /// Asks for an application and returns its bundle identifier.
    static func pick() -> String? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.prompt = "Hide This App"
        panel.message = "Choose an app whose windows Goo should never see."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
}
