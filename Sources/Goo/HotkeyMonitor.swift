import AppKit
import GooCore

/// The modifier combination that starts a turn.
///
/// Shift is deliberately excluded from every choice: holding the chord plus
/// shift is what switches from talking to dictating, so shift has to stay free.
enum TalkChord: String, CaseIterable, Identifiable {
    case controlOption = "control+option"
    case controlCommand = "control+command"
    case optionCommand = "option+command"
    case controlOptionCommand = "control+option+command"

    var id: String { rawValue }

    var flags: NSEvent.ModifierFlags {
        switch self {
        case .controlOption: return [.control, .option]
        case .controlCommand: return [.control, .command]
        case .optionCommand: return [.option, .command]
        case .controlOptionCommand: return [.control, .option, .command]
        }
    }

    var symbols: String {
        var text = ""
        if flags.contains(.control) { text += "\u{2303}" }
        if flags.contains(.option) { text += "\u{2325}" }
        if flags.contains(.command) { text += "\u{2318}" }
        return text
    }

    var description: String { "Hold \(symbols) to talk · \(symbols)\u{21E7} to dictate" }

    static var current: TalkChord {
        TalkChord(rawValue: Settings.shared.talkChordRawValue) ?? .controlOption
    }
}

/// What the user is currently holding down.
enum HoldMode: Equatable {
    case talk
    case dictate
}

/// Watches the modifier keys globally so a hold anywhere on the system starts
/// and ends a turn.
///
/// Control+Option is push-to-talk; adding Shift dictates into the focused app
/// instead. Global modifier monitoring requires Accessibility trust, which
/// Goo needs anyway to read on-screen elements.
final class HotkeyMonitor {
    var onBegin: ((HoldMode) -> Void)?
    var onEnd: ((HoldMode) -> Void)?
    /// Escape, from anywhere, meaning "forget it".
    var onCancel: (() -> Void)?

    /// Control-option-command-P, for opening the panel without the pointer.
    var onTogglePanel: (() -> Void)?
    /// Control-option-command-O, for putting the orb away and back.
    var onToggleOrb: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var escapeMonitor: Any?
    private var localEscapeMonitor: Any?
    private var active: HoldMode?

    /// Ignores the flicker of pressing two modifiers a few milliseconds apart.
    private var pendingStart: DispatchWorkItem?
    private let settleDelay = 0.12

    /// Checks that the keys really are still down, while a hold is running.
    ///
    /// Everything here depends on being told when the modifiers go up, and that
    /// message can be missed — switching Spaces, another application taking an
    /// exclusive grab, the monitors being briefly suspended. When it is, Goo
    /// stays in the listening state with the microphone open, and nothing ends
    /// it: a hold cannot be started because one is already running, and cannot
    /// be finished because the release already happened.
    ///
    /// So the keyboard is asked directly rather than waited on. A second is
    /// quick enough that a lost release is not felt as a hang, and asking costs
    /// a flag read.
    private var holdWatchdog: Timer?
    private let watchdogInterval: TimeInterval = 1.0

    func start() {
        stop()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            self?.handle(event.modifierFlags)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
            self?.handle(event.modifierFlags)
            return event
        }
        // Escape means the same thing everywhere else on the Mac — put that
        // back, I have changed my mind — and there was no way to say it to Goo
        // at all. Releasing the chord sent whatever had been heard, and an
        // answer already coming back could only be talked over.
        //
        // Watched globally rather than only in Goo's own windows, because the
        // whole point is that the user is working in some other application
        // when they change their mind.
        escapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) {
            [weak self] event in
            if self?.isPanelShortcut(event) == true {
                self?.onTogglePanel?()
                return
            }
            if self?.isOrbShortcut(event) == true {
                self?.onToggleOrb?()
                return
            }
            guard event.keyCode == Self.escapeKey else { return }
            self?.onCancel?()
        }
        localEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) {
            [weak self] event in
            if self?.isPanelShortcut(event) == true {
                self?.onTogglePanel?()
                return nil
            }
            if self?.isOrbShortcut(event) == true {
                self?.onToggleOrb?()
                return nil
            }
            guard event.keyCode == Self.escapeKey else { return event }
            self?.onCancel?()
            return event
        }
    }

    /// Escape's virtual key code, and P for the panel.
    private static let escapeKey: UInt16 = 53
    private static let panelKey: UInt16 = 35
    /// O, for the orb, on the same chord as the panel and for the same reason.
    private static let orbKey: UInt16 = 31

    /// Control-option-command-P, chosen so it cannot start a turn on its way
    /// in. `mode(for:)` refuses any chord with something held beyond control
    /// and option, so command excludes it outright, and `settleDelay` covers
    /// the instant where only control and option are down.
    private static let panelChord: NSEvent.ModifierFlags = [.control, .option, .command]

    private func isPanelShortcut(_ event: NSEvent) -> Bool {
        guard event.keyCode == Self.panelKey else { return false }
        return event.modifierFlags.intersection(.deviceIndependentFlagsMask) == Self.panelChord
    }

    private func isOrbShortcut(_ event: NSEvent) -> Bool {
        guard event.keyCode == Self.orbKey else { return false }
        return event.modifierFlags.intersection(.deviceIndependentFlagsMask) == Self.panelChord
    }

    func stop() {
        [globalMonitor, localMonitor, escapeMonitor, localEscapeMonitor]
            .compactMap { $0 }.forEach(NSEvent.removeMonitor)
        globalMonitor = nil
        localMonitor = nil
        escapeMonitor = nil
        localEscapeMonitor = nil
        pendingStart?.cancel()
        pendingStart = nil
        stopWatchdog()
        active = nil
    }

    private func startWatchdog() {
        stopWatchdog()
        let timer = Timer(timeInterval: watchdogInterval, repeats: true) { [weak self] _ in
            guard let self, let active = self.active else { return }
            // Still physically held? Nothing to do.
            guard Self.mode(for: NSEvent.modifierFlags) != active else { return }
            self.active = nil
            self.stopWatchdog()
            self.onEnd?(active)
        }
        RunLoop.main.add(timer, forMode: .common)
        holdWatchdog = timer
    }

    private func stopWatchdog() {
        holdWatchdog?.invalidate()
        holdWatchdog = nil
    }

    private func handle(_ flags: NSEvent.ModifierFlags) {
        let mode = Self.mode(for: flags)

        if mode == active { return }

        if let active, mode != active {
            self.active = nil
            stopWatchdog()
            onEnd?(active)
        }

        pendingStart?.cancel()
        pendingStart = nil

        guard let mode else { return }

        // Wait out the gap between the two modifiers landing, so holding
        // control+option+shift never fires a talk turn on its way there.
        let work = DispatchWorkItem { [weak self] in
            guard let self, Self.mode(for: NSEvent.modifierFlags) == mode else { return }
            self.active = mode
            self.startWatchdog()
            self.onBegin?(mode)
        }
        pendingStart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay, execute: work)
    }

    static func mode(for flags: NSEvent.ModifierFlags) -> HoldMode? {
        let chord = TalkChord.current.flags
        let keys = flags.intersection(.deviceIndependentFlagsMask)
        guard keys.isSuperset(of: chord) else { return nil }
        // Anything held beyond the chord and shift belongs to another shortcut.
        let extra = keys.subtracting(chord).subtracting(.shift)
        guard extra.isEmpty else { return nil }
        return keys.contains(.shift) ? .dictate : .talk
    }
}
