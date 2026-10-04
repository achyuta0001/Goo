import AppKit
import GooCore

/// The menu bar icon: Goo's mark — two drops of goo — moving when Goo does.
///
/// It was a five-bar waveform, which is the generic audio symbol: beside
/// Control Centre, Now Playing and dictation it read as one more audio app,
/// and it looked nothing like the icon or the orb. The menu bar is the only
/// place many people see Goo besides the orb, so it carries the mark, and the
/// motion lives in the mark itself:
///
/// - idle: the mark, still, and no timer;
/// - listening: droplets drift in and are taken up by the big drop;
/// - thinking: the small drop goes round the big one;
/// - speaking: droplets bud off the big drop with a steady beat.
///
/// Drawn in `labelColor`, like a template image, so the system's menu bar
/// appearance — light, dark, tinted, Reduce Transparency — decides its colour.
final class StatusMarkView: NSView {
    enum Mode {
        case idle
        case listening
        case thinking
        case speaking
    }

    var mode: Mode = .idle {
        didSet {
            guard mode != oldValue else { return }
            restart()
        }
    }

    /// Seconds since the current mode started moving.
    private var elapsed: TimeInterval = 0
    private var startedAt: TimeInterval = 0
    private var timer: Timer?

    /// Square, the width of a system menu bar extra.
    static let preferredWidth: CGFloat = 24

    deinit { timer?.invalidate() }

    /// Clicks belong to the status item's button, not to this decoration.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func restart() {
        timer?.invalidate()
        timer = nil
        elapsed = 0

        // Idle draws once and stops: a menu bar item has no business burning a
        // timer while nothing is happening. Under Reduce Motion it never moves
        // at all — the notch strip and the orb already say what state Goo is
        // in, and the menu bar is not somewhere motion is wanted.
        guard mode != .idle, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            needsDisplay = true
            return
        }

        startedAt = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.elapsed = ProcessInfo.processInfo.systemUptime - self.startedAt
            self.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let motion: GooMark.Motion
        switch mode {
        case .idle: motion = .still
        case .listening: motion = .merging
        case .thinking: motion = .orbiting
        case .speaking: motion = .budding
        }
        let mark = GooMark.drawing(
            centre: CGPoint(x: bounds.midX, y: bounds.midY),
            side: min(bounds.width, bounds.height), motion: motion, elapsed: elapsed)

        context.setFillColor(NSColor.labelColor.cgColor)
        context.addPath(mark)
        context.fillPath()
    }
}
