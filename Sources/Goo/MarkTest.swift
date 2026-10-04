import AppKit
import GooCore

/// Drives one real turn and shows where every `<mark>`/`<point>` in the
/// answer actually landed.
///
/// `--markshot` proves the overlay draws a set once it is handed one; this
/// proves the set gets handed to it correctly in the first place — the real
/// element list, the real picture-to-screen conversion, the real
/// `PointSnap`. The point of the harness is telling apart the two ways a
/// mark can resolve: it either snapped onto a control Goo named for the
/// model, or it fell back to extents the model measured on the picture
/// itself. A run where every mark says the second means the element list
/// never reached the model — a real problem, not a rounding error.
enum MarkTest {
    private static var session: ClaudeSession?
    private static var filter = ResponseStreamFilter()
    private static var segments: [Segment] = []
    private static var frame: CaptureFrame?
    private static var elements: [UIElement] = []

    static func run(question: String) -> Never {
        // Claimed as an accessory application before anything else happens.
        //
        // Without it the capture path crashes the moment it is asked for the
        // focused window rather than the whole display: `CGS_REQUIRE_INIT`,
        // because `NSWorkspace.frontmostApplication` wants a window-server
        // connection this process never opened. The whole-display path does
        // not, which is why it was never noticed — the harness could only
        // test the scope it happened to be set to. `--markshot` has claimed
        // its policy from the start.
        NSApplication.shared.setActivationPolicy(.accessory)

        guard let cli = ClaudeCLI.resolve() else {
            print("FAIL: Claude Code CLI not found")
            exit(1)
        }

        // Model, effort and the system-prompt flag all come from settings,
        // as they do in the app. They did not: this harness took the
        // `Configuration` defaults and so ran every check at effort medium
        // while Goo itself runs low, which makes it a harness that answers a
        // question nobody asked. The whole point of it is to say what the
        // real turn will do.
        let settings = Settings.shared
        let session = ClaudeSession(
            configuration: .init(
                cliPath: cli,
                workingDirectory: FileManager.default.temporaryDirectory,
                systemPrompt: Prompt.talk(length: settings.answerLength),
                model: settings.assistantChoice.model,
                effort: settings.assistantChoice.effort,
                replacesSystemPrompt: settings.leanSystemPrompt,
                disablesTools: settings.disableTools))
        print("backend: model=\(settings.assistantChoice.model) effort=\((settings.assistantChoice.effort ?? "none")) "
            + "systemPrompt=\(settings.leanSystemPrompt ? "replaced" : "appended") "
            + "tools=\(settings.disableTools ? "off" : "denied")")
        print(HarnessConfig.disclosure())
        session.onEvent = { event in handle(event) }
        self.session = session

        print("you: \(question)")
        ask(question)

        // A harness that can hang forever is worse than one that fails. One
        // real turn — image, element list, model round trip — has never
        // taken close to this long; if it does, something upstream is stuck.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            print("FAIL: timed out waiting for an answer")
            exit(1)
        }
        RunLoop.main.run()
        fatalError("unreachable")
    }

    private static func ask(_ transcript: String) {
        filter = ResponseStreamFilter()
        segments = []

        Task { @MainActor in
            let shot = await ScreenCapturer.capture()
            // The briefing the app actually sends, coordinates measured on the
            // picture and all — the same reason GuideTest assembles its own
            // rather than a hand-built stand-in.
            let (scanned, hidden) = AXScanner.scanFocusedWindow()
            let menus = AXScanner.menuElements()
            elements = scanned + menus + hidden
            frame = shot?.frame
            // Printed because every coordinate below is meaningless without
            // it. A picture scoped to a window has its own origin, and the
            // difference between a mark that landed and a mark that was
            // converted through the wrong space is invisible unless the
            // space is on the page.
            if let f = shot?.frame {
                print("picture: \(Int(f.width))x\(Int(f.height)) at "
                    + "\(Int(f.originX)),\(Int(f.originY)) scale \(String(format: "%.3f", f.scale)) "
                    + (f.showsWholeDisplay ? "(whole display)" : "(focused window)"))
            } else {
                print("picture: none")
            }
            let context = ScreenBriefing.build(
                appName: AXScanner.frontmostAppName,
                windowTitle: AXScanner.focusedWindowTitle,
                frame: shot?.frame,
                elements: scanned,
                menus: menus,
                otherWindows: AXScanner.otherWindowTitles(),
                outOfView: hidden)
            _ = session?.send(
                text: Prompt.compose(context: context, transcript: transcript),
                screenshot: shot?.image)
        }
    }

    private static func handle(_ event: ClaudeEvent) {
        switch event {
        case .textDelta(let text):
            segments += filter.append(text)

        case .result:
            let tail = filter.flush()
            if !tail.isEmpty { segments.append(.text(tail)) }
            report()
            exit(0)

        case .sessionStarted, .toolUse, .toolCall, .unknown:
            break
        }
    }

    // MARK: - Reporting

    private static func report() {
        let spoken = segments.map { segment -> String in
            switch segment {
            case .text(let text): return text
            case .awaitUser: return "<next>"
            case .point(let mark): return tagLiteral(mark)
            }
        }.joined()
        print("\nanswer: \(spoken)")
        print("grouping: \(grouping())")

        let marks = segments.compactMap { segment -> Mark? in
            if case .point(let mark) = segment { return mark }
            return nil
        }
        guard !marks.isEmpty else {
            print("\nno <mark> or <point> tags in the answer")
            return
        }

        let resolved = marks.map(resolve)
        for (asked, result) in zip(marks, resolved) {
            print(describe(asked: asked, result: result))
        }

        let words = marks.reduce(0) { $0 + $1.label.split(separator: " ").count }
        let captions = resolved.filter { $0.rect != nil }.count
        let held = MarkHold.seconds(for: resolved)
        print(String(format: "\nheld for %.1fs  (%d captions, %d words)", held, captions, words))
        photograph(resolved, held: held)
    }

    /// Draws the set and writes a picture of it.
    ///
    /// The harness that reports and the harness that photographs were two
    /// different harnesses here: this one printed where every mark resolved —
    /// the part that was wrong, twice — while the overlay was never drawn, so
    /// the numbers were checked against the screen by hand.
    ///
    /// `screencapture` was never the answer. It needs Screen Recording, which
    /// a harness started from a terminal does not have however well the app is
    /// granted it, because the process is attributed to the terminal.
    /// The overlay's own view draws into a bitmap and needs nothing.
    ///
    /// **Bounded by construction rather than by dispatch.** The first version
    /// scheduled its take-down on `DispatchQueue.main` and hung twice, leaving
    /// marks over the window somebody was working in until it was killed by
    /// hand: this runs inside a `Task { @MainActor }` that is itself inside
    /// `RunLoop.main.run()`, and a block scheduled onto a main queue from
    /// there is not guaranteed to be reached. Spinning the run loop for a
    /// fixed interval is, because the time is spent here rather than promised
    /// by somebody else.
    private static func photograph(_ resolved: [ResolvedMark], held: TimeInterval) {
        guard let folder = shotFolder else { return }
        let overlay = MarkOverlay()
        // A short hold, not the four seconds the app would grant. This draws
        // on a real screen and owes it back.
        overlay.show(resolved, hold: 1.0)
        // Long enough for the layers to be laid out and the bloom to settle,
        // short enough that nobody is looking at it for long.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))

        defer {
            overlay.hide()
            // The fade is 200ms and the window is ordered out at the end of
            // it, so the process outlives its own picture by exactly that.
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            exit(0)
        }

        guard let view = overlay.drawing,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return print("    nothing drawn to photograph") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            return print("    could not encode the overlay")
        }
        try? FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true)
        let path = "\(folder)/marks.png"
        try? data.write(to: URL(fileURLWithPath: path))
        print("    \(path) — \(Int(view.bounds.width))x\(Int(view.bounds.height))"
              + "  (held 1.0s, not \(String(format: "%.1f", held))s: this is a harness)")
    }

    /// Where to write the picture, when asked for one.
    static var shotFolder: String?

    /// Whether the marks in the answer arrived as one set (nothing but
    /// whitespace between them) or were paced out as separate steps —
    /// exactly the distinction `flushPendingMarks` acts on in the real app.
    private static func grouping() -> String {
        var runs: [Int] = []
        var current = 0
        for segment in segments {
            switch segment {
            case .point:
                current += 1
            case .text(let text):
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if current > 0 { runs.append(current) }
                current = 0
            case .awaitUser:
                continue
            }
        }
        if current > 0 { runs.append(current) }

        switch runs.count {
        case 0: return "no marks"
        case 1: return "arrived as one set of \(runs[0])"
        default:
            let sizes = runs.map(String.init).joined(separator: ", ")
            return "arrived as \(runs.count) separate steps (sizes: \(sizes)), sentences between them"
        }
    }

    /// A mark round-tripped back to the tag the model would have written, for
    /// the reconstructed answer text — `ResponseStreamFilter` keeps only the
    /// parsed value, not the literal markup.
    private static func tagLiteral(_ mark: Mark) -> String {
        var attrs = "shape=\"\(mark.shape.rawValue)\" x=\"\(fmt(mark.x))\" y=\"\(fmt(mark.y))\""
        if let w = mark.width, let h = mark.height {
            attrs += " w=\"\(fmt(w))\" h=\"\(fmt(h))\""
        }
        attrs += " label=\"\(mark.label)\""
        return "<mark \(attrs)>"
    }

    /// The same conversion `AppDelegate.mark(_:)` applies before handing marks
    /// to `PointSnap` — picture coordinates onto the screen, then snapped.
    private static func resolve(_ asked: Mark) -> ResolvedMark {
        var onScreen = asked
        if let frame {
            if let w = asked.width, let h = asked.height {
                let rect = frame.screenRect(fromModel: asked.x, asked.y, w, h)
                onScreen = Mark(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2,
                                width: rect.width, height: rect.height,
                                shape: asked.shape, label: asked.label)
            } else {
                let (x, y) = frame.screenPoint(fromModel: asked.x, asked.y)
                onScreen = Mark(x: x, y: y, shape: asked.shape, label: asked.label)
            }
        }
        return PointSnap.resolve(onScreen, to: elements)
    }

    /// Prints one mark's two-line report: what was asked, and where it ended
    /// up, telling apart a real control from a guess at its extent.
    private static func describe(asked: Mark, result: ResolvedMark) -> String {
        var lines: [String] = []
        let askedSize = asked.width.flatMap { w in asked.height.map { h in " \(fmt(w))x\(fmt(h))" } } ?? ""
        lines.append(
            "mark  shape=\(asked.shape.rawValue)  asked=(\(fmt(asked.x)),\(fmt(asked.y))\(askedSize))"
                + "  label=\"\(asked.label)\"")

        guard let rect = result.rect else {
            lines.append("      no element within 48pt, and no width/height given — nothing drawn")
            return lines.joined(separator: "\n")
        }

        // `PointSnap` says which branch it took. This used to be inferred
        // here by matching the rectangle back against the offered elements —
        // an inference about a decision, kept away from the decision. The
        // element is still looked up, but only to name it.
        if result.source == .accessibility, let element = elements.first(where: {
            $0.x == rect.x && $0.y == rect.y && $0.width == rect.width && $0.height == rect.height
        }) {
            lines.append(
                "      snapped to \(element.role) \"\(element.label)\" at "
                    + "\(fmt(rect.x)),\(fmt(rect.y)) \(fmt(rect.width))x\(fmt(rect.height))")
            lines.append(
                "      rect = \(fmt(rect.x)),\(fmt(rect.y)) \(fmt(rect.width))x\(fmt(rect.height))"
                    + "        (source: accessibility)")
        } else {
            lines.append("      no element within 48pt")
            let clampedNote = wasClamped(asked: asked) ? ", clamped" : ""
            lines.append(
                "      rect = \(fmt(rect.x)),\(fmt(rect.y)) \(fmt(rect.width))x\(fmt(rect.height))"
                    + "        (source: model extents\(clampedNote))")
        }
        return lines.joined(separator: "\n")
    }

    /// Whether `CaptureFrame.screenRect` had to pull the rectangle back
    /// inside the capture — a mis-measured extent, not a mistaken position.
    ///
    /// Told apart by comparing against what the rectangle would have been
    /// unclamped, rather than reimplementing `screenRect`'s clamp bounds by
    /// hand: that copy would silently drift the day the real clamp changes,
    /// and mislabel a mark's reported source.
    private static func wasClamped(asked: Mark) -> Bool {
        guard let frame, let w = asked.width, let h = asked.height,
              frame.contains(x: asked.x, y: asked.y)
        else { return false }
        let (cornerX, cornerY) = frame.screenPoint(fromModel: asked.x, asked.y)
        let sw = w / frame.scale
        let sh = h / frame.scale
        // width/height as right-minus-left, not sw/sh directly: screenRect
        // hands back the same subtraction, and comparing against the raw
        // division reads as "clamped" off nothing but rounding.
        let left = cornerX, top = cornerY
        let unclamped = (x: left, y: top, width: (left + sw) - left, height: (top + sh) - top)
        let actual = frame.screenRect(fromModel: asked.x, asked.y, w, h)
        return actual.x != unclamped.x || actual.y != unclamped.y
            || actual.width != unclamped.width || actual.height != unclamped.height
    }

    private static func fmt(_ n: Double) -> String { String(Int(n.rounded())) }
}
