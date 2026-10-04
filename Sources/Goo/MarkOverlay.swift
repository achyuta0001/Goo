import AppKit
import GooCore

/// Draws a set of marks over whatever the user is looking at.
///
/// The orb is the source of these, not one of them: it flies to the middle of
/// the set and bursts, and the marks bloom where they belong. That is why
/// `hudEnabled` gates only the orb — with the HUD off the marks still draw,
/// and only the flourish is lost.
final class MarkOverlay {
    private var window: NSWindow?

    /// What the overlay is drawing, for a harness that wants a picture of it.
    ///
    /// Drawn out of the window rather than photographed off the screen, which
    /// is what let `--marktest` finally show its work: `screencapture` needs
    /// Screen Recording, and a harness started from a terminal is attributed
    /// to that terminal and does not have it. See `HarnessDisclosure`.
    var drawing: NSView? { window?.contentView }
    private var view: MarkCanvas?
    private var hideWork: DispatchWorkItem?

    /// Bumped by every `show()`. A fade's completion handler only runs if
    /// this hasn't moved since the fade started — otherwise a `hide()` that
    /// was still fading out when a new set arrived would go on to order out
    /// the window and clear the layers `show()` just put up, 200ms late and
    /// with no visible cause. Task 4 calls `hide()` at the start of every
    /// turn and `show()` the moment a set resolves, so this race is routine,
    /// not theoretical.
    private var generation = 0

    /// When the set on screen went up, and what it was granted.
    ///
    /// Here so that taking the marks away can say how long they lasted and
    /// what ended them, which is the one thing `MarkHold`'s numbers have
    /// never been checked against. Cleared on the way out, so a second
    /// `hide()` arriving during the 200ms fade does not write the same
    /// showing down twice.
    private var shownAt: Date?
    private var granted: TimeInterval = 0

    /// - Parameters:
    ///   - marks: already resolved, in screen space.
    ///   - hold: seconds before it fades, from `MarkHold.seconds(for:)`.
    func show(_ marks: [ResolvedMark], hold: TimeInterval) {
        guard !marks.isEmpty else {
            hide()
            return
        }
        generation += 1

        // Every mark in a turn came from one capture, so one screen holds
        // them all. Pick it from the first mark rather than assuming main.
        //
        // A rectangle is the better anchor when there is one, but a mark that
        // resolved to nothing still knows where it is, and a set where none of
        // them resolved used to be turned away here for want of a rectangle —
        // losing every caption but the one the pill could carry. A point
        // anchors a window just as well.
        let top: CGPoint = marks.first(where: { $0.rect != nil })
            .map { CGPoint(x: $0.rect!.x, y: $0.rect!.y) }
            ?? CGPoint(x: marks[0].mark.x, y: marks[0].mark.y)
        let anchor = ScreenGeometry.cocoa(fromTopLeft: top)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) })
                ?? NSScreen.main else { return }

        let window = ensureWindow()
        window.setFrame(screen.frame, display: false)
        view?.frame = NSRect(origin: .zero, size: screen.frame.size)
        // This window covers the whole display, menu bar included, so the
        // captions need telling where the screen actually ends. `visibleFrame`
        // is that: the menu bar and the Dock are already out of it. In the
        // view's own coordinates, so it is the screen's origin subtracted like
        // everything else here.
        let visible = screen.visibleFrame
        let usable = CGRect(x: visible.minX - screen.frame.minX,
                            y: visible.minY - screen.frame.minY,
                            width: visible.width, height: visible.height)
        // The full set: a member with no rectangle still gets a caption at its
        // own point, so it is not silently dropped from the numbering the
        // model's words refer to.
        view?.present(marks, origin: screen.frame.origin, usable: usable)

        // The set being replaced is measured before its numbers are written
        // over. `show` does not go through `hide` — only the empty-set guard
        // above does — so a set paced over another inside one answer, which is
        // what a walkthrough is, would otherwise be the one kind of showing
        // the instrument exists for and the one it never recorded.
        recordDwell(ending: .replaced)

        window.alphaValue = 1
        window.orderFrontRegardless()
        shownAt = Date()
        granted = hold
        // The generation goes in the line because this window covers the
        // whole display and is click-through: a `show` with no matching
        // `hide` is the shape a black screen would take, and without the
        // generation a stale fade cannot be told from a live one.
        Log.ui.notice("""
            marks shown gen=\(self.generation, privacy: .public) \
            marks=\(marks.count, privacy: .public) \
            hold=\(Int(hold * 1000), privacy: .public)ms \
            frame=\(Log.frame(window.frame), privacy: .public)
            """)

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide(ending: .faded) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hold, execute: work)
    }

    /// Writes down what the set on screen measured, and forgets it.
    ///
    /// Written when the set stops being the set on screen, not in the fade's
    /// completion handler: that runs 200ms later and is abandoned outright
    /// when another set arrives in between, which is exactly the busy case
    /// worth measuring.
    ///
    /// `MarkDwell` is what keeps the two endings apart, and the reason to read
    /// `wanted=` rather than `after=`: a showing that faded lasted as long as
    /// the hold told it to, so averaging `after=` over everything would
    /// measure the constant and report it as the answer. Only
    /// `ending=replaced` rows carry a number the user put there.
    ///
    /// Clearing `shownAt` is what keeps one showing to one row, whether the
    /// second call is a `hide()` during the fade or a `show()` landing on top.
    private func recordDwell(ending: MarkDwell.Ending) {
        guard let shownAt else { return }
        self.shownAt = nil
        let shownFor = Date().timeIntervalSince(shownAt)
        let wanted: String
        switch MarkDwell.reading(shownFor: shownFor, hold: granted, ending: ending) {
        case .wantedFor(let seconds): wanted = "\(Int(seconds * 1000))ms"
        case .atLeast(let seconds): wanted = "atLeast\(Int(seconds * 1000))ms"
        }
        Log.ui.notice("""
            marks ended gen=\(self.generation, privacy: .public) \
            after=\(Int(shownFor * 1000), privacy: .public)ms \
            hold=\(Int(self.granted * 1000), privacy: .public)ms \
            ending=\(ending.rawValue, privacy: .public) \
            wanted=\(wanted, privacy: .public)
            """)
    }

    /// - Parameter ending: how the set came down. Everything outside this
    ///   file takes marks away because something else happened — the chord, an
    ///   escape, a barge-in, the next turn — so `.replaced` is the default and
    ///   the only caller passing `.faded` is the hold's own work item.
    func hide(ending: MarkDwell.Ending = .replaced) {
        hideWork?.cancel()
        hideWork = nil
        guard let window, window.isVisible else { return }
        recordDwell(ending: ending)
        let fadeGeneration = generation
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.20
            window.animator().alphaValue = 0
        } completionHandler: { [weak self, weak window] in
            // See `generation`: a `show()` that ran after this fade started
            // owns the window now, and this stale completion must not touch
            // what it drew.
            guard let self, self.generation == fadeGeneration else {
                Log.ui.notice("marks fade abandoned gen=\(fadeGeneration, privacy: .public)")
                return
            }
            window?.orderOut(nil)
            self.view?.clear()
            Log.ui.notice("marks hidden gen=\(fadeGeneration, privacy: .public)")
        }
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }

        let window = NSWindow(
            contentRect: NSScreen.main?.frame ?? .zero,
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary,
                                     .fullScreenAuxiliary, .ignoresCycle]

        let view = MarkCanvas(frame: window.frame)
        window.contentView = view

        self.window = window
        self.view = view
        return window
    }
}

/// The shapes and their captions, one layer each.
private final class MarkCanvas: NSView {
    private var layers: [CALayer] = []

    private static let tint = NSColor.controlAccentColor
    private static let wash = NSColor.systemYellow

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { nil }

    func clear() {
        layers.forEach { $0.removeFromSuperlayer() }
        layers = []
    }

    /// - Parameters:
    ///   - origin: the screen's Cocoa origin, subtracted so marks are placed
    ///     in the view's own coordinates rather than the desktop's.
    ///   - usable: the part of the view a caption may be written on, which is
    ///     the screen minus the menu bar and the Dock.
    func present(_ marks: [ResolvedMark], origin: CGPoint, usable: CGRect) {
        clear()
        // Numbers only earn their place when there is an order to give. One
        // mark needs no telling which to read first.
        let numbered = marks.count > 1

        // No rect to outline is not the same as nothing to show: a mark a set
        // drops here would vanish from the numbering the model's words refer
        // to. Such a mark anchors its caption at the point Goo has for it,
        // with no shape drawn under it.
        let anchors: [CGRect] = marks.map { resolved in
            guard let rect = resolved.rect else {
                return CGRect(origin: cocoaPoint(resolved.mark, origin: origin), size: .zero)
            }
            return cocoaRect(rect, origin: origin)
        }
        let bodies = marks.enumerated().map { index, resolved in
            Self.captionBody(resolved.mark.label, number: numbered ? index + 1 : nil)
        }
        // Every caption placed before any is drawn, because where one goes
        // depends on where the others went: two marks in a corner used to get
        // two captions in the same place.
        let frames = MarkCaptions.place(
            zip(anchors, bodies).map { anchor, body in
                MarkCaptions.Caption(anchor: anchor, size: Self.captionSize(for: body))
            },
            in: usable)

        for (index, resolved) in marks.enumerated() {
            // All at once, with just enough stagger that it does not read as
            // a single flash. A tour was considered and rejected.
            let delay = 0.03 * Double(index)

            if resolved.rect != nil {
                let shape = shapeLayer(for: resolved.mark.shape, in: anchors[index])
                layer?.addSublayer(shape)
                layers.append(shape)
                bloom(shape, delay: delay)
            }

            let caption = captionLayer(body: bodies[index], frame: frames[index])
            layer?.addSublayer(caption)
            layers.append(caption)
            bloom(caption, delay: delay + 0.08)
        }
    }

    /// Screen space measures down from the top of the primary display, and
    /// `ScreenGeometry` flips every display against that same height.
    private func cocoaRect(_ rect: MarkRect, origin: CGPoint) -> CGRect {
        let bottomLeft = ScreenGeometry.cocoa(
            fromTopLeft: CGPoint(x: rect.x, y: rect.y + rect.height))
        return CGRect(x: bottomLeft.x - origin.x, y: bottomLeft.y - origin.y,
                      width: rect.width, height: rect.height)
    }

    private func cocoaPoint(_ mark: Mark, origin: CGPoint) -> CGPoint {
        let cocoa = ScreenGeometry.cocoa(fromTopLeft: CGPoint(x: mark.x, y: mark.y))
        return CGPoint(x: cocoa.x - origin.x, y: cocoa.y - origin.y)
    }

    private func shapeLayer(for shape: Mark.Shape, in frame: CGRect) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = frame
        let bounds = CGRect(origin: .zero, size: frame.size)

        switch shape {
        case .box:
            layer.path = CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                                cornerWidth: 6, cornerHeight: 6, transform: nil)
            outlineWithGlow(layer)

        case .circle:
            layer.path = CGPath(ellipseIn: bounds.insetBy(dx: 0.75, dy: 0.75),
                                transform: nil)
            outlineWithGlow(layer)
            // Attention, not a target. Slow enough to notice only if you look.
            let pulse = CABasicAnimation(keyPath: "transform.scale")
            pulse.fromValue = 1.0
            pulse.toValue = 1.06
            pulse.duration = 1.2
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            layer.add(pulse, forKey: "pulse")

        case .highlight:
            // Deliberately off-palette: the one mark that is never about
            // clicking. An outline round a paragraph says click the paragraph.
            layer.path = CGPath(roundedRect: bounds, cornerWidth: 3,
                                cornerHeight: 3, transform: nil)
            // The edge carries it, not the fill.
            //
            // 22% yellow was calibrated on light content and came out a
            // muddy olive over a dark window, with the text under it harder
            // to read — backwards for the one mark that exists to say "read
            // this". Blending against the backdrop is not available to fix
            // it: this window is transparent, so a `compositingFilter`
            // blends with the window's own empty backing and not with the
            // screen behind it. Tried, photographed, and worse.
            //
            // So the fill retreats to a tint that survives any backdrop
            // without fighting the text, and the boundary does the work. A
            // highlighter's job is to say where to look, and legibility
            // inside the mark matters more than saturation.
            layer.fillColor = Self.wash.withAlphaComponent(0.12).cgColor
            layer.strokeColor = Self.wash.withAlphaComponent(0.85).cgColor
            layer.lineWidth = 2
        }
        return layer
    }

    /// The tinted stroke-plus-glow `.box` and `.circle` share — a control is
    /// something to press, so both read the same way; only their geometry
    /// and `.circle`'s pulse differ.
    private func outlineWithGlow(_ layer: CAShapeLayer) {
        layer.strokeColor = Self.tint.cgColor
        layer.lineWidth = 1.5
        layer.fillColor = Self.tint.withAlphaComponent(0.07).cgColor
        layer.shadowColor = Self.tint.cgColor
        layer.shadowOpacity = 0.75
        layer.shadowRadius = 8
        layer.shadowOffset = .zero
    }

    private static let captionFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    private static let captionHeight: CGFloat = 22

    /// The number and the label as one line, or just the label when a single
    /// mark makes the number meaningless.
    private static func captionBody(_ label: String, number: Int?) -> String {
        number.map { "\($0)  \(label)" } ?? label
    }

    /// How much room that line needs. Separate from drawing it, because the
    /// whole set has to be measured before any of it can be placed.
    private static func captionSize(for body: String) -> CGSize {
        CGSize(width: min(320, body.size(withAttributes: [.font: captionFont]).width + 20),
               height: captionHeight)
    }

    private func captionLayer(body: String, frame: CGRect) -> CATextLayer {
        let layer = CATextLayer()
        layer.string = NSAttributedString(string: body, attributes: [
            .font: Self.captionFont, .foregroundColor: NSColor.white,
        ])
        layer.alignmentMode = .center
        layer.truncationMode = .end
        layer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        layer.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        layer.cornerRadius = 6
        layer.borderWidth = 1
        layer.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

        // Already placed, against the rest of the set — see `MarkCaptions`.
        layer.frame = frame
        return layer
    }

    private func bloom(_ layer: CALayer, delay: TimeInterval) {
        layer.opacity = 0
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.7
        scale.toValue = 1.0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 1.0

        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.22
        group.beginTime = CACurrentMediaTime() + delay
        group.fillMode = .backwards
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "bloom")
        layer.opacity = 1
    }
}
