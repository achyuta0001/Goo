import AppKit
import GooCore

/// Names the thing Goo is pointing at.
///
/// The marking itself is the orb's job now — it flies to the target and pulses
/// there. All that is left for this layer is the label, so you know the red
/// ring is sitting on "the Save button" and not merely somewhere.
final class OverlayController {
    private var window: NSWindow?
    private var hideWork: DispatchWorkItem?

    /// Bumped by every `point(at:)`. A fade's completion handler only runs if
    /// this hasn't moved since the fade started — otherwise a `hide()` that
    /// was still fading out when a new target arrived would go on to order
    /// out the window after `point(at:)` had already re-shown the pill on
    /// it, 180ms late and with no visible cause. Same bug, same fix, as
    /// `MarkOverlay.generation`.
    private var generation = 0

    /// Shows the label under a screen coordinate as reported by the
    /// accessibility API, which measures from the top left of the primary
    /// display.
    func point(at tag: Mark, duration: TimeInterval = 4.0) {
        let label = tag.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            hide()
            return
        }
        generation += 1

        let cocoaPoint = Self.cocoaPoint(fromAccessibility: CGPoint(x: tag.x, y: tag.y))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cocoaPoint) })
                ?? NSScreen.main else { return }

        let window = ensureWindow()
        let view = window.contentView as? LabelView
        let width = min(320, max(70, CGFloat(label.count) * 7.5 + 26))
        let size = NSSize(width: width, height: 26)

        // Sit below the target, flipping above it near the bottom of a screen.
        var origin = NSPoint(x: cocoaPoint.x - width / 2, y: cocoaPoint.y - 46)
        if origin.y < screen.visibleFrame.minY {
            origin.y = cocoaPoint.y + 26
        }
        origin.x = min(max(screen.visibleFrame.minX + 4, origin.x),
                       screen.visibleFrame.maxX - width - 4)

        window.setFrame(NSRect(origin: origin, size: size), display: false)
        view?.frame = NSRect(origin: .zero, size: size)
        view?.setText(label)

        window.alphaValue = 0
        window.orderFrontRegardless()
        Log.ui.notice("""
            pill shown gen=\(self.generation, privacy: .public) \
            frame=\(Log.frame(window.frame), privacy: .public)
            """)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = 1
        }

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        guard let window, window.isVisible else { return }
        let fadeGeneration = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            window.animator().alphaValue = 0
        } completionHandler: { [weak self, weak window] in
            // See `generation`: a `point(at:)` that ran after this fade
            // started owns the window now, and this stale completion must
            // not touch what it drew.
            guard let self, self.generation == fadeGeneration else {
                Log.ui.notice("pill fade abandoned gen=\(fadeGeneration, privacy: .public)")
                return
            }
            window?.orderOut(nil)
            Log.ui.notice("pill hidden gen=\(fadeGeneration, privacy: .public)")
        }
    }

    var isVisible: Bool { window?.isVisible ?? false }

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 26),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = LabelView(frame: window.frame)

        self.window = window
        return window
    }

    /// Accessibility measures down from the top of the primary display; Cocoa
    /// measures up from its bottom.
    static func cocoaPoint(fromAccessibility point: CGPoint) -> NSPoint {
        ScreenGeometry.cocoa(fromTopLeft: point)
    }
}

/// A dark rounded pill with the target's name in it.
private final class LabelView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        label.frame = bounds.insetBy(dx: 10, dy: 4)
    }

    func setText(_ text: String) {
        label.stringValue = text
        needsLayout = true
    }
}
