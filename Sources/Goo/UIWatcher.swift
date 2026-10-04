import AppKit
import GooCore

/// Notices when the user has actually done the thing.
///
/// A walkthrough should advance because the screen moved on, not because a
/// timer expired. Sampling the frontmost window and its controls is a coarse
/// signal, but it is the difference between waiting for someone and talking
/// over them.
final class UIWatcher {
    var onChange: (() -> Void)?

    /// Which signal fired, for diagnostics.
    private(set) var lastReason = ""

    private var timer: Timer?
    private var baseline: String?
    private var candidate: String?
    private var baselinePixels: UInt64 = 0
    private var ticks = 0

    /// How many of the 64 cells must differ before the picture counts as
    /// changed. Low enough to catch a menu opening, high enough to ignore a
    /// caret blinking or a clock ticking over.
    private static let pixelThreshold = 12

    /// How often to look. Every sample costs an accessibility walk, but the
    /// interval is also the floor on how late Goo can be: whatever it says is
    /// about a screen at least this old, before the model has even seen it.
    private static let tick: TimeInterval = 0.45

    /// Whether the accessibility tree was too sparse to be trusted on its own.
    private var axIsThin = false

    /// Begins watching from whatever is on screen right now.
    func start() {
        stop()
        PixelDigest.shared.refresh()
        baselinePixels = PixelDigest.shared.hash
        let (text, thin) = Self.fingerprint()
        baseline = text
        axIsThin = thin
        timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { [weak self] _ in
            self?.sample()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        baseline = nil
        candidate = nil
        baselinePixels = 0
        ticks = 0
    }

    var isWatching: Bool { timer != nil }

    private func sample() {
        ticks += 1
        // A screen capture costs far more than reading the accessibility tree,
        // so the picture is only refreshed every third pass.
        if ticks % 3 == 0, axIsThin {
            PixelDigest.shared.refresh()
        }

        let (now, thin) = Self.fingerprint()
        axIsThin = thin

        // The picture is only consulted where the accessibility tree cannot
        // help. Everywhere else it is noise: a notification sliding in, a clock
        // ticking over, another window redrawing behind the one in use.
        let pixelsMoved = thin && PixelDigest.distance(
            PixelDigest.shared.hash, baselinePixels) > Self.pixelThreshold

        guard now != baseline || pixelsMoved else {
            candidate = nil
            return
        }

        // Require the change to hold for two samples: menus opening and closing
        // under the pointer would otherwise count as progress. A pixel change is
        // already tolerant, so it stands on its own.
        if pixelsMoved {
            lastReason = "pixels"
            stop()
            onChange?()
            return
        }
        // Unless the user has plainly gone somewhere else. Switching
        // application is not something that happens by accident, and the second
        // sample spent confirming it is a second spent letting the screen get
        // further ahead of whatever Goo is about to say about it.
        if !ScreenSignature.isStrongChange(baseline ?? "", now), candidate != now {
            candidate = now
            return
        }
        lastReason = ScreenSignature.describeDifference(baseline ?? "", now)
        stop()
        onChange?()
    }

    /// A fingerprint of what the user is looking at.
    ///
    /// Four signals, because each one alone has a blind spot. The window title
    /// and control list miss typing into a field that is already focused. Labels
    /// alone miss scrolling, which moves everything without renaming anything.
    /// Positions alone miss a checkbox being ticked. And none of them see a
    /// canvas, which is what the pixel digest is for.
    static func signature() -> String {
        fingerprint().text
    }

    /// - Returns: the fingerprint, and whether the accessibility tree misses the
    ///   part of the window the user is working in — which is when the pixel
    ///   digest earns its cost.
    static func fingerprint() -> (text: String, thinAX: Bool) {
        let app = AXScanner.frontmostAppName
        let title = AXScanner.focusedWindowTitle ?? ""
        let elements = AXScanner.focusedWindowElements(limit: 40)

        // Positions are rounded so a pixel of drift is not a change, but a
        // scroll is.
        let controls = elements.map {
            "\($0.role):\($0.label):\(Int($0.x / 20)):\(Int($0.y / 20))"
        }.joined(separator: "|")

        let text = [
            app, title, String(elements.count),
            String(controls.hashValue),
            AXScanner.focusedElementState(),
        ].joined(separator: "/")
        return (text, UIElementList.isThin(elements, windowArea: AXScanner.focusedWindowArea()))
    }
}
