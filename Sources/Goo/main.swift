import AppKit
import SwiftUI
import AVFoundation
import GooCore

// Line-buffered for every harness, not just the one that got caught.
//
// The C library switches standard output from line buffering to block
// buffering the moment it is not a terminal, so piping a harness to `head` or
// `tee`, or redirecting it to a file, holds every line until the process
// exits. `--guidetest` was fixed in place after five silent minutes looked
// exactly like a hang; the other nine harnesses were left with the same fault
// and it costs the same time on each of them. This is the third way this
// project has found for output to exist and not arrive, after `print` on a
// Finder launch and `Logger.info` never reaching disk.
setvbuf(stdout, nil, _IOLBF, 0)

// `--selftest` exercises the model path from a terminal, with no microphone and
// no menu bar, so the plumbing can be checked independently of the hardware.
if let index = CommandLine.arguments.firstIndex(of: "--selftest") {
    let question = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1]
        : "In one sentence, what app am I looking at?"
    // Every other harness does this and this one did not, which held for as
    // long as its path happened to avoid CoreGraphics. It stopped holding, and
    // the failure is an assertion from inside CoreGraphics rather than
    // anything that names Goo: "CGS_REQUIRE_INIT", with no line of ours in it.
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    SelfTest.run(question: question)
}

// `--pointtest x y label` shows the overlay pointer on its own, so the visual
// half of the loop can be checked without speaking to the model.
if let index = CommandLine.arguments.firstIndex(of: "--pointtest") {
    let args = CommandLine.arguments
    let x = args.count > index + 1 ? Double(args[index + 1]) ?? 600 : 600
    let y = args.count > index + 2 ? Double(args[index + 2]) ?? 400 : 400
    let label = args.count > index + 3 ? args[index + 3] : "Here"

    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let overlay = OverlayController()
    DispatchQueue.main.async {
        overlay.point(at: Mark(x: x, y: y, label: label), duration: 5)
        print("pointer shown at \(Int(x)),\(Int(y)) — visible: \(overlay.isVisible)")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
        print("pointer hidden — visible: \(overlay.isVisible)")
        exit(overlay.isVisible ? 1 : 0)
    }
    application.run()
}

// `--hudtest` cycles the pointer companion through its three states so the
// motion can be checked without speaking.
// `--axtest [App]` prints what Goo can actually see of an application's
// controls. Worth having permanently: when Goo says it has nothing to point at,
// the question is always whether the model declined or the window really is
// unreadable, and only this answers it.
if let index = CommandLine.arguments.firstIndex(of: "--axtest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let wanted = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : nil

    if let wanted, let target = NSWorkspace.shared.runningApplications
        .first(where: { $0.localizedName == wanted }) {
        target.activate()
    } else if wanted != nil {
        print("\(wanted!) is not running")
        exit(1)
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        guard Permission.accessibility.isGranted else {
            print("no accessibility permission")
            exit(2)
        }
        let app = AXScanner.frontmostAppName
        // Twice, a beat apart. An application built out of web technology
        // serves a skeleton until it is asked for a real tree, and it builds
        // that tree after being asked — so one look says what the window used
        // to look like and cannot say whether asking worked. See
        // `AXScanner.askForTheRealTree`.
        let first = AXScanner.focusedWindowElements()
        Thread.sleep(forTimeInterval: 2.0)
        let elements = AXScanner.focusedWindowElements()
        let menus = AXScanner.menuElements()
        print("\(app) — \(AXScanner.focusedWindowTitle ?? "untitled")")
        if first.count != elements.count {
            print("first look: \(first.count) controls — the tree was still being built")
        }
        print("\(elements.count) controls Goo can point at, \(menus.count) menu entries")
        for menu in menus.prefix(12) {
            print("   menu \"\(menu.label)\"")
        }
        for element in elements.prefix(30) {
            let (cx, cy) = element.center
            print("   \(element.role.dropFirst(2)) \"\(element.label)\" at \(Int(cx)),\(Int(cy))")
        }
        exit(elements.isEmpty ? 1 : 0)
    }
    application.run()
}

// `--timetest [App]` breaks the wait before Goo speaks into its parts. The
// round trip to the model is most of it, but "most" is not a number, and the
// pieces Goo controls — enumerating windows, taking and encoding the picture,
// walking the accessibility tree — are only worth optimising once measured.
if let index = CommandLine.arguments.firstIndex(of: "--timetest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let wanted = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : nil
    if let wanted, let target = NSWorkspace.shared.runningApplications
        .first(where: { $0.localizedName == wanted }) {
        target.activate()
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        Task { @MainActor in
            func time(_ name: String, _ work: () -> Void) {
                let start = Date()
                work()
                print(String(format: "  %-26@ %.0f ms", name as NSString,
                             Date().timeIntervalSince(start) * 1000))
            }

            print("\(AXScanner.frontmostAppName):")
            time("accessibility walk") { _ = AXScanner.focusedWindowElements() }
            time("menu walk") { _ = AXScanner.menuElements() }
            time("window title") { _ = AXScanner.focusedWindowTitle }

            // What filing the picture costs, which used to sit between the
            // user finishing their sentence and the model being asked anything.
            if let sample = await ScreenCapturer.capture() {
                let start = Date()
                _ = Thumbnails.write(png: sample.image)
                print(String(format: "  %-26@ %.0f ms", "thumbnail write" as NSString,
                             Date().timeIntervalSince(start) * 1000))
            }

            for _ in 0..<3 {
                let start = Date()
                let shot = await ScreenCapturer.capture()
                let ms = Date().timeIntervalSince(start) * 1000
                print(String(format: "  %-26@ %.0f ms  %d KB", "screenshot" as NSString,
                             ms, (shot?.image.count ?? 0) / 1024))
            }
            exit(0)
        }
    }
    application.run()
}

// `--openaitest <base url> [model]` sends one turn to any endpoint speaking the
// OpenAI chat shape and prints what streams back. The point of the client is
// that it reaches a model running on the user's own machine, and that claim is
// worth nothing until something has actually answered through it.
if let index = CommandLine.arguments.firstIndex(of: "--openaitest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let base = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "localhost:11434"
    let model = CommandLine.arguments.count > index + 2
        ? CommandLine.arguments[index + 2] : "llava"

    guard let endpoint = OpenAIProtocol.endpoint(from: base) else {
        print("cannot read \(base) as an address")
        exit(1)
    }
    print("asking \(endpoint.absoluteString) for \(model)")

    let backend = OpenAIBackend(configuration: .init(
        endpoint: endpoint, model: model,
        systemPrompt: Prompt.talk(), apiKeyPath: nil))
    var spoken = ""
    backend.onEvent = { event in
        switch event {
        case .sessionStarted(let id): print("started: \(id)")
        case .textDelta(let text): spoken += text
        case .result(_, let isError, _, _):
            print("answer: \(spoken.isEmpty ? "(nothing)" : spoken)")
            exit(isError || spoken.isEmpty ? 1 : 0)
        default: break
        }
    }
    _ = backend.send(text: "Say the single word: ready.", screenshot: nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
        print("FAIL: nothing came back")
        exit(1)
    }
    application.run()
}

// `--prompttest [App]` prints exactly what Goo would send the model: the
// behaviour contract first, then what it would say about the screen. Most of
// Goo's behaviour is decided by these two, and until now there was no way to
// read either.
//
// It printed only the screen half until 2026-09-16, while the runbook described
// it as "the exact prompt the model gets". That is how Goo came to tell a user
// it could not spawn agents: the contract never mentioned them, and the one
// harness that would have shown it was not printing the contract.
if let index = CommandLine.arguments.firstIndex(of: "--prompttest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    print("===== BEHAVIOUR CONTRACT (system prompt) =====")
    print(Prompt.talk(length: Settings.shared.answerLength))
    print("\n===== WHAT IT WOULD SAY ABOUT THE SCREEN =====")
    let wanted = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : nil
    if let wanted, let target = NSWorkspace.shared.runningApplications
        .first(where: { $0.localizedName == wanted }) {
        target.activate()
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        Task { @MainActor in
            let capture = await ScreenCapturer.capture()
            let briefing = ScreenBriefing.build(
                appName: AXScanner.frontmostAppName,
                windowTitle: AXScanner.focusedWindowTitle,
                frame: capture?.frame,
                elements: AXScanner.focusedWindowElements(),
                menus: AXScanner.menuElements(),
                otherWindows: AXScanner.otherWindowTitles())
            var ledger = TaskLedger()
            ledger.begin(goal: "show me how to export this")
            ledger.record(spoken: "Open the File menu.", target: "File")
            print(Prompt.compose(
                context: briefing, transcript: "what do I do next",
                briefing: ledger.briefing))
            exit(0)
        }
    }
    application.run()
}

// `--presstest <App> "<label>"` presses one control and says whether it took.
// Clicking on somebody's behalf is the most consequential thing Goo does, and
// it should not be first exercised by a real user asking it to.
if let index = CommandLine.arguments.firstIndex(of: "--presstest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let app = CommandLine.arguments.count > index + 1 ? CommandLine.arguments[index + 1] : ""
    let label = CommandLine.arguments.count > index + 2 ? CommandLine.arguments[index + 2] : ""

    guard let target = NSWorkspace.shared.runningApplications
        .first(where: { $0.localizedName == app }) else {
        print("\(app) is not running")
        exit(1)
    }
    target.activate()

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        let pressed = AXScanner.press(labelled: label)
        print("\(app) — \"\(label)\": \(pressed ? "pressed" : "would not take a press")")
        exit(pressed ? 0 : 1)
    }
    application.run()
}

// `--backendtest` builds whichever backend the settings say and sends one turn
// through it. The choice of backend was the last part of the path nobody could
// look at without running the whole assistant and speaking to it.
if CommandLine.arguments.contains("--backendtest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)

    guard let cli = ClaudeCLI.resolve() else {
        print("Claude Code CLI not found")
        exit(1)
    }
    print("settings would use: \(Backends.description)")

    var spoken = ""
    let backend = Backends.make(cliPath: cli, onEvent: { event in
        switch event {
        case .sessionStarted(let id): print("started: \(id)")
        case .textDelta(let text): spoken += text
        case .result(_, let isError, _, _):
            print("answer: \(spoken.isEmpty ? "(nothing)" : spoken)")
            exit(isError || spoken.isEmpty ? 1 : 0)
        default: break
        }
    })
    _ = backend.start()
    _ = backend.send(text: "Say the single word: ready.", screenshot: nil)

    DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
        print("FAIL: nothing came back")
        exit(1)
    }
    application.run()
}

// `--statustest` builds the menu bar item that Macs without a notch get. Set
// GOO_NO_NOTCH=1 to exercise it on a Mac that has one, which is the only way
// this path can be checked here at all.
if CommandLine.arguments.contains("--statustest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)

    print("notch available: \(NotchPanelController.notchAvailable)")
    guard !NotchPanelController.notchAvailable else {
        print("this Mac has a notch — run again with GOO_NO_NOTCH=1")
        exit(1)
    }

    let item = NSStatusBar.system.statusItem(withLength: StatusMarkView.preferredWidth)
    guard let button = item.button else {
        print("FAIL: no status item button")
        exit(1)
    }
    let wave = StatusMarkView(frame: button.bounds.insetBy(dx: 0, dy: 4))
    wave.autoresizingMask = [.width, .height]
    button.addSubview(wave)

    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        wave.mode = .speaking
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        let visible = item.isVisible && button.window != nil
        print("status item shown: \(visible), width \(Int(button.bounds.width))")
        exit(visible ? 0 : 1)
    }
    application.run()
}

/// Draws the orb into a bitmap the way `OrbView` layers it, for the harnesses
/// below. The seat's halo and the soft shadow under the goo are drawn as the
/// view lays them — a `CALayer` shadow and a `CGContext` one are not the same
/// blur to the pixel, but close enough to judge legibility by. Colours are
/// the same system colours the view uses, resolved in `appearance`. The drops
/// are `OrbChoreography`'s rig through `GooShape`, the same two calls the view
/// makes, `elapsed` seconds into the form's state, shaded by `GooSurface.paint`
/// from the geometry the layers are laid out from.
///
/// `away`, if given, draws the pointing drop there, as `PointerDotView` does,
/// in points from `centre`; `awayVelocity`, in points a second, stretches it.
func sketchOrb(
    in context: CGContext, centre: CGPoint, geometry orb: OrbGeometry, magnify: CGFloat,
    form: OrbForm, tint: NSColor, elapsed: Double = 0, level: Double = 0.5,
    buds: [Double] = [], appearance: NSAppearance,
    access: OrbAccessibility = OrbAccessibility(), away: CGPoint? = nil,
    awayVelocity: CGVector = .zero
) {
    let form = access.adjusted(form)
    // Alpha after resolving, as in `OrbView.resolved`.
    func resolved(_ colour: NSColor, alpha: CGFloat? = nil) -> CGColor {
        var out = colour.cgColor
        appearance.performAsCurrentDrawingAppearance { out = colour.cgColor }
        guard let alpha else { return out }
        return out.copy(alpha: alpha) ?? out
    }
    // The same arithmetic as `OrbView.tick`, on a geometry scaled up so the
    // picture can be looked at closely without changing what it is of.
    let big = OrbGeometry(scale: .init(orb.scale.factor * magnify))
    // Opaque, as `OrbView` makes it: see `CGColor.flattened(over:)`. The
    // blend is resolved inside the appearance, as there.
    var body = OrbView.dropColour(form, tint: tint).cgColor
    appearance.performAsCurrentDrawingAppearance {
        body = OrbView.dropColour(form, tint: tint).cgColor
    }
    let dropFill = body.flattened(over: resolved(.windowBackgroundColor))
    context.saveGState()
    context.setAlpha(CGFloat(form.strength))
    context.beginTransparencyLayer(auxiliaryInfo: nil)

    let rig = OrbChoreography.rig(
        form.companion, moves: form.moves, elapsed: elapsed,
        level: form.moves || form.swells ? level : 0, buds: buds, pace: form.pace)
    let shape = rig.shape(
        scale: big.dropScale, centre: centre,
        wobble: OrbChoreography.wobbleAmount(form, level: level), time: elapsed)
    let path = shape.path
    // The shadow under the goo, from the drops' own outline; then the halo
    // round it, in the window background colour; then the drops.
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -big.shadowDrop), blur: big.shadowBlur,
        color: NSColor.black.withAlphaComponent(CGFloat(access.shadowOpacity)).cgColor)
    context.addPath(path)
    context.setFillColor(dropFill)
    context.fillPath()
    context.restoreGState()
    context.addPath(path)
    context.setStrokeColor(resolved(NSColor.windowBackgroundColor, alpha: access.haloOpacity))
    context.setLineJoin(.round)
    context.setLineWidth(big.haloWidth * CGFloat(access.haloScale(for: form)))
    context.strokePath()
    if let shades = GooShades(body: dropFill) {
        GooSurface.paint(shape, shades: shades, in: context)
    }

    if let away {
        let r = big.smallRadius
        let dot = CGRect(x: centre.x + away.x - r, y: centre.y + away.y - r,
                         width: r * 2, height: r * 2)
        // Stretched along its flight, about its centre, as the view's body is.
        context.saveGState()
        let speed = hypot(awayVelocity.dx, awayVelocity.dy)
        context.translateBy(x: dot.midX, y: dot.midY)
        context.concatenate(DropMotion.transform(
            angle: atan2(awayVelocity.dy, awayVelocity.dx),
            stretch: DropMotion.stretch(speed: Double(speed), moves: access.dropsMove)))
        context.translateBy(x: -dot.midX, y: -dot.midY)
        // The same halo and shadow as `PointerDotView`.
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -big.shadowDrop), blur: big.shadowBlur,
            color: NSColor.black.withAlphaComponent(CGFloat(access.shadowOpacity)).cgColor)
        context.setFillColor(resolved(.systemBlue))
        context.fillEllipse(in: dot)
        context.restoreGState()
        context.setStrokeColor(resolved(.windowBackgroundColor, alpha: access.haloOpacity))
        context.setLineWidth(big.haloWidth * CGFloat(access.haloScale(for: OrbForm())))
        context.strokeEllipse(in: dot)
        if let shades = GooShades(body: resolved(.systemBlue)) {
            GooSurface.paint(GooShape(drops: [.init(centre: CGPoint(x: dot.midX, y: dot.midY),
                                                    radius: r)]),
                             shades: shades, in: context)
        }
        context.restoreGState()
    }
    context.endTransparencyLayer()
    context.restoreGState()
}

func writePNG(_ image: NSImage, to out: String) -> Bool {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: out))) != nil
}

/// A characteristic moment of each state, for a still picture of it: a drop
/// bridging while listening, the swing in while thinking, two buds mid-flight
/// while speaking.
func stillMoment(of state: OrbState) -> (elapsed: Double, level: Double, buds: [Double]) {
    switch state {
    case .listening: return (1.05, 0.5, [])
    case .thinking: return (0.22, 0, [])
    case .speaking: return (0, 0.6, [0.14, 0.42, .infinity])
    default: return (0, 0, [])
    }
}

/// A made-up voice for the harnesses: a word every third of a second, as
/// `SpeechLevel.wordPulse` shapes it, and the buds that rise from it — the
/// same tracker the live orb runs, stepped at 120 Hz up to `time`.
func fakeSpeech(at time: Double) -> (level: Double, buds: [Double]) {
    var buds = SpeechBuds()
    let dt = 1.0 / 120
    var level = 0.0
    for step in 0...Int((time / dt).rounded()) {
        let now = Double(step) * dt
        level = Double(SpeechLevel.wordPulse(secondsSinceWord: now.truncatingRemainder(dividingBy: 0.32)))
        buds.observe(level: level)
        buds.advance(by: dt)
    }
    return (level, buds.ages)
}

/// A stand-in for busy content, for judging the orb's legibility on
/// something worse than a flat colour: saturated diagonal bands, with a blue
/// close to `systemBlue` among them, and blobs of colour over them. Drawn in
/// `rect` in a fixed pattern, so the same picture is under every state.
func drawBusyBackground(in context: CGContext, rect: CGRect) {
    context.saveGState()
    context.clip(to: rect)
    let bands: [NSColor] = [
        .systemBlue, NSColor(red: 0.95, green: 0.2, blue: 0.25, alpha: 1),
        NSColor(red: 1.0, green: 0.8, blue: 0.1, alpha: 1),
        NSColor(red: 0.15, green: 0.75, blue: 0.35, alpha: 1),
        NSColor(red: 0.55, green: 0.2, blue: 0.85, alpha: 1),
        NSColor(red: 0.05, green: 0.65, blue: 0.85, alpha: 1),
        NSColor(red: 1.0, green: 0.45, blue: 0.1, alpha: 1),
        NSColor(red: 0.9, green: 0.15, blue: 0.6, alpha: 1),
    ]
    let width: CGFloat = 34
    let count = Int((rect.width + rect.height) / width) + 2
    for i in 0..<count {
        context.setFillColor(bands[i % bands.count].cgColor)
        let x = rect.minX + CGFloat(i) * width - rect.height
        context.move(to: CGPoint(x: x, y: rect.minY))
        context.addLine(to: CGPoint(x: x + width, y: rect.minY))
        context.addLine(to: CGPoint(x: x + width + rect.height, y: rect.maxY))
        context.addLine(to: CGPoint(x: x + rect.height, y: rect.maxY))
        context.fillPath()
    }
    // Blobs and a few hard-edged bars over the top, so there is no calm patch.
    var seed: UInt64 = 7
    func next() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 33) / CGFloat(1 << 31)
    }
    for _ in 0..<Int(rect.width / 60) {
        let r = 12 + next() * 30
        let at = CGPoint(x: rect.minX + next() * rect.width, y: rect.minY + next() * rect.height)
        context.setFillColor(bands[Int(next() * 7.99)].withAlphaComponent(0.9).cgColor)
        context.fillEllipse(in: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
    }
    context.restoreGState()
}

/// A photo-like background: a sunset sky into dark water, with a bright sun
/// and soft blobs of colour, so the orb crosses smooth gradients that run from
/// near white to near black.
func drawPhotoBackground(in context: CGContext, rect: CGRect) {
    context.saveGState()
    context.clip(to: rect)
    let space = CGColorSpaceCreateDeviceRGB()
    let sky = CGGradient(colorsSpace: space, colors: [
        NSColor(red: 0.04, green: 0.08, blue: 0.2, alpha: 1).cgColor,
        NSColor(red: 0.2, green: 0.35, blue: 0.7, alpha: 1).cgColor,
        NSColor(red: 0.98, green: 0.55, blue: 0.3, alpha: 1).cgColor,
        NSColor(red: 1.0, green: 0.92, blue: 0.75, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 0.4, 0.75, 1])!
    context.drawLinearGradient(sky, start: CGPoint(x: 0, y: rect.minY),
                               end: CGPoint(x: 0, y: rect.maxY), options: [])
    let sun = CGGradient(colorsSpace: space, colors: [
        NSColor(white: 1, alpha: 1).cgColor, NSColor(white: 1, alpha: 0).cgColor,
    ] as CFArray, locations: [0, 1])!
    for fraction in [0.13, 0.5, 0.87] as [CGFloat] {
        context.drawRadialGradient(
            sun, startCenter: CGPoint(x: rect.minX + rect.width * fraction, y: rect.midY),
            startRadius: 0, endCenter: CGPoint(x: rect.minX + rect.width * fraction, y: rect.midY),
            endRadius: rect.height * 0.5, options: [])
    }
    let dusk = CGGradient(colorsSpace: space, colors: [
        NSColor(red: 0.02, green: 0.05, blue: 0.1, alpha: 0).cgColor,
        NSColor(red: 0.02, green: 0.05, blue: 0.1, alpha: 0.9).cgColor,
    ] as CFArray, locations: [0, 1])!
    for fraction in [0.0, 0.33, 0.66, 1.0] as [CGFloat] {
        context.drawLinearGradient(
            dusk, start: CGPoint(x: rect.minX + rect.width * fraction, y: rect.midY),
            end: CGPoint(x: rect.minX + rect.width * (fraction + 0.17), y: rect.midY),
            options: [])
    }
    context.restoreGState()
}

// `--orbsnap <file> [contrast] [solid] [reduce]` draws every state of the
// orb on white, mid-grey, black, busy colour and a photo-like gradient — with Increase Contrast, Reduce
// Transparency or Reduce Motion on if asked — so how it reads on real content
// can be looked at rather than reasoned about. The same geometry, forms
// and drops the view uses: this harness used to carry its own list of strand
// radii and its own wave depth, and photographed an orb the app had stopped
// drawing.
if let index = CommandLine.arguments.firstIndex(of: "--orbsnap") {
    let out = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/orb.png"
    let options = CommandLine.arguments.dropFirst(index + 1)
    let access = OrbAccessibility(reduceMotion: options.contains("reduce"),
                                  increaseContrast: options.contains("contrast"),
                                  reduceTransparency: options.contains("solid"))

    let orb = OrbGeometry(scale: Settings.shared.orbScale)
    let magnify: CGFloat = 4
    let tile = orb.windowSize.width * magnify
    let states = OrbState.allCases
    enum Backdrop { case flat(NSColor), busy, photo }
    let backgrounds: [Backdrop] = [
        .flat(.white), .flat(NSColor(white: 0.5, alpha: 1)), .flat(.black), .busy, .photo]
    // The halo follows the system appearance, so each background is drawn
    // twice: once as a Mac in Light Mode sees it, once in Dark Mode.
    let appearances = [NSAppearance(named: .aqua)!, NSAppearance(named: .darkAqua)!]
    let rows = backgrounds.count * appearances.count
    let size = NSSize(width: tile * CGFloat(states.count), height: tile * CGFloat(rows))
    let image = NSImage(size: size)
    image.lockFocus()
    let context = NSGraphicsContext.current!.cgContext
    for (a, appearance) in appearances.enumerated() {
        for (b, background) in backgrounds.enumerated() {
            let row = a * backgrounds.count + b
            let strip = CGRect(x: 0, y: CGFloat(row) * tile, width: size.width, height: tile)
            switch background {
            case .flat(let colour):
                colour.setFill()
                strip.fill()
            case .busy: drawBusyBackground(in: context, rect: strip)
            case .photo: drawPhotoBackground(in: context, rect: strip)
            }
            for (column, state) in states.enumerated() {
                let centre = CGPoint(x: tile * (CGFloat(column) + 0.5),
                                     y: tile * (CGFloat(row) + 0.5))
                let moment = stillMoment(of: state)
                sketchOrb(in: context, centre: centre, geometry: orb, magnify: magnify,
                          form: .of(state), tint: .controlAccentColor, elapsed: moment.elapsed,
                          level: moment.level, buds: moment.buds,
                          appearance: appearance, access: access)
            }
        }
    }
    image.unlockFocus()
    guard writePNG(image, to: out) else {
        print("could not render")
        exit(1)
    }
    print("wrote \(out): " + states.map { "\($0)" }.joined(separator: " ")
          + " on white, grey, black, busy colour and a photo gradient in light and dark at orb scale \(orb.scale.factor)"
          + (access.reduceMotion ? ", Reduce Motion" : "")
          + (access.increaseContrast ? ", Increase Contrast" : "")
          + (access.reduceTransparency ? ", Reduce Transparency" : ""))
    exit(0)
}

// `--orbfilm <file>` draws the orb's motion as a contact sheet: a row for each
// of listening, thinking, speaking, pointing, following and resting, ten frames
// across 1.2 seconds, magnified four times, on white in Light Mode and on dark
// in Dark Mode; and under each, the six states held still, as Reduce Motion
// draws them. It calls `sketchOrb`, which makes the same two calls the live view
// does — `OrbChoreography.rig` and `GooShape.path` — with a made-up voice
// (`fakeSpeech`) where a level is needed, so what is looked at here is the
// motion the app draws, without a screen to run it on.
if let index = CommandLine.arguments.firstIndex(of: "--orbfilm") {
    let out = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/orb-film.png"

    let orb = OrbGeometry(scale: Settings.shared.orbScale)
    let magnify: CGFloat = 4
    let tile = orb.windowSize.width * magnify
    let frames = 10
    let seconds = 1.2
    let states: [OrbState] = [.listening, .thinking, .speaking, .pointing, .following, .resting]
    let labelWidth: CGFloat = 130
    let rowsPerSheet = states.count + 1
    let sheets: [(NSColor, NSAppearance)] = [
        (.white, NSAppearance(named: .aqua)!),
        (NSColor(white: 0.11, alpha: 1), NSAppearance(named: .darkAqua)!),
    ]
    let size = NSSize(width: labelWidth + tile * CGFloat(frames),
                      height: tile * CGFloat(rowsPerSheet * sheets.count))
    let image = NSImage(size: size)
    image.lockFocus()
    let context = NSGraphicsContext.current!.cgContext
    for (s, sheet) in sheets.enumerated() {
        let (background, appearance) = sheet
        let top = size.height - CGFloat(s * rowsPerSheet) * tile
        background.setFill()
        NSRect(x: 0, y: top - CGFloat(rowsPerSheet) * tile, width: size.width,
               height: CGFloat(rowsPerSheet) * tile).fill()
        let ink: NSColor = s == 0 ? NSColor(white: 0.35, alpha: 1) : NSColor(white: 0.7, alpha: 1)
        func label(_ text: String, row: Int) {
            (text as NSString).draw(
                at: CGPoint(x: 14, y: top - (CGFloat(row) + 0.5) * tile - 8),
                withAttributes: [.foregroundColor: ink,
                                 .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)])
        }

        for (row, state) in states.enumerated() {
            label("\(state)", row: row)
            for frame in 0..<frames {
                let time = Double(frame) / Double(frames - 1) * seconds
                let centre = CGPoint(x: labelWidth + tile * (CGFloat(frame) + 0.5),
                                     y: top - (CGFloat(row) + 0.5) * tile)
                var level = 0.0
                var buds: [Double] = []
                switch state {
                case .listening: level = 0.5 + 0.35 * sin(time * 6)
                case .speaking: (level, buds) = fakeSpeech(at: time)
                default: break
                }
                // The pointing drop leaves the big one and settles on its
                // target, up and to the right, as `PointerDotView` flies.
                var away: CGPoint?
                var awayVelocity = CGVector.zero
                if state == .pointing {
                    let home = orb.homeSmallCentre(centre: .zero)
                    let flight = CGFloat(OrbChoreography.settle(time / 0.9))
                    let target = CGPoint(x: tile * 0.36, y: tile * 0.36)
                    away = CGPoint(x: home.x * magnify + (target.x - home.x * magnify) * flight,
                                   y: home.y * magnify + (target.y - home.y * magnify) * flight)
                    // The real flight crosses a screen, not this little tile:
                    // points a second at the pace the frames step, scaled up
                    // to what the dot does over a few hundred points.
                    let ahead = CGFloat(OrbChoreography.settle((time + 0.01) / 0.9))
                    let rate = (ahead - flight) / 0.01
                    awayVelocity = CGVector(dx: (target.x - home.x * magnify) / magnify * 12 * rate,
                                            dy: (target.y - home.y * magnify) / magnify * 12 * rate)
                }
                sketchOrb(in: context, centre: centre, geometry: orb, magnify: magnify,
                          form: .of(state), tint: .controlAccentColor, elapsed: time, level: level,
                          buds: buds, appearance: appearance, away: away,
                          awayVelocity: awayVelocity)
            }
        }
        label("Reduce", row: states.count)
        for (column, state) in states.enumerated() {
            let centre = CGPoint(x: labelWidth + tile * (CGFloat(column) + 0.5),
                                 y: top - (CGFloat(states.count) + 0.5) * tile)
            let moment = stillMoment(of: state)
            sketchOrb(in: context, centre: centre, geometry: orb, magnify: magnify,
                      form: .of(state), tint: .controlAccentColor, elapsed: moment.elapsed,
                      level: moment.level, buds: moment.buds, appearance: appearance,
                      access: OrbAccessibility(reduceMotion: true),
                      away: state == .pointing
                          ? CGPoint(x: tile * 0.36, y: tile * 0.36) : nil)
            (String(describing: state) as NSString).draw(
                at: CGPoint(x: centre.x - tile * 0.4, y: centre.y - tile * 0.46),
                withAttributes: [.foregroundColor: ink,
                                 .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)])
        }
    }
    image.unlockFocus()
    guard writePNG(image, to: out) else {
        print("could not render")
        exit(1)
    }
    print("wrote \(out): " + states.map { "\($0)" }.joined(separator: " ")
          + ", \(frames) frames over \(seconds)s, light and dark, with a Reduce Motion row"
          + " at orb scale \(orb.scale.factor)")
    exit(0)
}

// `--orbactual <file>` draws every state at the pixel size it is really shown
// at — one pixel to the point, and two — on white, grey, black and busy colour,
// for the default orb size and the full one, because the texture has to read
// at the size the user sees it and not only magnified. A second file,
// `<file>-zoom.png`, is the same picture with every pixel enlarged three times
// unsmoothed, for looking at what is in them.
if let index = CommandLine.arguments.firstIndex(of: "--orbactual") {
    let out = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/orb-actual.png"
    let states = OrbState.allCases
    let blocks: [(scale: CGFloat, pixels: CGFloat)] = [(0.6, 1), (0.6, 2), (1.0, 1), (1.0, 2)]
    let light = NSAppearance(named: .aqua)!, dark = NSAppearance(named: .darkAqua)!
    enum Backdrop { case flat(NSColor), busy }
    let backgrounds: [(Backdrop, NSAppearance)] = [
        (.flat(.white), light), (.flat(NSColor(white: 0.5, alpha: 1)), light),
        (.flat(.black), dark), (.busy, light)]
    let tileFor = { (b: (scale: CGFloat, pixels: CGFloat)) in
        (OrbGeometry(scale: .init(b.scale)).windowSize.width * b.pixels).rounded(.up) }
    let width = Int(tileFor(blocks[3]) * CGFloat(states.count))
    let height = Int(blocks.reduce(0) { $0 + tileFor($1) * CGFloat(backgrounds.count) })
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    NSColor(white: 0.93, alpha: 1).setFill()
    context.setFillColor(NSColor(white: 0.93, alpha: 1).cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var top = CGFloat(height)
    for block in blocks {
        let orb = OrbGeometry(scale: .init(block.scale))
        let tile = tileFor(block)
        for (background, appearance) in backgrounds {
            top -= tile
            let strip = CGRect(x: 0, y: top, width: tile * CGFloat(states.count), height: tile)
            switch background {
            case .flat(let colour):
                context.setFillColor(colour.cgColor)
                context.fill(strip)
            case .busy: drawBusyBackground(in: context, rect: strip)
            }
            for (column, state) in states.enumerated() {
                context.saveGState()
                // Points to pixels: the drawing is in points, one or two pixels each.
                let centre = CGPoint(x: tile * (CGFloat(column) + 0.5), y: top + tile / 2)
                let moment = stillMoment(of: state)
                context.translateBy(x: centre.x, y: centre.y)
                context.scaleBy(x: block.pixels, y: block.pixels)
                sketchOrb(in: context, centre: .zero, geometry: orb, magnify: 1,
                          form: .of(state), tint: .controlAccentColor, elapsed: moment.elapsed,
                          level: moment.level, buds: moment.buds, appearance: appearance,
                          away: state == .pointing ? CGPoint(x: 9, y: 9) : nil)
                context.restoreGState()
            }
        }
    }
    guard let image = context.makeImage() else { exit(1) }
    func write(_ image: CGImage, _ path: String) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
    // Every pixel three times over, unsmoothed.
    let zoom = 3
    guard let big = CGContext(
        data: nil, width: width * zoom, height: height * zoom, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    big.interpolationQuality = .none
    big.draw(image, in: CGRect(x: 0, y: 0, width: width * zoom, height: height * zoom))
    let zoomPath = out.hasSuffix(".png") ? String(out.dropLast(4)) + "-zoom.png" : out + "-zoom.png"
    guard write(image, out), let zoomed = big.makeImage(), write(zoomed, zoomPath) else {
        print("could not render")
        exit(1)
    }
    print("wrote \(out) and \(zoomPath): \(width)x\(height) px")
    exit(0)
}

// `--orbsizes <file>` draws the candidate sizes at their true proportions,
// each inside the window it would occupy, so how much of the screen an orb
// takes can be looked at rather than argued about from a number.
if let index = CommandLine.arguments.firstIndex(of: "--orbsizes") {
    let out = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/orb-sizes.png"
    let candidates: [CGFloat] = [1.0, 0.8, 0.6, 0.4]

    // Two, because the picture is looked at on a retina display and the point
    // of it is a comparison of sizes, which a magnified render would destroy.
    let magnify: CGFloat = 2
    let tile = OrbGeometry(scale: .full).windowSize.width * magnify * 1.6
    let caption: CGFloat = 26
    let size = NSSize(width: tile * CGFloat(candidates.count), height: tile * 2 + caption)
    let image = NSImage(size: size)
    image.lockFocus()
    NSColor(calibratedWhite: 0.09, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    NSColor.white.setFill()
    NSRect(x: 0, y: caption + tile, width: size.width, height: tile).fill()

    let context = NSGraphicsContext.current!.cgContext
    for (column, factor) in candidates.enumerated() {
        let orb = OrbGeometry(scale: .init(factor))
        for row in 0..<2 {
            let centre = CGPoint(x: tile * (CGFloat(column) + 0.5),
                                 y: caption + tile * (CGFloat(row) + 0.5))
            // The window it would occupy, which is the real estate being judged.
            let window = CGRect(
                x: centre.x - orb.windowSize.width * magnify / 2,
                y: centre.y - orb.windowSize.height * magnify / 2,
                width: orb.windowSize.width * magnify,
                height: orb.windowSize.height * magnify)
            context.setStrokeColor(NSColor(calibratedWhite: 0.5, alpha: 0.6).cgColor)
            context.setLineWidth(1)
            context.stroke(window)
            let state: OrbState = row == 0 ? .following : .listening
            let moment = stillMoment(of: state)
            sketchOrb(in: context, centre: centre, geometry: orb, magnify: magnify,
                      form: .of(state), tint: .controlAccentColor, elapsed: moment.elapsed,
                      level: moment.level, appearance: NSApplication.shared.effectiveAppearance)
        }

        let label = String(format: "%.2f× — %.0fpt window", factor, orb.windowSize.width)
        (label as NSString).draw(
            at: CGPoint(x: tile * CGFloat(column) + 12, y: 6),
            withAttributes: [
                .foregroundColor: NSColor(calibratedWhite: 0.68, alpha: 1),
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            ])
    }

    image.unlockFocus()
    guard writePNG(image, to: out) else {
        print("could not render")
        exit(1)
    }
    print("wrote \(out): " + candidates.map { String(format: "%.2f", $0) }.joined(separator: " "))
    exit(0)
}


if CommandLine.arguments.contains("--hudtest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let hud = CursorHUD()
    let steps: [CursorHUD.Mode] = [.resting, .following, .listening, .thinking, .speaking]
    for (index, step) in steps.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 1.5) {
            hud.show(step)
            print("\(step) — visible: \(hud.isVisible)")
            // Drive the waves as a voice would, so the level path is exercised
            // rather than only the resting shape.
            if step == .listening {
                var beat = 0
                let timer = Timer(timeInterval: 0.05, repeats: true) { timer in
                    beat += 1
                    hud.setLevel(Float(abs(sin(Double(beat) / 6))))
                    if beat > 26 { timer.invalidate() }
                }
                RunLoop.main.add(timer, forMode: .common)
            }
        }
    }

    // The flight is the part with moving parts: a spring, a one-shot landing
    // ripple, and a mode that has to be handed back when the hold expires.
    let flightAt = Double(steps.count) * 1.5
    DispatchQueue.main.asyncAfter(deadline: .now() + flightAt) {
        let screen = NSScreen.main?.frame ?? .zero
        hud.point(at: CGPoint(x: screen.midX, y: screen.midY), hold: 1.2)
        print("pointing — visible: \(hud.isVisible)")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + flightAt + 2.0) {
        print("after the hold — visible: \(hud.isVisible)")
        hud.hide()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            print("hidden — visible: \(hud.isVisible)")
            exit(hud.isVisible ? 1 : 0)
        }
    }
    application.run()
}

// `--dashboardtest` renders the dashboard on its own, to check the window
// builds without going through the menu bar.
if CommandLine.arguments.contains("--dashboardtest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.regular)
    let model = DashboardModel()
    model.stateText = "Ready"
    model.permissions = Permission.allCases.map { ($0.title, $0.isGranted) }
    let controller = DashboardWindowController(model: model)
    DispatchQueue.main.async {
        controller.show()
        print("dashboard shown — voices: \(model.availableVoices.count), natural: \(model.hasNaturalVoice)")
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
        print("dashboard survived 4s")
        exit(0)
    }
    application.run()
}

// `--picturerule [transcript.json]` replays the screenshot rule over every turn
// on record and prints where it and the transcript disagree. The question it
// answers — is the rule too timid — has twice been answered by replaying the
// predicate by hand, and twice the number went into a note as an observation.
if let index = CommandLine.arguments.firstIndex(of: "--picturerule") {
    let rest = Array(CommandLine.arguments.dropFirst(index + 1))
        .filter { !$0.hasPrefix("--") }
    let sentences = rest.filter { !$0.hasSuffix(".json") }
    if sentences.isEmpty {
        PictureRuleTest.run(path: rest.first)
    } else {
        // Sentences rather than a transcript: the same rule, asked directly,
        // which is what tuning it against the turns it gets wrong needs.
        PictureRuleTest.judge(sentences)
    }
}


// `--welcomeshot <folder>` draws each page of setup, in the states that
// matter, into PNGs, from the view's own bitmap. No Screen Recording.
if let index = CommandLine.arguments.firstIndex(of: "--welcomeshot") {
    let folder = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/welcome"
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    try? FileManager.default.createDirectory(
        atPath: folder, withIntermediateDirectories: true)

    func shoot(_ name: String, page: SetupPage, granted: Bool = true, neural: Bool = false,
               mac: Bool = false, signIn: ClaudeSignIn = .signedIn(email: "you@example.com", plan: "Max"),
               restart: Bool = false, tried: Bool = false) {
        let model = WelcomeModel()
        model.polls = false
        model.rows = Permission.allCases.map {
            WelcomeModel.Row(id: $0.rawValue, title: $0.title, reason: $0.reason,
                             granted: granted || $0 == .microphone)
        }
        model.claudePath = "/usr/local/bin/claude"
        model.signIn = signIn
        model.claudeReady = signIn != .signedOut
        model.neuralInstalled = neural
        model.hasNaturalVoice = mac
        model.restartNeeded = restart
        model.tried = tried
        model.page = page
        let host = NSHostingView(rootView: WelcomeView(model: model))
        host.frame = NSRect(x: 0, y: 0, width: 520, height: 480)
        let window = NSWindow(
            contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .windowBackgroundColor
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        else { return print("    nothing drawn for \(name)") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
        print("    \(folder)/\(name).png")
    }

    shoot("1-welcome", page: .welcome)
    shoot("2-hear-asking", page: .hear, granted: false)
    shoot("3-see-asking", page: .see, granted: false)
    shoot("4-restart", page: .restart, restart: true)
    shoot("5-claude-signed-out", page: .claude, signIn: .signedOut)
    shoot("5-claude-ready", page: .claude)
    shoot("6-voice-none", page: .voice)
    shoot("6-voice-neural", page: .voice, neural: true)
    shoot("7-try-it", page: .tryIt)
    shoot("7-try-it-done", page: .tryIt, tried: true)
    exit(0)
}


// `--which` says which binary this is: installed or built here, its version,
// and when it was built. One line, so a tester's report can carry it.
if CommandLine.arguments.contains("--which") {
    print(BuildIdentity.current())
    exit(0)
}

// `--mictest` says which microphone Goo would record from, and why.
//
// It opens nothing. Opening the microphone is the act that moves the volume on
// a Bluetooth headset — the device leaves A2DP for its hands-free profile —
// so a harness that had to open one to report on this would cause the thing it
// reports. Run it with a headset connected, then again with the input set to
// the built-in microphone in Sound settings, and the two answers are the
// check.
if CommandLine.arguments.contains("--mictest") {
    print(AudioRoute.describeMicrophone())
    exit(0)
}

// `--dashboardshot <folder>` photographs the two panels that have only ever
// been checked underneath: the turn line saying what went up with a turn, and
// the lines saying what Goo keeps on disk.
//
// `--dashboardtest` opens the window with an empty model, so it has always
// photographed the "nothing heard yet" hint and never a turn. The verdicts in
// `TurnSummary.picture` are six, two of them the ones worth reading, and a
// unit test can assert the wording without anyone ever seeing how it sits in
// a row. These fixtures are written to put all four reachable verdicts on the
// screen at once.
if let index = CommandLine.arguments.firstIndex(of: "--dashboardshot") {
    let folder = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/dashboard"
    let application = NSApplication.shared
    application.setActivationPolicy(.regular)
    Diagnostics.installExceptionHandler()
    try? FileManager.default.createDirectory(
        atPath: folder, withIntermediateDirectories: true)

    let conversation = UUID()
    let earlier = UUID()
    func turn(
        _ heard: String, _ answer: String, minutesAgo: Double,
        conversation: UUID, sent: Bool?, wanted: Bool?,
        elements: Int?, menus: Int?, listed: Bool?,
        usage: TurnCost? = nil, firstToken: Double? = nil, points: [Mark] = []
    ) -> Turn {
        var made = Turn(
            conversationID: conversation,
            askedAt: Date().addingTimeInterval(-minutesAgo * 60),
            heard: heard, answer: answer,
            appName: "Final Cut Pro", windowTitle: "Holiday cut — Timeline",
            firstTokenSeconds: firstToken, points: points,
            usage: usage, elementCount: elements, menuCount: menus,
            screenshotSent: sent)
        made.screenshotWanted = wanted
        made.menusListed = listed
        return made
    }

    let model = DashboardModel()
    model.stateText = "Ready"
    model.sessionRunning = true
    model.sessionID = "b7c1f0de-5a44-4f21-9a0c-2e6b8f1d3a90"
    model.medianFirstToken = 1.08
    model.controlsOffered = 34
    model.menusOffered = 12
    model.conversationTurns = 4
    model.following = true
    model.taskGoal = "export this timeline as a 1080p file"
    model.taskSteps = ["Open the File menu", "Choose Export"]
    model.permissions = Permission.allCases.map { ($0.title, $0.isGranted) }

    let turns: [Turn] = [
        // The ordinary turn: the rule asked for a picture and one went.
        turn("walk me through exporting this", "Open the File menu.",
             minutesAgo: 1, conversation: conversation,
             sent: true, wanted: true, elements: 34, menus: 12, listed: true,
             usage: TurnCost(input: 12, output: 96, cacheCreation: 2_412,
                             cacheRead: 1_853, ttftMilliseconds: 1_631),
             firstToken: 1.08,
             points: [Mark(x: 120, y: 44, width: 96, height: 22, shape: .box,
                           label: "File menu")]),
        // The rule said no and a guard took one anyway — mid-walkthrough,
        // where anything said is about the screen by definition.
        turn("next", "Choose Export from the menu.",
             minutesAgo: 2, conversation: conversation,
             sent: true, wanted: false, elements: 41, menus: 12, listed: false,
             usage: TurnCost(input: 9, output: 64, cacheCreation: 2_390,
                             cacheRead: 4_102),
             firstToken: 0.94),
        // Withheld by the rule: the first turn in the project's history that
        // could say this, and the row nobody has looked at.
        turn("what time is it in Berlin", "Ten past seven in the evening.",
             minutesAgo: 6, conversation: conversation,
             sent: false, wanted: false, elements: 0, menus: 0, listed: nil,
             usage: TurnCost(input: 8, output: 21, cacheCreation: 2_204,
                             cacheRead: 6_301),
             firstToken: 1.31),
        // The rule asked and nothing arrived: screen recording off, or the
        // capture failed, and the answer was composed blind.
        turn("what is on my screen", "I could not see the screen just then.",
             minutesAgo: 9, conversation: earlier,
             sent: false, wanted: true, elements: 1, menus: 0, listed: nil,
             firstToken: 2.02),
    ]
    model.turns = turns
    model.conversations = [
        (id: conversation, turns: Array(turns.prefix(3))),
        (id: earlier, turns: [turns[3]]),
    ]

    // Drawn out of the window rather than photographed off the screen.
    // `screencapture` needs Screen Recording, which a debug binary run from a
    // terminal does not have and which is exactly the permission this harness
    // should not need to look at Goo's own view.
    func shoot(_ name: String, _ view: NSView?) {
        guard let view, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else {
            print("    no view to draw")
            return
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            print("    could not encode \(name)")
            return
        }
        let path = "\(folder)/\(name).png"
        try? data.write(to: URL(fileURLWithPath: path))
        print("    \(path) — \(Int(view.bounds.width))x\(Int(view.bounds.height))")
    }

    // Two windows rather than one clicked twice: the section is SwiftUI state
    // and a harness has no way to press a sidebar row.
    // A run that was refused a tool and finished the job anyway, which is a
    // green dot and not a clean run, and the row had no way of saying so.
    model.agentRuns = [
        AgentRecord(
            task: "rank my repositories by relevance to this market",
            folder: "/Users/someone", startedAt: Date().addingTimeInterval(-48),
            finishedAt: Date(), output: "It couldn't get permission for Bash …",
            failed: false, ending: "blocked, carried on"),
        AgentRecord(
            task: "update my Claude Code setup", folder: "/Users/someone/Developer",
            startedAt: Date().addingTimeInterval(-900), finishedAt: nil,
            output: "", failed: false, activity: "Bash · brew upgrade"),
    ]

    let conversationPanel = DashboardWindowController(model: model)
    let agentPanel = DashboardWindowController(model: model, startingAt: .agents)
    // The retention lines moved with the rest of the settings: Settings ▸
    // Privacy, in the window's sidebar.
    let healthPanel = DashboardWindowController(model: model, startingAt: .privacy)

    DispatchQueue.main.async {
        conversationPanel.show()
        print("conversation panel — \(model.turns.count) turns:")
        for made in turns { print("    \(TurnSummary.line(for: made))") }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
        shoot("conversation", conversationPanel.view)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
        agentPanel.show()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
        shoot("agents", agentPanel.view)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
        healthPanel.show()
        print("privacy pane — what is kept, read off \(Thumbnails.directory.path)")
    }
    // The retention line counts the folder when the panel appears, so the
    // shot waits for the count rather than photographing "Counting…".
    DispatchQueue.main.asyncAfter(deadline: .now() + 4.4) {
        shoot("health", healthPanel.view)
        exit(0)
    }
    application.run()
}

// `--cursortest x y` glides the real pointer to a screen coordinate.
if let index = CommandLine.arguments.firstIndex(of: "--cursortest") {
    let args = CommandLine.arguments
    let x = args.count > index + 1 ? Double(args[index + 1]) ?? 600 : 600
    let y = args.count > index + 2 ? Double(args[index + 2]) ?? 400 : 400

    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    let pilot = CursorPilot()
    let overlay = OverlayController()
    let hud = CursorHUD()
    DispatchQueue.main.async {
        hud.show(.speaking)
        overlay.point(at: Mark(x: x, y: y, label: "Save button"), duration: 5)
        hud.point(at: CGPoint(x: x, y: y), hold: 5)
        pilot.glide(to: CGPoint(x: x, y: y)) {
            let landed = ScreenGeometry.pointer
            let off = hypot(landed.x - x, landed.y - y)
            print(String(format: "asked %.0f,%.0f — landed %.0f,%.0f — off by %.1fpx",
                         x, y, landed.x, landed.y, off))
            exit(off < 3 ? 0 : 1)
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
        print("FAIL: pointer never arrived")
        exit(1)
    }
    application.run()
}

// `--voicetest` speaks the same lines flat and then shaped, so the contour can
// be judged by ear rather than by argument.
if CommandLine.arguments.contains("--voicetest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)

    let lines = [
        "Yeah, that's the one — top left, just under the menu bar.",
        "You can change that in settings, but you'll have to restart it first.",
        "Where did you want that saved?",
        "Is that the button you were looking for?",
        "Just hit Cmd+Shift+4 and drag over the bit you want.",
        "Check the name, the size, and the date before you send it.",
    ]
    let synthesizer = AVSpeechSynthesizer()
    let voice = VoiceCatalog.preferred()
    var shapedIndex = 0
    print("voice: \(voice?.name ?? "none")")

    func flat(_ text: String) {
        let u = AVSpeechUtterance(string: SpeechText.normalize(text))
        u.voice = voice
        u.rate = 0.47
        u.postUtteranceDelay = 0.25
        synthesizer.speak(u)
    }
    func shaped(_ text: String) {
        for (index, chunk) in Prosody.chunks(
            for: SpeechText.normalize(text), sentenceIndex: shapedIndex).enumerated() {
            _ = index
            let u = AVSpeechUtterance(string: chunk.text)
            u.voice = voice
            u.rate = 0.47 + chunk.rateOffset
            u.pitchMultiplier = chunk.pitch
            u.postUtteranceDelay = chunk.pauseAfter
            u.volume = chunk.volume
            synthesizer.speak(u)
        }
        shapedIndex += 1
    }

    print("— BEFORE: flat —")
    lines.forEach(flat)
    let gap = AVSpeechUtterance(string: "Now with shaping.")
    gap.voice = voice
    gap.rate = 0.47
    gap.preUtteranceDelay = 0.7
    gap.postUtteranceDelay = 0.7
    synthesizer.speak(gap)
    print("— AFTER: shaped —")
    lines.forEach(shaped)

    DispatchQueue.main.async {
        while synthesizer.isSpeaking {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        exit(0)
    }
    application.run()
}

// `--neuraltest` speaks through the local neural model, if it is installed.
if CommandLine.arguments.contains("--neuraltest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)

    guard let engine = KokoroVoice(voiceName: Settings.shared.neuralVoice) else {
        print("not installed — run Scripts/install-tts.sh")
        exit(1)
    }
    let lines = [
        "Yeah, that's the one — top left, just under the menu bar.",
        "You can change that in settings, but you'll have to restart it first.",
        "Where did you want that saved?",
        "Just hit Cmd+Shift+4 and drag over the bit you want.",
    ]
    let started = Date()
    var heardFirst: Date?
    engine.onFinishedAll = {
        print(String(format: "first audio after %.2fs, finished after %.2fs",
                     heardFirst?.timeIntervalSince(started) ?? -1,
                     Date().timeIntervalSince(started)))
        engine.shutdown()
        exit(0)
    }
    DispatchQueue.main.async {
        print("voice: \(Settings.shared.neuralVoice)")
        for line in lines { engine.speak(line) }
    }
    // Note when audio actually starts, to show what pipelining bought.
    DispatchQueue.global().async {
        while heardFirst == nil {
            if engine.isSpeaking, engine.hasStartedPlaying { heardFirst = Date() }
            usleep(20_000)
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
        print("FAIL: timed out")
        exit(1)
    }
    application.run()
}

// `--guidetest "question"` runs the guided loop: ask once, then follow the
// screen without being prompted again.
if let index = CommandLine.arguments.firstIndex(of: "--guidetest") {
    let question = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1]
        : "walk me through changing my desktop wallpaper"
    NSApplication.shared.setActivationPolicy(.accessory)
    GuideTest.run(question: question)
}

// `--watchtest` reports what the screen watcher notices, and which signal saw
// it. Run it, then type into a field, scroll, tick a checkbox, or switch apps.
if CommandLine.arguments.contains("--watchtest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)

    let watcher = UIWatcher()
    var count = 0
    func arm() {
        watcher.onChange = {
            count += 1
            print("  [\(count)] noticed a change via: \(watcher.lastReason)")
            arm()
        }
        watcher.start()
    }
    DispatchQueue.main.async {
        print("watching. Try: typing in a field, scrolling, ticking a checkbox,")
        print("switching apps, or playing a video. Ctrl-C to stop.\n")
        arm()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 300) {
        print("\nstopped after five minutes, \(count) changes seen")
        exit(0)
    }
    application.run()
}

// `--notchtest` drives the panel through every state, which is the path that
// once threw during layout and took the app down with it.
if CommandLine.arguments.contains("--notchtest") {
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    Diagnostics.installExceptionHandler()

    guard NotchPanelController.notchAvailable else {
        print("no notch on this Mac")
        exit(0)
    }
    let controller = NotchPanelController(model: DashboardModel())
    var step = 0
    DispatchQueue.main.async {
        controller.show()
        print("shown")
        let timer = Timer(timeInterval: 0.3, repeats: true) { timer in
            step += 1
            // Deliberately ragged, to catch a change arriving mid-animation.
            switch step % 5 {
            // A real caption, not a word: the wings are the part that has to
            // survive text longer than the space it is given.
            case 0: controller.setBusy(true, caption:
                "so I want you to walk me through exporting this at full resolution")
            case 1: controller.debugPeek()
            case 2: controller.debugPin()
            case 3: controller.debugPin()
            default: controller.setBusy(false, caption: "")
            }
            if step >= 25 {
                timer.invalidate()
                print("survived \(step) state changes")
                exit(0)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
        print("FAIL: timed out")
        exit(1)
    }
    application.run()
}

// `--notchshot <folder>` writes a picture of the notch in each state it is
// actually seen in. The strip beside the notch is menu-bar height, it only
// exists while Goo is working, and it moves — which makes it the one part of
// the interface that cannot be checked by looking at it while also changing it.
if let index = CommandLine.arguments.firstIndex(of: "--notchshot") {
    let folder = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/notch"
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    Diagnostics.installExceptionHandler()

    guard NotchPanelController.notchAvailable,
          let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
    else {
        print("no notch on this Mac")
        exit(0)
    }
    try? FileManager.default.createDirectory(
        atPath: folder, withIntermediateDirectories: true)

    let model = DashboardModel()
    let controller = NotchPanelController(model: model)
    var cancelled = false
    controller.onCancel = { cancelled = true }

    // screencapture measures from the top left of the main display, which is
    // where the panel is anyway.
    func shoot(_ name: String, height: CGFloat) {
        let width: CGFloat = 620
        let x = screen.frame.midX - width / 2
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-R\(Int(x)),0,\(Int(width)),\(Int(height))",
                          "\(folder)/\(name).png"]
        try? task.run()
        task.waitUntilExit()
        print("    \(folder)/\(name).png")
    }

    var step = 0
    let steps: [(TimeInterval, () -> Void)] = [
        (0.3, { model.stateText = "Listening…"
                controller.setBusy(true, caption: "walk me through exporting this") }),
        (1.2, { shoot("active-listening", height: 44) }),
        (1.5, { model.stateText = "Thinking…"
                controller.setBusy(true, caption: "Thinking…") }),
        (2.4, { shoot("active-thinking", height: 44) }),
        (2.7, { model.stateText = "Speaking…"
                controller.setBusy(true, caption: "Open the File menu and choose Export") }),
        (3.6, { shoot("active-speaking", height: 44) }),
        // The pointer has to actually be on the notch, not merely told to
        // peek. `debugPeek()` sets the mode, but the tracker is running and
        // finds the pointer elsewhere, so `retractDelay` puts the panel back
        // to `.active` a third of a second later — long before the shot. Every
        // "peek" picture this harness has ever taken was really `.active`
        // wearing the wrong caption.
        (3.9, {
            let notch = CGPoint(x: screen.frame.midX,
                                y: screen.frame.maxY - screen.safeAreaInsets.top / 2)
            // Warp takes top-left origin on the main display; NSScreen is
            // bottom-left, so the y has to be flipped against the main screen.
            let flipped = (NSScreen.screens.first?.frame.height ?? notch.y) - notch.y
            CGWarpMouseCursorPosition(CGPoint(x: notch.x, y: flipped))
            controller.debugPeek()
        }),
        (4.8, { shoot("peek", height: 140) }),
        // Drawing the button proves nothing about whether it can be pressed:
        // the card carries its own tap gesture that opens the Goo window, and
        // an inner control losing to it would look identical in a picture. So the
        // pointer is put on the glyph and actually clicked.
        (5.0, {
            // Where the button is drawn: the left wing ends 10 pt short of the
            // notch, the mark (16 pt) sits there, then 8 pt, then the 24 pt
            // button. A fixed offset from the centre landed in the gap on a
            // Mac whose notch is wider than the one it was measured on.
            let notchWidth = screen.frame.width
                - (screen.auxiliaryTopLeftArea?.width ?? 0)
                - (screen.auxiliaryTopRightArea?.width ?? 0)
            let x = screen.frame.midX - notchWidth / 2 - 10 - 16 - 8 - 12
            let y = screen.frame.maxY - screen.safeAreaInsets.top / 2
            let flipped = (NSScreen.screens.first?.frame.height ?? y) - y
            CGWarpMouseCursorPosition(CGPoint(x: x, y: flipped))

            // Two different failures look identical from outside: the glyph
            // not being hit-testable at all, and the click going somewhere
            // else entirely. The hit test separates them.
            if let window = NSApp.windows.first(where: { $0.isVisible }),
               let content = window.contentView {
                let inWindow = window.convertPoint(fromScreen: NSPoint(x: x, y: y))
                let hit = content.hitTest(inWindow)
                print("    hit test at the glyph: \(hit == nil ? "nothing" : "a view")")
            }

            // The harness runs as an accessory and never comes forward, so a
            // posted click would otherwise land in whatever is frontmost.
            NSApp.activate(ignoringOtherApps: true)
            let point = CGPoint(x: x, y: flipped)
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type,
                        mouseCursorPosition: point, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
            }
        }),
        (5.4, { print(cancelled ? "    stop button: CLICKED, onCancel fired"
                                : "    stop button: NOT REACHABLE — click did not fire onCancel") }),
        (5.1, { controller.debugPin() }),
        (6.2, { shoot("pinned", height: 220) }),
        (6.6, { print("done"); exit(0) }),
    ]
    DispatchQueue.main.async {
        controller.show()
        for (delay, action) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                step += 1
                action()
            }
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
        print("FAIL: timed out after \(step) steps")
        exit(1)
    }
    application.run()
}

// `--markshot <folder>` writes a picture of a set of marks in each scene it is
// meant to handle: one shape, several at once, and the two edges where a
// caption has nowhere obvious to sit. Marks are drawn once and gone — nothing
// else in the app leaves them on screen long enough to be checked by eye.
if let index = CommandLine.arguments.firstIndex(of: "--markshot") {
    let folder = CommandLine.arguments.count > index + 1
        ? CommandLine.arguments[index + 1] : "/tmp/marks"
    NSApplication.shared.setActivationPolicy(.accessory)
    try? FileManager.default.createDirectory(
        atPath: folder, withIntermediateDirectories: true)

    let overlay = MarkOverlay()
    guard let screen = NSScreen.main else { exit(1) }
    let frame = screen.frame

    // Screen space, measured down from the top of the primary display.
    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double,
             _ shape: Mark.Shape, _ label: String) -> ResolvedMark {
        ResolvedMark(
            mark: Mark(x: x + w / 2, y: y + h / 2, width: w, height: h,
                       shape: shape, label: label),
            rect: MarkRect(x: x, y: y, width: w, height: h))
    }

    // A mark that snapped to nothing and was given no extents. It has a
    // place but no size, and until the anchor stopped insisting on a
    // rectangle a set of these was turned away whole.
    func spot(_ x: Double, _ y: Double, _ shape: Mark.Shape, _ label: String) -> ResolvedMark {
        ResolvedMark(mark: Mark(x: x, y: y, shape: shape, label: label), rect: nil)
    }

    // The whole point of this harness is evidence, so a shot that did not
    // actually get written must not be counted as one that did. `failed`
    // collects the names so the final line says exactly what is missing
    // rather than a count that assumes every attempt worked.
    var failed: [String] = []

    func shoot(_ name: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x",
                          "-R0,0,\(Int(frame.width)),\(Int(frame.height))",
                          "\(folder)/\(name).png"]
        do {
            try task.run()
        } catch {
            failed.append(name)
            return
        }
        task.waitUntilExit()
        if task.terminationStatus != 0 {
            failed.append(name)
        }
    }

    let scenes: [(String, [ResolvedMark])] = [
        ("one-box", [box(200, 200, 160, 34, .box, "Razor tool")]),
        ("one-circle", [box(300, 300, 44, 44, .circle, "Playhead")]),
        ("one-highlight", [box(200, 400, 420, 38, .highlight, "The setting you want")]),
        ("a-set-of-three", [
            box(160, 160, 200, 30, .box, "Tools"),
            box(360, 260, 320, 200, .box, "Preview"),
            box(200, 520, 260, 60, .box, "Your clip"),
        ]),
        // A caption with no room above it must flip below the mark.
        ("caption-at-the-top", [box(120, 2, 180, 30, .box, "Right at the edge")]),
        // And one at the left edge must not hang off the screen.
        ("caption-at-the-edge", [box(0, 300, 90, 30, .box, "A very long caption indeed")]),
        // A set where nothing snapped and nothing carried extents. Every
        // caption must still land, numbered, at the point the model gave —
        // this used to be the one shape of set that reached the screen as a
        // single pill naming only the first of them.
        ("a-set-that-resolved-to-nothing", [
            spot(320, 220, .box, "Timeline"),
            spot(700, 380, .box, "Canvas"),
            spot(420, 640, .box, "Inspector"),
        ]),
        // And the mixed set: the ones that resolved are outlined, the one
        // that did not keeps its number rather than dropping out of it.
        ("a-set-half-resolved", [
            box(200, 180, 180, 32, .box, "Tools"),
            spot(640, 420, .box, "The canvas itself"),
            box(240, 600, 220, 40, .box, "Your clip"),
        ]),
    ]

    // Each scene's shots are scheduled relative to when its own `show()`
    // actually ran, not to a fixed offset from process start. `shoot` blocks
    // the main thread for however long `screencapture` takes to write a
    // multi-megabyte frame, and a flat upfront schedule lets that overrun
    // eat into the next deadline — which is invisible for a settled capture
    // but fatal for "mid-bloom": the whole point is a screenshot inside a
    // 220ms window, and a schedule that can silently drift by more than that
    // catches the bloom already finished, or not yet begun, at random.
    func runScene(_ index: Int) {
        guard index < scenes.count else {
            guard failed.isEmpty else {
                print("FAIL: \(failed.count) of \(scenes.count * 2) frames were not written: "
                      + failed.joined(separator: ", "))
                exit(1)
            }
            FileHandle.standardOutput.write(
                Data("wrote \(scenes.count * 2) frames to \(folder)\n".utf8))
            exit(0)
        }
        let (name, marks) = scenes[index]
        overlay.show(marks, hold: 30)
        // Mid-bloom, then settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            shoot("\(name)-blooming")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) {
                shoot(name)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    overlay.hide()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                        runScene(index + 1)
                    }
                }
            }
        }
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { runScene(0) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4 + Double(scenes.count) * 1.8 + 8) { exit(1) }
    NSApplication.shared.run()
}




// `--liveask "<question>" [folder]` asks the real app a real question and says
// what the mark buffer cost — the measurement the design asked for and nothing
// had ever produced, because every marked turn on record predates the build
// that logs it. Like `--agentwiring`, it is the app with a sentence put in at
// the top; unlike `--marktest`, the marks are drawn by the code that draws
// them for a user, so they can be photographed.
if let index = CommandLine.arguments.firstIndex(of: "--liveask") {
    // Everything after the flag that is not a folder is a question, so a
    // handful of paced answers is one launch rather than five. The 942ms that
    // reopened the buffer-versus-stream choice is n=1, and relaunching by hand
    // is the reason it stayed n=1.
    let tail = Array(CommandLine.arguments.dropFirst(index + 1))
    var questions = tail.filter { !$0.hasPrefix("/") && !$0.hasPrefix("--") }
    if questions.isEmpty {
        questions = ["mark the close button and the minimise button of this window"]
    }
    let folder = tail.first { $0.hasPrefix("/") } ?? "/tmp/liveask"
    Diagnostics.installExceptionHandler()
    LiveTurnTest.run(questions: questions, folder: folder)
}

// `--marktest "question"` runs one real turn and shows where every mark in
// the answer actually landed: snapped onto a real control, or falling back
// to extents the model measured on the picture — the distinction that
// decides whether the element list is reaching the model at all.
if let index = CommandLine.arguments.firstIndex(of: "--marktest") {
    let rest = Array(CommandLine.arguments.dropFirst(index + 1)).filter { !$0.hasPrefix("--") }
    let question = rest.first { !$0.hasPrefix("/") }
        ?? "annotate this screen — what are the main parts?"
    // A folder asks for a picture of the set as well as a report on it. The
    // two used to be different harnesses.
    MarkTest.shotFolder = rest.first { $0.hasPrefix("/") }
    MarkTest.run(question: question)
}

// An unrecognised flag must not fall through and quietly start a second copy of
// the assistant. That is what a mistyped test flag did, and the symptom — a
// command that never returns — says nothing about the cause.
var knownFlags = [
    "--selftest", "--pointtest", "--hudtest", "--dashboardtest", "--cursortest",
    "--voicetest", "--neuraltest", "--guidetest", "--watchtest", "--notchtest",
    "--axtest", "--timetest", "--openaitest", "--prompttest", "--presstest", "--backendtest",
    "--statustest", "--orbsnap", "--orbfilm", "--orbactual", "--orbsizes", "--notchshot", "--markshot", "--marktest",
    "--liveask", "--dashboardshot", "--welcomeshot", "--mictest", "--which", "--picturerule",
]
for argument in CommandLine.arguments.dropFirst() where argument.hasPrefix("--") {
    guard !knownFlags.contains(argument) else { continue }
    print("unknown flag: \(argument)")
    print("known flags: \(knownFlags.joined(separator: ", "))")
    exit(2)
}

// Otherwise Goo has no dock icon and no windows of its own; it lives in the
// menu bar.
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()

extension NSView {
    /// The first view of a type anywhere under this one, for harnesses that
    /// need to reach into a hosted SwiftUI hierarchy.
    func firstDescendant<T: NSView>(of type: T.Type) -> T? {
        for sub in subviews {
            if let match = sub as? T ?? sub.firstDescendant(of: type) { return match }
        }
        return nil
    }
}
