import AppKit
import GooCore

/// Two small drops of goo that ride beside the pointer: Goo's mark.
///
/// Deliberately wordless. An earlier version carried a caption panel, which
/// meant a box of text permanently parked next to whatever the user was trying
/// to read. State is carried by what the drops do — see `OrbForm` — so it
/// answers "is it listening?" at a glance and then gets out of the way. The
/// words live in the dashboard, and in the voice.
///
/// It used to be a glowing ring with four ribbons of light sweeping round it:
/// the neon orb every assistant has, and at eight points across, mostly
/// shimmer. It is now the app's icon come to life — two drops of goo, the
/// small one waiting beside the big one and leaving to point — so the mark
/// people see in the Dock is the thing they see all day beside the pointer.
/// It sat on a frosted lens for a while; the drops now carry their own
/// halo and shadow instead, as the pointer does.
final class CursorHUD {
    typealias Mode = OrbState

    private var window: NSWindow?
    private var view: OrbView?
    private var clock: FrameClock?

    /// Bumped by everything that puts the orb on screen, as
    /// `MarkOverlay.generation` is for marks: a `hide()` whose
    /// 0.18s fade is still running when the orb is shown again must not let its
    /// completion order out the window the new call just drew.
    ///
    /// This was the one copy of the mechanism that never got one, and it is the
    /// copy where the damage is permanent rather than momentary. The stale
    /// completion hides the window, but `show(_:)` has already started the
    /// clock, so every later `show(_:)` takes the "already running" path and
    /// never calls `orderFrontRegardless` again — the assistant's orb is gone
    /// for the rest of the session, from a 180ms race nobody can reproduce on
    /// purpose.
    private var generation = 0

    /// Where the small drop is holding while it points, in Cocoa coordinates.
    /// The big drop stays by the pointer; only the small one goes.
    private var pinned: NSPoint?
    /// The small drop is on its way home to the big one.
    private var returning = false
    private var unpinWork: DispatchWorkItem?

    /// The small drop, while it is away: its own small window, flown on its
    /// own pair of springs. Called the dot for short.
    private var dotWindow: NSWindow?
    private var dotView: PointerDotView?
    private var dx = SpringValue(0, spring: .flight)
    private var dy = SpringValue(0, spring: .flight)

    /// What the orb is doing apart from pointing, so it can go back to it
    /// when the dot comes home.
    private var restingMode: Mode = .listening

    /// What is in front, for `OrbPresence` to weigh. Nil for the harnesses,
    /// which want the orb wherever they put it; the app sets it, and from then
    /// on `show(_:)` says what Goo is doing and this decides whether that is
    /// drawn.
    var frontmost: FrontmostWatcher? {
        didSet {
            frontmost?.onChange = { [weak self] in self?.updatePresence() }
            // The setting is read on every update, so a change in the
            // dashboard needs something to prompt one.
            if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in self?.updatePresence() }
        }
    }
    private var defaultsObserver: NSObjectProtocol?
    /// Between a `show(_:)` and the `hide()` that ends it. The orb may be out
    /// of sight in that time, but it is not gone: a presence update may bring
    /// it back, and nothing else may.
    private var wanted = false
    /// Whether Goo was called at the last update, so the moment it stops being
    /// can start the linger.
    private var wasCalled = false
    private var lingerUntil: TimeInterval?
    private var lingerWork: DispatchWorkItem?
    /// Re-reads what is in front while the orb is, or could be, on screen.
    private var presenceTimer: Timer?

    /// The user put the orb away — ⌥-click, ⌃⌥⌘O or the menu — and it stays
    /// away until they next call Goo. See `OrbPresence`.
    private(set) var hiddenByUser = false
    /// Told when `hiddenByUser` changes, so the menus can say Hide or Show.
    var onHiddenChange: ((Bool) -> Void)?

    /// ⌥ is held on its own: the orb holds still and takes a click, so the
    /// pointer can reach it at all — it trails the pointer at a fixed offset
    /// and would otherwise move away from anything reaching for it.
    private var holding = false
    private var flagsMonitors: [Any] = []

    deinit {
        flagsMonitors.forEach(NSEvent.removeMonitor)
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        presenceTimer?.invalidate()
        lingerWork?.cancel()
    }

    /// Where the window is, on two springs. Kept here rather than read back
    /// from the window, so the physics is in points and seconds and not in
    /// whatever the last `setFrameOrigin` rounded to.
    private var x = SpringValue(0, spring: .trail)
    private var y = SpringValue(0, spring: .trail)

    /// Where the pointer was last seen, and when it last moved: a resting orb
    /// steps back while the pointer is still.
    private var lastMouse = NSPoint(x: -1, y: -1)
    private var mouseMovedAt = ProcessInfo.processInfo.systemUptime

    /// How loud Goo's own voice is, 0 to 1. Read every frame while speaking,
    /// so the buds are Goo talking rather than the room being quiet.
    var speechLevel: (() -> Float)?

    /// Where the big drop sits from the pointer: this much clear of the
    /// arrow, plus its own radius. Measured to the drop's centre rather than
    /// to the window's corner, so a bigger orb — whose window has to hold the
    /// orbit and the landing ripple — does not trail further away.
    private static let clearance = NSPoint(x: 26, y: -28)
    private var offset: NSPoint {
        NSPoint(x: Self.clearance.x + geometry.bigRadius,
                y: Self.clearance.y - geometry.bigRadius)
    }

    /// Every length this orb is drawn from. Per instance, because the agent
    /// orbs are smaller than the assistant's and a static made them all one
    /// size.
    let geometry: OrbGeometry
    private var size: NSSize {
        NSSize(width: geometry.windowSize.width, height: geometry.windowSize.height)
    }

    init(geometry: OrbGeometry = OrbGeometry(scale: Settings.shared.orbScale)) {
        self.geometry = geometry
    }

    /// Roughly how long the dot's spring takes to cover a screen. The landing
    /// ripple waits this long so it fires where the dot ends up.
    private static let flightSeconds: TimeInterval = OrbSpring.flight.response

    /// How loudly the user is speaking, 0 to 1. The big drop swells with it.
    ///
    /// Ignored while Goo is the one speaking: the microphone stays open for
    /// barge-in, and the buds belong to Goo's voice, not to the room. A
    /// reset to zero always gets through.
    func setLevel(_ level: Float) {
        guard level == 0 || restingMode != .speaking || speechLevel == nil else { return }
        view?.setLevel(level)
    }

    /// Puts the orb away until Goo is next called, or brings it back.
    func setHiddenByUser(_ hidden: Bool) {
        guard hidden != hiddenByUser else { return }
        hiddenByUser = hidden
        Log.ui.notice("orb hidden by user=\(hidden, privacy: .public)")
        onHiddenChange?(hidden)
        updatePresence()
    }

    func show(_ mode: Mode) {
        generation += 1
        _ = ensureWindow()
        wanted = true
        restingMode = mode
        // A new call — every one starts by listening — is what ends "hidden
        // until I call Goo". Not any called state: hidden mid-answer, the orb
        // stays for that answer (`OrbPresence` shows a called orb regardless)
        // and is gone after it, rather than the click doing nothing.
        if mode == .listening, hiddenByUser {
            hiddenByUser = false
            onHiddenChange?(false)
        }

        // A new question while the dot is still out on a target: the user
        // has moved on, so it comes home. Listening is the one state that
        // must never be hidden behind another.
        if mode == .listening, pinned != nil { recallDot() }
        if !dotIsAway || mode == .listening { view?.apply(mode: mode) }
        clock?.rate = Self.rate(for: mode, flying: dotIsAway)

        updatePresence()
    }

    /// Brings the orb up or takes it away, according to `OrbPresence`.
    ///
    /// Called when what Goo is doing changes, when the frontmost app or space
    /// does (`FrontmostWatcher`), when the setting does, when a linger ends,
    /// and every half second while the orb is or could be shown — since a
    /// borderless full-screen window announces itself to nobody.
    private func updatePresence() {
        guard wanted else { return }
        let state: OrbState = dotIsAway ? .pointing : restingMode
        let now = ProcessInfo.processInfo.systemUptime
        // A walkthrough is being called too, for as long as it runs.
        let called = OrbPresence.isCalled(state) || restingMode == .following
        if called {
            lingerUntil = nil
            lingerWork?.cancel()
        } else if wasCalled {
            // Back to resting: stay a moment rather than blink out on the
            // last word.
            lingerUntil = now + OrbPresence.lingerSeconds
            lingerWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.updatePresence() }
            lingerWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + OrbPresence.lingerSeconds + 0.05,
                                          execute: work)
        }
        wasCalled = called

        let setting = Settings.shared.orbVisibility
        let shouldShow = frontmost.map { front in
            front.refreshIfStale()
            return OrbPresence.visible(
                setting: setting, state: state,
                privateFrontmost: front.privateFrontmost,
                fullScreenFrontmost: front.fullScreenFrontmost,
                walkthroughActive: restingMode == .following,
                lingering: lingerUntil.map { now < $0 } ?? false,
                presentingFrontmost: front.presentingFrontmost,
                hiddenByUser: hiddenByUser)
        } ?? true

        if shouldShow {
            if clock?.isRunning != true { present() }
        } else if clock?.isRunning == true {
            fadeOut()
        }

        // Watching only pays while there is an answer that could change what
        // is drawn: an orb on screen, or one that is always meant to be.
        let polling = frontmost != nil && (clock?.isRunning == true || setting == .always)
        if polling, presenceTimer == nil {
            presenceTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.frontmost?.refresh()
                self?.updatePresence()
            }
        } else if !polling {
            presenceTimer?.invalidate()
            presenceTimer = nil
        }
    }

    /// Puts the window on screen at the pointer and fades it in. A plain fade
    /// whatever the motion setting: the orb is not flown in from anywhere, so
    /// Reduce Motion has nothing to take away from it.
    private func present() {
        guard let window else { return }
        // A fade still finishing must not take this window back off screen:
        // present is reached from the timer and the app-switch notification
        // as well as from `show(_:)`, and only `generation` tells the fade's
        // completion that it has been overtaken.
        generation += 1
        let origin = desiredOrigin()
        place(at: origin, snap: true)
        window.setFrameOrigin(origin)
        window.alphaValue = 0
        window.orderFrontRegardless()
        Log.ui.notice("orb shown frame=\(Log.frame(window.frame), privacy: .public)")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            window.animator().alphaValue = 1
        }
        if let view { clock?.start(on: view) }
    }

    private static func rate(for mode: Mode, flying: Bool) -> FrameClock.Rate {
        if flying { return .lively }
        switch mode {
        case .resting, .following: return .calm
        default: return .lively
        }
    }

    /// Whether the dot is away from the big drop — on its way to a target,
    /// holding on one, or on its way back.
    private var dotIsAway: Bool { pinned != nil || returning }

    /// Sends the small drop off to a target, in accessibility coordinates, and
    /// holds it there.
    ///
    /// The logo is a big drop with a small one up and to the right; following
    /// draws exactly that, and pointing is the small one leaving. The big drop
    /// stays by the pointer with a stub where it went, so the gesture reads as
    /// "it pointed from here", and when the hold ends the small drop flies
    /// home.
    func point(at target: CGPoint, hold: TimeInterval = 4.0) {
        // Counted too: this is the other way the orb gets on screen, and a
        // flight launched during a fade is exactly as easy to order out.
        generation += 1
        // Nothing of Goo's goes over a private app, the dot included.
        if frontmost?.privateFrontmost == true { return }
        let cocoa = OverlayController.cocoaPoint(fromAccessibility: target)
        let dotWindow = ensureDotWindow()
        let wasAway = dotIsAway && dotWindow.isVisible

        // Pinned before the orb is shown: pointing is being called, so it
        // brings a hidden orb up.
        pinned = cocoa
        returning = false
        if clock?.isRunning != true || window?.isVisible != true { show(restingMode) }
        guard let view else { return }
        view.apply(mode: .pointing)
        dotWindow.orderFrontRegardless()

        if !wasAway {
            // Leaves from where the small drop is now.
            let start = homeDotOrigin()
            dx.target = Double(start.x)
            dy.target = Double(start.y)
            dx.snap()
            dy.snap()
            dotWindow.setFrameOrigin(start)
        }
        if view.access.flight == .fade {
            // Under Reduce Motion it is simply there: gone from the ring,
            // faded in on the target.
            let origin = dotOrigin(on: cocoa)
            dx.target = Double(origin.x)
            dy.target = Double(origin.y)
            dx.snap()
            dy.snap()
            dotWindow.setFrameOrigin(origin)
            dotWindow.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                dotWindow.animator().alphaValue = 1
            }
            dotView?.arrive(after: 0.05)
        } else {
            dotWindow.alphaValue = 1
            dotView?.arrive(after: Self.flightSeconds)
        }
        Log.ui.notice("orb dot flying frame=\(Log.frame(dotWindow.frame), privacy: .public)")
        clock?.rate = .lively
        clock?.start(on: view)

        unpinWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.unpinWork = nil
            self?.recallDot()
        }
        unpinWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hold, execute: work)
    }

    /// Starts the dot home, to the big drop.
    private func recallDot() {
        unpinWork?.cancel()
        unpinWork = nil
        guard pinned != nil else { return }
        pinned = nil
        returning = true
    }

    /// The dot is home: the orb takes it back, and goes back to what it was
    /// doing before it pointed.
    private func dotLanded() {
        returning = false
        dotView?.settleRound()
        dotWindow?.orderOut(nil)
        view?.apply(mode: restingMode)
        view?.receiveDrop()
        clock?.rate = Self.rate(for: restingMode, flying: false)
        updatePresence()
    }

    /// Takes the orb away until the next `show(_:)`.
    func hide() {
        wanted = false
        wasCalled = false
        lingerUntil = nil
        lingerWork?.cancel()
        presenceTimer?.invalidate()
        presenceTimer = nil
        fadeOut()
    }

    private func fadeOut() {
        unpinWork?.cancel()
        unpinWork = nil
        pinned = nil
        returning = false
        dotView?.settleRound()
        dotWindow?.orderOut(nil)
        clock?.stop()
        guard let window, window.isVisible else { return }
        let fadeGeneration = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = 0
        } completionHandler: { [weak self, weak window] in
            // See `generation`: a `show(_:)` or a `point(at:)` that ran after
            // this fade started owns the window now, and this stale completion
            // must not take away what it drew.
            guard let self, self.generation == fadeGeneration else {
                Log.ui.notice("orb fade abandoned gen=\(fadeGeneration, privacy: .public)")
                return
            }
            window?.orderOut(nil)
            Log.ui.notice("orb hidden")
        }
    }

    var isVisible: Bool { window?.isVisible ?? false }

    /// One display frame.
    private func step(_ dt: TimeInterval) {
        guard let window, let view else { return }

        let mouse = NSEvent.mouseLocation
        let now = ProcessInfo.processInfo.systemUptime
        if mouse != lastMouse {
            lastMouse = mouse
            mouseMovedAt = now
        }
        if restingMode == .resting, !dotIsAway {
            view.setStrength(view.access.restingStrength(pointerStillFor: now - mouseMovedAt))
        }
        if restingMode == .speaking, !dotIsAway, let speechLevel {
            view.setLevel(speechLevel())
        }
        view.tick(delta: dt)

        // The flags monitor can miss the release: while another app has secure
        // input — a password field — global monitors are told nothing, and a
        // stuck hold is a frozen orb whose window swallows clicks. The
        // keyboard's own state, read every frame, needs no permission and
        // cannot miss it; it also catches ⌥ already down when the orb appears.
        setHolding(Self.optionAlone(NSEvent.modifierFlags))

        // Held still while ⌥ is down on its own, so it can be clicked.
        if holding {
            stepDot(dt, access: view.access)
            return
        }

        // Beside the pointer, a critically damped trail: attached, but loose
        // enough to read as a companion rather than a cursor artefact. In
        // seconds, so the feel is the same at 30, 60 or 120 frames a second.
        let target = desiredOrigin()
        x.target = Double(target.x)
        y.target = Double(target.y)
        if view.access.trails {
            x.advance(by: dt)
            y.advance(by: dt)
        } else {
            x.snap()
            y.snap()
        }
        move(window, to: NSPoint(x: x.value, y: y.value))

        stepDot(dt, access: view.access)
    }

    /// The dot's flight: out on a spring with a little overshoot, which is
    /// what makes the eye follow it and says "here" on arrival; home without
    /// one, because overshooting the big drop would read as a bug.
    private func stepDot(_ dt: TimeInterval, access: OrbAccessibility) {
        guard dotIsAway, let dotWindow else { return }
        let target = pinned.map(dotOrigin(on:)) ?? homeDotOrigin()
        let spring: OrbSpring = pinned != nil ? .flight : .trail
        dx.spring = spring
        dy.spring = spring
        dx.target = Double(target.x)
        dy.target = Double(target.y)
        if access.trails {
            dx.advance(by: dt)
            dy.advance(by: dt)
        } else {
            dx.snap()
            dy.snap()
        }
        move(dotWindow, to: NSPoint(x: dx.value, y: dy.value))
        dotView?.fly(velocity: CGVector(dx: dx.velocity, dy: dy.velocity), dt: dt)

        if returning, abs(dx.value - dx.target) < 0.75, abs(dy.value - dy.target) < 0.75 {
            dotLanded()
        }
    }

    /// Only when it has actually moved: a window move is a round trip to the
    /// window server, and at rest with a still pointer there is none to make.
    private func move(_ window: NSWindow, to origin: NSPoint) {
        let current = window.frame.origin
        if abs(origin.x - current.x) > 0.05 || abs(origin.y - current.y) > 0.05 {
            window.setFrameOrigin(origin)
        }
    }

    private func place(at origin: NSPoint, snap: Bool) {
        x.target = Double(origin.x)
        y.target = Double(origin.y)
        if snap {
            x.snap()
            y.snap()
        }
    }

    /// The dot window's origin with the dot centred on `point`.
    private func dotOrigin(on point: NSPoint) -> NSPoint {
        NSPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
    }

    /// The dot window's origin with the dot where the small drop is: the
    /// icon's place beside the big one, or wherever it has got to in an orbit
    /// or a bud.
    private func homeDotOrigin() -> NSPoint {
        let windowCentre = CGPoint(x: x.value + Double(size.width / 2),
                                   y: y.value + Double(size.height / 2))
        let inView = view?.smallDropCentre ?? geometry.homeSmallCentre(
            centre: CGPoint(x: size.width / 2, y: size.height / 2))
        return dotOrigin(on: CGPoint(x: windowCentre.x + inView.x - size.width / 2,
                                     y: windowCentre.y + inView.y - size.height / 2))
    }

    private func desiredOrigin() -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? .zero

        var origin = NSPoint(
            x: mouse.x + offset.x - size.width / 2,
            y: mouse.y + offset.y - size.height / 2)

        if origin.x + size.width > bounds.maxX {
            origin.x = mouse.x - offset.x - size.width / 2
        }
        origin.y = min(max(bounds.minY, origin.y), bounds.maxY - size.height)
        return origin
    }

    /// A non-activating panel rather than a window, for the one moment it takes
    /// a click (⌥ held): an ordinary window of an accessory app activates Goo
    /// on a click and takes the user out of their slides. `.nonactivatingPanel`,
    /// `hidesOnDeactivate = false` and `becomesKeyOnlyIfNeeded` are each needed
    /// for that.
    private static func overlayWindow(size: NSSize) -> NSWindow {
        let window = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return window
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let window = Self.overlayWindow(size: size)
        let view = OrbView(frame: NSRect(origin: .zero, size: size), geometry: geometry)
        view.onClick = { [weak self] in self?.setHiddenByUser(true) }
        window.contentView = view
        watchOption()

        self.window = window
        self.view = view
        clock = FrameClock { [weak self] dt in
            guard let self else { return false }
            self.step(dt)
            return true
        }
        return window
    }

    /// Holds the orb still and lets it take a click while ⌥ is down on its
    /// own. Any other modifier with it — ⌃⌥ is the talk chord — and it is not
    /// this.
    private func watchOption() {
        guard flagsMonitors.isEmpty else { return }
        let handle: (NSEvent) -> Void = { [weak self] event in
            self?.setHolding(Self.optionAlone(event.modifierFlags))
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handle) {
            flagsMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: {
            handle($0)
            return $0
        }) {
            flagsMonitors.append(local)
        }
    }

    private static func optionAlone(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.control, .option, .command, .shift]) == .option
    }

    private func setHolding(_ held: Bool) {
        guard held != holding else { return }
        holding = held
        // Only the orb's own small window takes the click, and only now: the
        // rest of the time it must be as if it were not there.
        window?.ignoresMouseEvents = !held
    }

    private func ensureDotWindow() -> NSWindow {
        if let dotWindow { return dotWindow }
        let window = Self.overlayWindow(size: size)
        let view = PointerDotView(frame: NSRect(origin: .zero, size: size), geometry: geometry)
        window.contentView = view
        dotWindow = window
        dotView = view
        return window
    }
}

extension OrbAccessibility {
    /// The settings as the system has them now.
    static var current: OrbAccessibility {
        let workspace = NSWorkspace.shared
        return OrbAccessibility(
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion,
            increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency)
    }
}


/// The orb: Goo's mark — two drops of goo, the big one and the small one beside
/// it, doing what `OrbForm` says: waiting, taking in droplets, going round,
/// budding off, or standing alone while the small one points.
///
/// Drawn back to front:
///
/// - the seat, on the drops' own outline: a halo in the window background
///   colour — light in Light Mode, dark in Dark Mode — the way the pointer is
///   black edged in white, so the drops stand off white pages, black video and
///   busy colour alike. A resting orb gets a heavier one, being the quiet grey
///   drop. It carries the one soft shadow, under the goo. Solid, and with no
///   shadow, under Reduce Transparency;
/// - the drops, one outline (`GooShape`) — label colour when unlit (secondary
///   at rest), the orb's colour when live — shaded as liquid: a gel gradient
///   from light at the upper left to deep at the lower right, a glint, a rim
///   of light and a faint caustic (`GooSurface`), the same treatment in greys
///   when unlit, so an idle orb is mercury rather than a flat disc. The
///   surfaces ripple a little while it is doing something.
///
/// One shadow, and it has a `shadowPath`: the first orb had five with none,
/// and every path replaced every frame — an offscreen render pass per layer
/// per frame for an element on screen all day.
final class OrbView: NSView {
    private let drawing = NSView()
    private let seat = CAShapeLayer()
    private let surface: GooSurface
    private var centre = CGPoint.zero

    private let geometry: OrbGeometry
    private(set) var access = OrbAccessibility.current

    /// The form as asked for, before the accessibility settings adjust it.
    private var asked = OrbForm.of(.resting)
    private var form = OrbForm.of(.resting)
    /// The system accent colour for the assistant's orb; an agent's own.
    private var tint: NSColor = .controlAccentColor

    // Everything that moves, each on its own spring, stepped by elapsed time.
    private var strength = SpringValue(OrbForm.of(.resting).strength, spring: .shape)
    private var level = SpringValue(0, spring: .level)
    /// From the last state's drops to this one's: 0 is where they were when
    /// the state changed, 1 is the new state's own.
    private var blend = SpringValue(1, spring: .shape)
    /// Where the drops were when the state last changed, and where they are.
    private var before = OrbChoreography.rig(.tucked, moves: false, elapsed: 0)
    private var rig = OrbChoreography.rig(.tucked, moves: false, elapsed: 0)
    /// Seconds the current state has been moving, so its motion starts from
    /// its first frame.
    private var moving: Double = 0
    /// The speaking buds, one on each rise of the voice.
    private var buds = SpeechBuds()

    /// The ripple's clock, in seconds: the surface's phases drift on it.
    private var clock: Double = 0

    /// What was last drawn, so a frame that would draw the same picture —
    /// most of them, at rest — draws nothing.
    private var drawn: [Double] = []

    /// ⌥-click: the only click the orb ever takes. Its window ignores the
    /// mouse except while ⌥ is held on its own (`CursorHUD.watchOption`).
    var onClick: (() -> Void)?

    /// Delivered although Goo is not the active app; with the non-activating
    /// panel, this is what makes one click enough.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard event.modifierFlags.contains(.option) else { return }
        onClick?()
    }

    init(frame frameRect: NSRect, geometry: OrbGeometry) {
        self.geometry = geometry
        surface = GooSurface(size: frameRect.size, slots: GooRig.slots + 1)
        super.init(frame: frameRect)
        wantsLayer = true

        let centre = CGPoint(x: frameRect.width / 2, y: frameRect.height / 2)
        self.centre = centre

        drawing.frame = NSRect(origin: .zero, size: frameRect.size)
        drawing.wantsLayer = true
        addSubview(drawing)

        seat.fillColor = NSColor.clear.cgColor
        seat.lineJoin = .round
        seat.shadowRadius = geometry.shadowBlur
        // Up is positive in this layer, so the shadow falls below the goo.
        seat.shadowOffset = CGSize(width: 0, height: -geometry.shadowDrop)
        seat.shadowColor = NSColor.black.cgColor

        for layer in [seat, surface.container] {
            layer.bounds = CGRect(origin: .zero, size: frameRect.size)
            layer.position = centre
            drawing.layer?.addSublayer(layer)
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        // A new accent colour in System Settings recolours the orb at once.
        NotificationCenter.default.addObserver(
            self, selector: #selector(systemColoursChanged),
            name: NSColor.systemColorsDidChangeNotification, object: nil)
        applyAccessibility()
        apply(form: asked, tint: tint)
        snap()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        // One per agent run as well as the cursor's: none should outlive it.
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func systemColoursChanged() {
        apply(form: asked, tint: tint)
    }

    /// Layers take a `CGColor`, which is fixed, so the dynamic colours are
    /// resolved here and again whenever the appearance changes.
    /// A system colour as this view's appearance draws it, with `alpha` in
    /// place of its own. The alpha goes on after resolving: a dynamic colour
    /// given `withAlphaComponent` first is pinned to whichever appearance was
    /// current then, so a Light Mode halo was drawn in Dark
    /// Mode's window colour.
    private func resolved(_ colour: NSColor, alpha: CGFloat? = nil) -> CGColor {
        var out = colour.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { out = colour.cgColor }
        guard let alpha else { return out }
        return out.copy(alpha: alpha) ?? out
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAccessibility()
        apply(form: asked, tint: tint)
    }

    /// Reduce Motion, Increase Contrast and Reduce Transparency, applied the
    /// moment they change rather than at the next launch.
    @objc private func accessibilityChanged() {
        access = .current
        applyAccessibility()
        apply(form: asked, tint: tint)
    }

    private func applyAccessibility() {
        seat.strokeColor = resolved(
            NSColor.windowBackgroundColor, alpha: access.haloOpacity)
        seat.shadowOpacity = Float(access.shadowOpacity)
        seat.lineWidth = geometry.haloWidth * CGFloat(access.haloScale(for: form))
        drawn = []
    }

    /// The drops' colour for a form: the orb's colour when live; otherwise
    /// the same colour washed toward the window background — further for a
    /// quiet orb — so an idle Goo is still Goo's colour, only softer, and a
    /// called one stands out by strength rather than by turning from grey.
    ///
    /// Resolve inside the view's appearance: the blend is fixed at the moment
    /// it is made, so made outside it would pin the wrong mode's background.
    /// Shared with `sketchOrb`, so the harness draws the colour the app does.
    static func dropColour(_ form: OrbForm, tint: NSColor) -> NSColor {
        if form.lit { return tint }
        let wash: CGFloat = form.quiet ? 0.5 : 0.3
        return tint.blended(withFraction: wash, of: .windowBackgroundColor) ?? tint
    }

    /// What the drops do and what colour they are. The assistant's modes map
    /// onto this; an agent orb supplies its own form and its own colour — the
    /// colour naming the agent, never how it is going.
    func apply(form asked: OrbForm, tint: NSColor) {
        let previous = form
        self.asked = asked
        self.tint = tint
        form = access.adjusted(asked)

        strength.target = form.strength
        seat.lineWidth = geometry.haloWidth * CGFloat(access.haloScale(for: form))
        if form.companion != previous.companion || form.moves != previous.moves {
            // The drops go from where they are to the new state's, and its
            // motion begins from its first frame.
            before = rig
            blend.value = 0
            blend.velocity = 0
            moving = 0
            buds.reset()
        }
        if access.reduceMotion {
            // Under Reduce Motion a state change is a cross-fade — the colour
            // below does that on its own — not drops in motion.
            blend.snap()
        }

        // Implicit actions left on: the drops' colour cross-fades between
        // states rather than cutting. The shades are all derived from the flat
        // colour, opaque as before (see `CGColor.flattened(over:)`).
        var body = Self.dropColour(form, tint: tint).cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            body = Self.dropColour(form, tint: tint).cgColor
        }
        let flat = body.flattened(over: resolved(NSColor.windowBackgroundColor))
        if let shades = GooShades(body: flat) { surface.setShades(shades) }
        drawn = []
    }

    func apply(mode: CursorHUD.Mode) {
        apply(form: .of(mode), tint: .controlAccentColor)
    }

    /// How much of itself the orb shows, overriding the form's — for the
    /// resting orb stepping back while the pointer is still.
    func setStrength(_ value: Double) {
        strength.target = value
    }

    /// How loud the voice driving the orb is, 0 to 1. A rise in it begins a
    /// bud while speaking.
    func setLevel(_ value: Float) {
        let now = Double(min(1, max(0, value)))
        level.target = now
        if form.companion == .budding, form.moves { buds.observe(level: now) }
    }

    /// Where the small drop is in the view, for the pointing drop to leave
    /// from — or where it would be in the icon's pose if there is none to
    /// see.
    var smallDropCentre: CGPoint {
        let small = rig.smalls[0]
        // While pointing, what is left is only the stub it left through, not
        // a drop: the returning drop goes to the icon's place, where
        // `receiveDrop` puts it, or it would land short and jump.
        guard form.companion != .away,
              small.radius > geometry.smallRadius / geometry.dropScale * 0.4 else {
            return geometry.homeSmallCentre(centre: centre)
        }
        return CGPoint(x: centre.x + small.centre.x * geometry.dropScale,
                       y: centre.y + small.centre.y * geometry.dropScale)
    }

    /// The pointing drop has come home: it goes back into the picture at the
    /// icon's place and the big drop takes it from there, rather than a
    /// second drop growing out of nothing as the first goes out.
    func receiveDrop() {
        let home = OrbChoreography.rig(.apart, moves: false, elapsed: 0)
        before.smalls[0] = home.smalls[0]
        blend.value = 0
        blend.velocity = 0
        if access.reduceMotion { blend.snap() }
        drawn = []
    }

    /// Everything straight to where it is going, for a change that must not
    /// animate — an orb that is about to stand still.
    func snap() {
        strength.snap()
        level.snap()
        blend.snap()
        drawn = []
        tick(delta: 0)
    }

    /// Advances everything by `delta` seconds and draws, if anything changed.
    ///
    /// Driven from the orb's display link rather than by Core Animation: the
    /// shapes have to answer a voice, and an animation rebuilt whenever the
    /// loudness changes restarts its phase and stutters.
    func tick(delta: TimeInterval) {
        let dt = min(max(delta, 0), 0.1)
        strength.advance(by: dt)
        level.advance(by: dt)
        blend.advance(by: dt)
        clock += dt
        if form.moves {
            moving += dt
            if form.companion == .budding { buds.advance(by: dt) }
        }

        let loud = level.value
        let live = OrbChoreography.rig(
            form.companion, moves: form.moves, elapsed: moving,
            level: form.moves || form.swells ? loud : 0, buds: buds.ages, pace: form.pace)
        rig = GooRig.blend(before, live, blend.value)

        let wobble = OrbChoreography.wobbleAmount(form, level: loud)
        // The clock is part of the picture only while there is a ripple to move.
        let picture = rig.numbers + [strength.value, Double(wobble), wobble > 0 ? clock : 0]
        if picture.count == drawn.count,
           zip(picture, drawn).allSatisfy({ abs($0 - $1) < 0.0002 }) {
            return
        }
        drawn = picture

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shape = rig.shape(scale: geometry.dropScale, centre: centre,
                              wobble: wobble, time: clock)
        let path = shape.path
        surface.update(shape, path: path)
        seat.path = path
        seat.shadowPath = path
        drawing.alphaValue = CGFloat(min(1, max(0, strength.value)))
        CATransaction.commit()
    }
}

/// The small drop, out of the orb: what the orb points with.
///
/// Its own view in its own window, because while it is out the big drop stays
/// by the pointer. Blue and shaded like the orb's drops, the size of the icon's
/// small drop, with the same halo and soft shadow — the target treatment,
/// holding up on any content — and a ring that leaves it once when it lands.
/// In flight it stretches a little along its way, as a drop does, and is round
/// again where it lands (`DropMotion`); under Reduce Motion it never stretches.
final class PointerDotView: NSView {
    private let halo = CAShapeLayer()
    private let surface: GooSurface
    /// Holds the halo and the drop so one transform stretches both.
    private let body = CALayer()
    private let landing = CAShapeLayer()
    private let geometry: OrbGeometry
    /// How stretched it is now, eased toward where its speed says it should be.
    private var stretch: CGFloat = 0
    private var heading: CGFloat = 0

    init(frame frameRect: NSRect, geometry: OrbGeometry) {
        self.geometry = geometry
        surface = GooSurface(size: frameRect.size, slots: 1)
        super.init(frame: frameRect)
        wantsLayer = true
        let centre = CGPoint(x: frameRect.width / 2, y: frameRect.height / 2)

        let shape = GooShape(drops: [.init(centre: centre, radius: geometry.smallRadius)])
        let drop = shape.path
        surface.update(shape, path: drop)
        halo.path = drop
        halo.shadowPath = drop
        halo.fillColor = NSColor.clear.cgColor
        halo.shadowRadius = geometry.shadowBlur
        halo.shadowOffset = CGSize(width: 0, height: -geometry.shadowDrop)
        halo.shadowColor = NSColor.black.cgColor
        let radius = geometry.landingRadius
        landing.path = CGPath(ellipseIn: CGRect(
            x: centre.x - radius, y: centre.y - radius,
            width: radius * 2, height: radius * 2), transform: nil)
        landing.lineWidth = geometry.landingWidth
        landing.fillColor = NSColor.clear.cgColor
        landing.opacity = 0

        body.bounds = CGRect(origin: .zero, size: frameRect.size)
        body.position = centre
        for layer in [halo, surface.container] {
            layer.bounds = CGRect(origin: .zero, size: frameRect.size)
            layer.position = centre
            body.addSublayer(layer)
        }
        for layer in [landing, body] {
            layer.bounds = CGRect(origin: .zero, size: frameRect.size)
            layer.position = centre
            self.layer?.addSublayer(layer)
        }
        applyColours()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        // A new accent colour in System Settings recolours the dot at once.
        NotificationCenter.default.addObserver(
            self, selector: #selector(systemColoursChanged),
            name: NSColor.systemColorsDidChangeNotification, object: nil)
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func accessibilityChanged() {
        applyColours()
    }

    required init?(coder: NSCoder) { nil }

    @objc private func systemColoursChanged() { applyColours() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColours()
    }

    private func applyColours() {
        let access = OrbAccessibility.current
        halo.lineWidth = geometry.haloWidth * CGFloat(access.haloScale(for: OrbForm()))
        halo.shadowOpacity = Float(access.shadowOpacity)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let shades = GooShades(body: NSColor.controlAccentColor.cgColor) {
                surface.setShades(shades)
            }
            halo.strokeColor = NSColor.windowBackgroundColor.cgColor
                .copy(alpha: access.haloOpacity) ?? NSColor.windowBackgroundColor.cgColor
            landing.strokeColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        }
    }

    /// The drop's velocity this frame, in points a second: it stretches along
    /// it while it flies and eases back to round as it slows.
    func fly(velocity: CGVector, dt: TimeInterval) {
        let access = OrbAccessibility.current
        let speed = hypot(velocity.dx, velocity.dy)
        let wanted = DropMotion.stretch(speed: Double(speed), moves: access.dropsMove)
        if speed > 30 { heading = atan2(velocity.dy, velocity.dx) }
        // Quicker to stretch than to relax, as a drop under a pull is.
        let rate: CGFloat = wanted > stretch ? 18 : 9
        stretch += (wanted - stretch) * CGFloat(1 - exp(-Double(rate) * min(dt, 0.1)))
        if stretch < 0.002 { stretch = 0 }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.setAffineTransform(DropMotion.transform(angle: heading, stretch: stretch))
        CATransaction.commit()
    }

    /// Round again at once, for a drop leaving the screen: `fly` only runs
    /// while it is out, so a stretch left over from the flight home would
    /// still be on it the next time it appears.
    func settleRound() {
        stretch = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.setAffineTransform(.identity)
        CATransaction.commit()
    }

    /// Says "here" once, when the drop lands on its target: a ring leaving it,
    /// or under Reduce Motion a single brightening.
    func arrive(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            guard OrbAccessibility.current.landingRipple else {
                let pulse = CABasicAnimation(keyPath: "opacity")
                pulse.fromValue = 0.35
                pulse.toValue = 1.0
                pulse.duration = 0.35
                pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.body.add(pulse, forKey: "landing")
                return
            }
            let expand = CABasicAnimation(keyPath: "transform.scale")
            expand.fromValue = 0.3
            // The widest thing the orb ever draws, and the reason the window
            // is as large as it is. Shared with the geometry so the window is
            // sized from the number actually drawn.
            expand.toValue = OrbGeometry.landingRipple
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.85
            fade.toValue = 0.0

            let group = CAAnimationGroup()
            group.animations = [expand, fade]
            group.duration = 0.55
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            group.isRemovedOnCompletion = true
            self.landing.add(group, forKey: "landing")
        }
    }
}
