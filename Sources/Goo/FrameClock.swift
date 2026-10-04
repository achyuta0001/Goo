import AppKit
import QuartzCore

/// Calls back once per display refresh, with the real time since the last one.
///
/// The orbs used to run on `Timer`s at 1/60 or 1/30 of a second. A timer
/// drifts against vsync, so frames were doubled or dropped now and then — a
/// visible judder on the one element that is always on screen — and on a
/// 120 Hz display the orb ran at a quarter or half of the rate of the pointer
/// it sits beside. A display link runs at the display's own rate, and
/// the time it reports is what the springs integrate over.
final class FrameClock: NSObject {
    /// How much of the display's rate a caller wants.
    enum Rate {
        /// Keeping company with the pointer: smooth, but no faster than it
        /// needs to be for something on screen all day.
        case calm
        /// A flight, a voice, a turn: whatever the display can do.
        case lively
    }

    /// Given the seconds since the last frame; answers whether to keep going.
    /// An owner that has gone away answers no, and the link is let go rather
    /// than firing at 60 Hz for nobody.
    private let onFrame: (TimeInterval) -> Bool
    private var link: CADisplayLink?
    private var previous: CFTimeInterval?

    init(onFrame: @escaping (TimeInterval) -> Bool) {
        self.onFrame = onFrame
    }

    var isRunning: Bool { link != nil }

    var rate: Rate = .calm {
        didSet { if rate != oldValue { applyRate() } }
    }

    /// Starts ticking at the refresh of whichever display `view` is on. A
    /// view-owned link follows its window from display to display, which is
    /// what an orb that crosses screens needs.
    func start(on view: NSView) {
        guard link == nil else { return }
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        // Other apps track the pointer in their own event loops, so the link
        // has to keep firing through them.
        link.add(to: .main, forMode: .common)
        self.link = link
        previous = nil
        applyRate()
    }

    func stop() {
        link?.invalidate()
        link = nil
        previous = nil
    }

    private func applyRate() {
        switch rate {
        case .calm:
            link?.preferredFrameRateRange = CAFrameRateRange(
                minimum: 30, maximum: 60, preferred: 60)
        case .lively:
            link?.preferredFrameRateRange = CAFrameRateRange(
                minimum: 60, maximum: 120, preferred: 120)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let delta = previous.map { now - $0 } ?? (link.targetTimestamp - link.timestamp)
        previous = now
        // Clamped: after sleep or a long stall the springs take one ordinary
        // long frame, not a leap of however many minutes the Mac was shut.
        if !onFrame(min(max(delta, 0), 0.1)) { stop() }
    }
}
