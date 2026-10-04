import AppKit
import GooCore
import SwiftUI

/// Goo's entire interface, hanging off the notch.
///
/// The notch is physically opaque, so a window sitting over it is invisible and
/// blocks nothing — there are no menu bar items beneath it. That makes it a free
/// hover target: point at the notch and the panel drops out below it.
///
/// Two things about this were learned the hard way. Replacing the window's
/// `contentView` per state change makes AppKit throw from inside its layout
/// pass and takes the whole app down, so the view is built once and observes a
/// model. And hover cannot be driven by `onHover` on a window that resizes
/// underneath the pointer: expanding moves the edges, the pointer lands outside
/// the new bounds, and the panel oscillates. Hover is decided here instead,
/// against explicit regions, with a delay before retracting.
final class NotchPanelController {
    enum Mode: Equatable {
        /// Idle: nothing drawn, just an invisible target over the notch.
        case hidden
        /// Goo is doing something; a compact strip shows what.
        case active
        /// Pointer is on the notch: the live activity.
        case peek
        /// Opened from the keyboard and held open, with a row of actions,
        /// because a keyboard has no pointer to right-click the notch with.
        case pinned

        var bodyHeight: CGFloat {
            switch self {
            // Nothing below the notch until the pointer arrives. A resting lip
            // was there so a Mac at rest still showed Goo was alive, but it is
            // a permanent ornament in someone else's menu bar to answer a
            // question nobody asks twice.
            case .hidden: return 0
            // Working paints in the chins, which are already menu bar height,
            // so it needs no room of its own either. Goo can talk without ever
            // covering a pixel of what is underneath.
            case .active: return 0
            // Both carry the row of controls — model, effort, New, Open Goo —
            // because the owner reaches for them from a hover, not only from
            // the keyboard (2026-09-27).
            // One line of words and the row: the owner found the taller body
            // a big chin hanging off the notch (2026-09-27).
            case .peek, .pinned: return Self.lineHeight + Self.actionRowHeight
            }
        }

        /// Width for the modes that have a fixed one.
        ///
        /// Working does not: the strip is sized to what it has to say, which is
        /// the difference between a small badge beside the notch and a black
        /// bar across the top of the display. `PanelModel.activeWidth` carries
        /// that measurement, because the view and the hit test must agree on it.
        ///
        /// Expanded, it stays inside the notch's shoulders on a 13-inch
        /// display. At 560 points it covered the menu titles and status items
        /// either side of the notch, which is where the pointer is usually
        /// headed when it passes through.
        var width: CGFloat {
            switch self {
            case .hidden: return 0      // nothing is drawn at all
            case .active: return 0      // measured, see activeWidth
            case .peek, .pinned: return 440
            }
        }

        /// The row of controls below the live activity.
        static let actionRowHeight: CGFloat = 40
        /// The single line of what was heard or said.
        static let lineHeight: CGFloat = 30
    }

    /// What the view watches. Built once, never swapped.
    final class PanelModel: ObservableObject {
        @Published var mode: Mode = .hidden
        @Published var notchHeight: CGFloat = 32
        @Published var notchWidth: CGFloat = 185
        @Published var caption = ""
        /// Whether Goo is mid-turn — which is what decides whether there is
        /// anything to stop, and is deliberately not the same question as which
        /// mode the strip is in. The stop button used to be drawn on `.active`,
        /// but pointing at it moves the panel to `.peek` with no delay, so the
        /// button vanished under the pointer reaching for it and could never
        /// actually be clicked.
        @Published var busy = false
        /// How wide the working strip is right now, measured from the caption.
        @Published var activeWidth: CGFloat = 300
        var onTogglePin: (() -> Void)?
        /// Puts the panel away, after something in it opened a window.
        var onRetract: (() -> Void)?
        var onQuit: (() -> Void)?
        /// Called off by the button on the strip.
        var onCancel: (() -> Void)?
    }

    private var window: NotchWindow?
    private let dashboard: DashboardModel
    private let panel = PanelModel()

    private var mode: Mode = .hidden
    /// Whether Goo is mid-turn, which decides what idle looks like.
    private var busy = false

    /// Called when the user presses the stop button on the strip.
    var onCancel: (() -> Void)?

    private var tracker: Timer?
    private var trackingInterval: TimeInterval = 0.03
    private var outsideSince: Date?
    /// Set when the panel retracts itself; cleared once the pointer leaves.
    private var suppressPeekUntilExit = false
    /// Whether a menu is being tracked — the model or effort menu on the card.
    private var menuOpen = false
    private var menuObservers: [NSObjectProtocol] = []
    private var insideSince: Date?
    private var clickMonitor: Any?
    private var localClickMonitor: Any?
    private var keyMonitor: Any?

    /// How long the pointer must be away before the panel retracts. Without it,
    /// brushing past the top of the screen makes the panel flicker.
    private static let retractDelay: TimeInterval = 0.35
    /// And how long it must linger before the panel appears. Crossing the middle
    /// of the menu bar on the way to the right-hand side is not a request to
    /// open anything. A tenth of a second was shorter than a pointer takes to
    /// cross the notch on its way to a menu, so it opened for people who were
    /// only passing; this is closer to the hover intent the rest of macOS uses.
    private static let peekDelay: TimeInterval = 0.30

    /// How often the pointer is checked while it is nowhere near the notch.
    ///
    /// It used to be checked thirty-three times a second, always, which for an
    /// application that is meant to sit there all day is a lot of waking up to
    /// decide nothing has happened. Six times a second is plenty to notice
    /// somebody starting to move upwards, and the rate goes back up as soon as
    /// they are close enough for the delay to be felt.
    private static let restInterval: TimeInterval = 0.16
    private static let closeInterval: TimeInterval = 0.03

    /// How far below the top of the screen still counts as close.
    private static let closeDistance: CGFloat = 220
    /// Slack around the panel, so the pointer may drift a little at its edge.
    private static let edgeSlack: CGFloat = 14

    init(model: DashboardModel) {
        self.dashboard = model
    }

    /// Whether this Mac has a notch to live in.
    ///
    /// `GOO_NO_NOTCH` forces the answer to no. Most Macs do not have one and
    /// fall back to a menu bar item instead, and that path could not be
    /// exercised at all on a machine that does — which is a poor state for the
    /// half of the interface most people will actually see.
    static var notchAvailable: Bool {
        placement != nil
    }

    /// The built-in display and the rectangle its notch occupies.
    private static var placement: (screen: NSScreen, notch: CGRect)? {
        guard ProcessInfo.processInfo.environment["GOO_NO_NOTCH"] == nil else { return nil }
        for screen in NSScreen.screens {
            if let notch = notch(on: screen) { return (screen, notch) }
        }
        return nil
    }

    /// Whether each attached display has a notch, in `NSScreen.screens` order.
    /// What `MenuBarItem` decides from. `GOO_NO_NOTCH` answers no for all of
    /// them, the same as it does for the panel.
    static var displaysHaveNotch: [Bool] {
        let forced = ProcessInfo.processInfo.environment["GOO_NO_NOTCH"] != nil
        return NSScreen.screens.map { !forced && notch(on: $0) != nil }
    }

    /// The rectangle a display's notch occupies, if it has one.
    private static func notch(on screen: NSScreen) -> CGRect? {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea
        else { return nil }

        let width = screen.frame.width - left.width - right.width
        guard width > 40 else { return nil }
        return CGRect(
            x: screen.frame.minX + left.width,
            y: screen.frame.maxY - screen.safeAreaInsets.top,
            width: width,
            height: screen.safeAreaInsets.top)
    }

    // MARK: - Lifecycle

    func show() {
        // Displays come and go. A docked laptop with the lid shut has no notch
        // at all, and the panel was left sitting at coordinates on a screen
        // that no longer exists.
        //
        // Registered before the window is built, not after: launched with the
        // lid shut there is no window to build, and returning first meant
        // nothing was listening when the lid opened — no panel for the rest of
        // the run, and a panel shortcut that thought there was one.
        if !observingScreens {
            observingScreens = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(screensChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
        }
        if menuObservers.isEmpty {
            let centre = NotificationCenter.default
            menuObservers = [
                centre.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                   object: nil, queue: .main) { [weak self] _ in
                    guard let self, self.mode == .peek || self.mode == .pinned else { return }
                    self.menuOpen = true
                },
                centre.addObserver(forName: NSMenu.didEndTrackingNotification,
                                   object: nil, queue: .main) { [weak self] _ in
                    self?.menuOpen = false
                },
            ]
        }
        guard let window = ensureWindow() else {
            Log.ui.notice("panel waiting: no notch attached")
            return
        }
        set(.hidden, animated: false)
        window.orderFrontRegardless()
        Log.ui.notice("panel shown frame=\(Log.frame(window.frame), privacy: .public)")
        startTracking()
    }

    /// Whether `show()` has registered for display changes, so a second call
    /// from `screensChanged` does not register twice.
    private var observingScreens = false

    @objc private func screensChanged() {
        guard let placement = Self.placement else {
            // No notch any more. Put it away rather than leaving it somewhere
            // that is no longer on any screen.
            stopTracking()
            window?.orderOut(nil)
            return
        }
        // A notch that has only now appeared — the lid opened on a laptop
        // launched docked — has no window yet. Build it the way launch would.
        guard window != nil else {
            show()
            return
        }
        panel.notchWidth = placement.notch.width
        panel.notchHeight = placement.notch.height
        window?.setFrame(Self.windowFrame(for: placement), display: true)
        window?.orderFrontRegardless()
        startTracking()
    }

    func hide() {
        stopTracking()
        window?.orderOut(nil)
    }

    /// Told by the app what Goo is doing, so the strip appears while it works.
    func setBusy(_ busy: Bool, caption: String) {
        self.busy = busy
        // Set before the peek/pinned guard below, so the button keeps its own
        // answer to "is there anything to stop" while the panel is open —
        // which is exactly when the old condition lost it.
        panel.busy = busy
        let shown = NotchStrip.caption(caption)
        panel.caption = shown
        panel.activeWidth = NotchStrip.cardWidth(
            notchWidth: panel.notchWidth, textWidth: Self.textWidth(shown))
        guard mode != .pinned, mode != .peek else { return }
        set(busy ? .active : .hidden, animated: true)
    }

    /// The caption font, measured rather than guessed at.
    ///
    /// Sizing the strip from a characters-per-point estimate is wrong by a word
    /// either way depending on what was said, and the error shows: the text
    /// either sits in the middle of empty space or runs into the notch.
    private static let captionFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)

    private static func textWidth(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return (text as NSString)
            .size(withAttributes: [.font: captionFont]).width.rounded(.up)
    }

    /// Driven directly by `--notchtest`, which exercises the transitions that
    /// once threw during layout.
    func debugPeek() { set(.peek, animated: true) }
    func debugPin() { togglePin() }
    func debugRetract() { set(busy ? .active : .hidden, animated: true) }

    // MARK: - Pointer

    private func startTracking() {
        stopTracking()
        let timer = Timer(timeInterval: trackingInterval, repeats: true) { [weak self] _ in
            self?.trackPointer()
        }
        RunLoop.main.add(timer, forMode: .common)
        tracker = timer

        // A click anywhere else puts a pinned panel away.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            guard let self, self.mode == .pinned, !self.pointerIsInPanel() else { return }
            self.set(self.busy ? .active : .hidden, animated: true)
        }

        // And a click in Goo's own windows, which the global monitor never
        // sees. Since Goo joins the Dock while its window is open, a click in
        // it left a pinned panel hanging over it.
        localClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, self.mode == .pinned, event.window !== self.window,
                  !self.pointerIsInPanel() else { return event }
            self.set(self.busy ? .active : .hidden, animated: true)
            return event
        }

        // Escape closes it, the way any panel should.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.mode == .pinned, event.keyCode == 53 else { return event }
            self.set(self.busy ? .active : .hidden, animated: true)
            return nil
        }
    }

    private func stopTracking() {
        tracker?.invalidate()
        tracker = nil
        for monitor in [clickMonitor, keyMonitor, localClickMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        clickMonitor = nil
        localClickMonitor = nil
        keyMonitor = nil
    }

    private func trackPointer() {
        guard mode != .pinned, let placement = Self.placement else { return }
        // A model or effort menu is open, and hangs below the card. Retracting
        // now would pull the card out from under the menu being used.
        guard !menuOpen else {
            outsideSince = nil
            return
        }
        let mouse = NSEvent.mouseLocation

        // Watch closely only when it could matter. Far from the notch the
        // question is "have they started moving up", which does not need
        // thirty-three answers a second.
        let close = mouse.y > placement.notch.minY - Self.closeDistance
        let wanted = close || mode != .hidden ? Self.closeInterval : Self.restInterval
        if abs(trackingInterval - wanted) > 0.001 {
            trackingInterval = wanted
            startTracking()
            return
        }

        // The trigger is the notch itself, barely widened, and the strip below
        // it when one is showing. Thirty points either side reached into the
        // menu bar items beside the notch.
        let trigger = placement.notch.insetBy(dx: -8, dy: 0)
        if trigger.contains(mouse) || pointerIsInPanel() {
            outsideSince = nil
            // Something in the panel just put it away — opening the window,
            // say — with the pointer still on the notch. Reopening under it a
            // moment later would undo the click.
            if suppressPeekUntilExit { return }
            guard mode != .peek else { return }
            // Already showing something? Open at once. Coming from nothing?
            // Wait, so passing through does not fling the panel open.
            let since = insideSince ?? Date()
            insideSince = since
            if mode != .hidden || Date().timeIntervalSince(since) >= Self.peekDelay {
                set(.peek, animated: true)
            }
            return
        }
        insideSince = nil
        suppressPeekUntilExit = false

        guard mode == .peek else { return }
        let since = outsideSince ?? Date()
        outsideSince = since
        if Date().timeIntervalSince(since) >= Self.retractDelay {
            outsideSince = nil
            set(busy ? .active : .hidden, animated: true)
        }
    }

    private func pointerIsInPanel() -> Bool {
        guard mode != .hidden else { return false }
        return cardFrameOnScreen().insetBy(dx: -Self.edgeSlack, dy: -Self.edgeSlack)
            .contains(NSEvent.mouseLocation)
    }

    private func togglePin() {
        set(mode == .pinned ? .peek : .pinned, animated: true)
    }

    /// Opens the panel, or closes it if it is already open.
    ///
    /// The panel could only be reached by putting the pointer on the notch,
    /// which is no use to anyone working from the keyboard and no use at all
    /// on a Mac whose panel is not on the display they are looking at.
    /// Returns false when there is no panel to toggle — no notch attached —
    /// so the caller can open something else rather than ignore the key.
    @discardableResult
    func togglePinnedFromKeyboard() -> Bool {
        // A notch with no window is no panel either, and saying so is what
        // lets the caller fall back to the dashboard.
        guard Self.placement != nil, window != nil else {
            Log.ui.notice("panel shortcut: no panel on this display")
            return false
        }
        Log.ui.notice("panel toggled by keyboard from \(String(describing: self.mode), privacy: .public)")
        togglePin()
        return true
    }

    // MARK: - Geometry

    private func set(_ next: Mode, animated: Bool) {
        guard let placement = Self.placement else { return }
        let previous = mode
        mode = next
        panel.notchHeight = placement.notch.height

        panel.notchWidth = placement.notch.width

        if animated {
            // One spring, one clock — the window itself never moves. Growing
            // overshoots a little, the way the Dock does; shrinking does not,
            // because a panel that bounces on its way out reads as sloppy.
            let growing = next.bodyHeight > previous.bodyHeight
            let curve: Animation = growing
                ? .bouncy(duration: 0.30, extraBounce: 0.16)
                : .snappy(duration: 0.20, extraBounce: 0)
            withAnimation(curve) { panel.mode = next }
        } else {
            panel.mode = next
        }
    }

    /// Where the card is drawn on screen, which is what the pointer is tested
    /// against — the window is much larger than the panel.
    private func cardFrameOnScreen() -> CGRect {
        guard let placement = Self.placement else { return .zero }
        let width: CGFloat
        switch mode {
        case .hidden: width = placement.notch.width + 16
        case .active: width = panel.activeWidth
        default: width = mode.width
        }
        let height = placement.notch.height + mode.bodyHeight
        return CGRect(
            x: placement.notch.midX - width / 2,
            y: placement.screen.frame.maxY - height,
            width: width,
            height: height)
    }

    /// The window is sized once, to the largest the panel ever gets, and never
    /// resized — the panel animates inside it. Recomputed when the displays
    /// change, because the notch it hangs from may have moved or gone.
    private static func windowFrame(for placement: (screen: NSScreen, notch: CGRect)) -> NSRect {
        // The working strip at its widest — both wings full — is wider than
        // the open card on a narrow notch. A window narrower than its content
        // is widened by the hosting view to the right, which drew the card off
        // centre from where the pointer was tested, and put Stop under nothing.
        let widest = max(Mode.pinned.width,
                         placement.notch.width + 2 * NotchStrip.maxWing)
        let tallest = placement.notch.height + Mode.pinned.bodyHeight
        return NSRect(
            x: placement.notch.midX - widest / 2,
            y: placement.screen.frame.maxY - tallest,
            width: widest, height: tallest)
    }

    private func ensureWindow() -> NotchWindow? {
        if let window { return window }
        // Was a fatalError. Unreachable through the one caller that existed,
        // and a landmine all the same: the notch stops existing when the
        // built-in display does, which is what closing the lid on a docked
        // laptop does. Killing the assistant over that is not a reasonable
        // response to somebody plugging in a monitor.
        guard let placement = Self.placement else { return nil }

        // A plain borderless window cannot become key, which leaves every
        // picker in the panel unable to open or commit and no keyboard reaching
        // it at all. A non-activating panel can take key focus without pulling
        // the user out of whatever they are working in.
        let window = NotchWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [
            .canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle,
        ]
        window.acceptsMouseMovedEvents = true

        panel.onTogglePin = { [weak self] in self?.togglePin() }
        panel.onRetract = { [weak self] in
            guard let self else { return }
            self.suppressPeekUntilExit = true
            self.set(self.busy ? .active : .hidden, animated: true)
        }
        panel.onQuit = { NSApp.terminate(nil) }
        panel.onCancel = { [weak self] in self?.onCancel?() }

        window.setFrame(Self.windowFrame(for: placement), display: false)

        let hosting = PassthroughHostingView(
            rootView: NotchPanelView(dashboard: dashboard, panel: panel))
        hosting.cardRect = { [weak self] in
            guard let self else { return .zero }
            // Window coordinates: the card hangs from the top edge.
            let card = self.cardFrameOnScreen()
            let origin = window.frame.origin
            return CGRect(
                x: card.minX - origin.x, y: card.minY - origin.y,
                width: card.width, height: card.height)
        }
        window.contentView = hosting

        self.window = window
        return window
    }
}

/// Goo's mark, moving the way the menu bar's does — droplets drifting in while
/// it listens, the small drop going round while it thinks, droplets budding off
/// while it speaks — and still when it is not working.
///
/// It was three bars: the generic audio glyph, and a third picture of Goo
/// beside the icon and the orb. One mark everywhere is what makes them one
/// thing. It stays one element in every state rather than a dot at rest
/// that turns into something else: a dot beside a name reads as a badge.
private struct MarkGlyph: View {
    let colour: Color
    let motion: GooMark.Motion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Paused when there is nothing to animate, so a still mark costs no
        // redraws at all.
        TimelineView(.animation(paused: motion == .still || reduceMotion)) { timeline in
            Canvas { context, size in
                let mark = GooMark.drawing(
                    centre: CGPoint(x: size.width / 2, y: size.height / 2),
                    side: min(size.width, size.height),
                    motion: reduceMotion ? .still : motion,
                    elapsed: timeline.date.timeIntervalSinceReferenceDate)
                // Canvas is y-down; the mark is drawn y-up.
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                context.fill(Path(mark), with: .color(colour))
            }
        }
        .frame(width: 16, height: 16)
        .animation(.easeInOut(duration: 0.2), value: colour)
    }
}

/// A panel that can hold the keyboard without taking the app's focus away.
private final class NotchWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A hosting view that is only "there" where the panel is actually drawn.
///
/// The window never changes size — resizing it was what made the animation
/// stutter, because a window frame change and a SwiftUI animation are two
/// different clocks and they never agreed. Instead the window stays at its
/// largest and the card animates inside it, which SwiftUI does smoothly. The
/// cost is a large mostly-empty window over the top of the screen, so
/// everything outside the visible card reports no hit and the click falls
/// through to whatever is behind.
private final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    /// The drawn area, in window coordinates.
    var cardRect: () -> CGRect = { .zero }

    override func hitTest(_ point: NSPoint) -> NSView? {
        cardRect().contains(point) ? super.hitTest(point) : nil
    }
}

/// The panel, drawn so that it swallows the notch.
///
/// Rather than hanging below the notch and leaving it as a black bite out of
/// the top, the expanded panel starts at the very top of the screen and is
/// filled black, so the notch becomes part of it. The hardware disappears into
/// the interface: what the user sees is one shape growing downward out of the
/// top of the display.
///
/// It is a live activity, not a copy of the app. It used to open into four
/// tabs — chat, agents, health and a settings form of fourteen controls — which
/// made the notch a second, cramped window and a second settings surface that
/// disagreed with the first. Now it says what is happening, and a click opens
/// the Goo window for everything else.
private struct NotchPanelView: View {
    @ObservedObject var dashboard: DashboardModel
    @ObservedObject var panel: NotchPanelController.PanelModel

    var body: some View {
        engulfingCard
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .preferredColorScheme(.dark)
    }

    private var cardWidth: CGFloat {
        switch panel.mode {
        case .hidden: return panel.notchWidth
        case .active: return panel.activeWidth
        default: return panel.mode.width
        }
    }

    /// The corners tighten as it shrinks, so at rest it reads as a lip on the
    /// notch rather than a small floating card.
    private var cornerRadius: CGFloat {
        switch panel.mode {
        case .hidden: return 9
        case .active: return 16
        case .peek: return 22
        case .pinned: return 22
        }
    }

    private var expanded: Bool { panel.mode == .peek || panel.mode == .pinned }

    private var engulfingCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The chins either side of the notch are free space at menu bar
            // height. Status lives there rather than below, so working costs
            // almost no vertical room over the user's windows.
            wings.frame(height: panel.notchHeight)

            // The body fades in once the shape has started to grow, so the
            // resize reads as the notch opening rather than as a jump cut.
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    liveActivity
                    Divider().overlay(.white.opacity(0.08))
                    actions
                }
                // Drawn exactly as tall as the controller tests the pointer
                // against, so what you see and what holds the panel open agree.
                .frame(height: panel.mode.bodyHeight, alignment: .top)
                .transition(
                    .opacity.combined(with: .offset(y: -6))
                        .animation(.easeOut(duration: 0.18).delay(0.05)))
            }
        }
        .frame(width: cardWidth, alignment: .leading)
        // At rest the card is drawn but painted with nothing, so the pointer
        // still has a window to arrive at while the screen shows no sign of
        // one. Working paints only the strip beside the notch. Pure black,
        // because it has to be the same colour as the hardware it grows from.
        .background(Color.black.opacity(panel.mode == .hidden ? 0 : 1), in: shape)
        .overlay(shape.strokeBorder(.white.opacity(expanded ? 0.08 : 0)))
        .shadow(
            color: .black.opacity(panel.mode == .hidden ? 0 : 0.4),
            radius: panel.mode == .hidden ? 0 : 16,
            y: panel.mode == .hidden ? 0 : 8)
        .contentShape(Rectangle())
        // A click on the live activity opens the window, which is where
        // everything the notch no longer carries now lives. Pinned — reached
        // from the keyboard — has buttons of its own, so it ignores the card.
        .onTapGesture { if panel.mode != .pinned { openWindow() } }
        .contextMenu {
            Button("Open Goo") { openWindow() }
            Button("New Conversation") {
                dashboard.onNewConversation?()
                panel.onRetract?()
            }
            Button("Settings\u{2026}") {
                dashboard.onOpenSettings?()
                panel.onRetract?()
            }
            if dashboard.hudEnabled {
                Button(dashboard.orbHidden ? "Show the Orb" : "Hide the Orb") {
                    dashboard.onToggleOrb?()
                }
            }
            Divider()
            Button("Quit Goo") { panel.onQuit?() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Goo")
    }

    private func openWindow() {
        dashboard.onOpenDashboard?()
        panel.onRetract?()
    }

    /// Square at the top where it meets the edge of the display, rounded below,
    /// so it looks like the notch itself grew.
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: cornerRadius,
            bottomTrailingRadius: cornerRadius, topTrailingRadius: 0,
            style: .continuous)
    }

    /// Content level with the notch, split around it.
    ///
    /// The notch covers the middle of this strip, so nothing may sit there —
    /// but the space to either side is otherwise wasted, and it is the one
    /// place a panel can show something without covering anybody's window.
    /// Leading is identity and state; trailing is what is being said.
    private var wings: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // Nothing at all until the notch is engaged. A resting glyph
                // beside an idle notch is decoration sitting in the menu bar
                // forever, which is exactly what a menu bar item was removed to
                // avoid. Goo earns the space by having something to say.
                if panel.busy {
                    stopButton
                }
                if panel.mode != .hidden {
                    MarkGlyph(colour: stateColour, motion: markMotion)
                }
            }
            .padding(.trailing, 10)
            .frame(width: wingWidth, alignment: .trailing)
            .clipped()

            // The notch itself.
            Color.clear.frame(width: panel.notchWidth)

            HStack(spacing: 7) {
                if panel.mode == .active {
                    // The one line of text on the strip: what is being heard,
                    // or what is being said, or the state when there is neither.
                    Text(stripText)
                        .font(.caption).foregroundStyle(.primary)
                        .lineLimit(1).truncationMode(.head)
                } else if expanded {
                    Text(activityWord ?? "Goo")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .frame(width: wingWidth, alignment: .leading)
            .clipped()
        }
    }

    /// Half of what the notch leaves over.
    ///
    /// The gutter has to be inside this, not added to it. Padding applied
    /// outside a fixed width makes each wing ten points wider than its share,
    /// and a row of fixed-width children cannot compress — so the extra twenty
    /// points came off the ends: what the user said ran past the edge of the
    /// card, and the state word was pushed into the wave beside it.
    private var wingWidth: CGFloat {
        max(0, (cardWidth - panel.notchWidth) / 2)
    }

    /// The mark moves the way the menu bar's does: droplets drifting in while
    /// it listens, the small drop going round while it thinks, droplets
    /// budding off while it speaks.
    private var markMotion: GooMark.Motion {
        guard panel.mode == .active || panel.busy else { return .still }
        let text = dashboard.stateText
        if text.hasPrefix("Listening") || text.hasPrefix("Dictating") { return .merging }
        if text.hasPrefix("Thinking") { return .orbiting }
        if text.hasPrefix("Speaking") { return .budding }
        return .still
    }

    /// Calls off whatever Goo is doing.
    ///
    /// Sitting on the strip because the strip is the only thing on screen while
    /// Goo is working, and a control for stopping something has to be where the
    /// something is. Escape does the same from anywhere, for the far more
    /// common case of the user's hands already being on the keyboard.
    ///
    /// A real button, not a tapped image: an image with a gesture on it is
    /// invisible to VoiceOver and to Full Keyboard Access, and at sixteen
    /// points it was also smaller than anything a pointer should have to hit.
    private var stopButton: some View {
        Button {
            panel.onCancel?()
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 9, weight: .bold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .help("Stop — or press Escape")
        .accessibilityLabel("Stop")
    }

    /// What the working strip says.
    ///
    /// The caption when there is one — the words being heard, or the sentence
    /// being spoken — and the state otherwise. Never both.
    private var stripText: String {
        if !panel.caption.isEmpty { return panel.caption }
        return activityWord ?? "Goo"
    }

    /// A word for what Goo is doing, or nothing when it is doing nothing.
    private var activityWord: String? {
        let text = dashboard.stateText
        for prefix in ["Listening", "Thinking", "Speaking", "Dictating"]
        where text.hasPrefix(prefix) {
            return text
        }
        return nil
    }

    /// Whether the last exchange is recent enough to still be interesting.
    /// An hour-old transcript on hover is clutter, not information.
    private var recentTurn: Turn? {
        guard let turn = dashboard.turns.first(where: { !$0.isSilentFollowUp }),
              Date().timeIntervalSince(turn.askedAt) < 180
        else { return nil }
        return turn
    }


    /// What is happening now: the exchange in flight or just finished, the
    /// step Goo is waiting on, and any agent at work. Never a history.
    private var liveActivity: some View {
        HStack(spacing: 8) {
            Text(liveLine)
                .font(.subheadline).foregroundStyle(.primary)
                .lineLimit(1).truncationMode(.head)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .frame(height: NotchPanelController.Mode.lineHeight)
    }

    /// One line: the words in flight, the step Goo is waiting on, the last
    /// thing heard, or how to start.
    private var liveLine: String {
        if !panel.caption.isEmpty { return panel.caption }
        if dashboard.following, let step = dashboard.taskSteps.last { return step }
        if let turn = recentTurn { return turn.heard }
        return "Hold \(dashboard.talkChord.symbols) to talk"
    }


    /// Model, effort, and the two things most often wanted from here: a
    /// fresh conversation and the window. On the hover card as well as the
    /// pinned one: they were once kept for the keyboard only, with model and
    /// effort moved to Settings, and they belong back where they were.
    private var modelName: String {
        dashboard.catalog.options(including: dashboard.model)
            .first { $0.value == dashboard.model }?.displayName ?? dashboard.model
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Model", selection: $dashboard.model) {
                    ForEach(dashboard.catalog.options(including: dashboard.model)) {
                        Text($0.displayName).tag($0.value)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Text(modelName)
            }
            .help("Model")
            .accessibilityLabel("Model, \(modelName)")
            if !dashboard.assistantEffortLevels.isEmpty {
                Menu {
                    Picker("Effort", selection: Binding(
                        get: { dashboard.assistantEffort },
                        set: { dashboard.effort = $0 })
                    ) {
                        ForEach(dashboard.assistantEffortLevels, id: \.self) {
                            Text($0.capitalized).tag($0)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(dashboard.assistantEffort.capitalized)
                }
                .help("Effort")
                .accessibilityLabel("Effort, \(dashboard.assistantEffort)")
            }
            Spacer()
            Button {
                dashboard.onNewConversation?()
                panel.onRetract?()
            } label: {
                Label("New", systemImage: "square.and.pencil")
            }
            .help("New Conversation")
            Button {
                openWindow()
            } label: {
                Label("Window", systemImage: "macwindow")
            }
            .help("Open Goo")
            Button {
                dashboard.onOpenSettings?()
                panel.onRetract?()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .labelStyle(.iconOnly)
            .help("Settings")
            Button {
                panel.onQuit?()
            } label: {
                Label("Quit Goo", systemImage: "power")
            }
            .labelStyle(.iconOnly)
            .help("Quit Goo")
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .font(.subheadline)
        .padding(.horizontal, 16)
        .frame(height: NotchPanelController.Mode.actionRowHeight)
        // A miss between two controls is not a click on the card, which would
        // open the window out from under somebody aiming at a menu.
        .contentShape(Rectangle())
        .onTapGesture {}
    }

    /// One colour for Goo's own state. Which state it is, the glyph's motion
    /// already says; orange and green were the colours macOS uses for the
    /// microphone and camera being in use, which is a different claim.
    private var stateColour: Color {
        activityWord == nil ? .secondary : .accentColor
    }
}
