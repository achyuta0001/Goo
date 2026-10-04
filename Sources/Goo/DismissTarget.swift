import AppKit
import GooCore
import SwiftUI

/// The "drop it here to put it away" target shown while an agent orb is
/// carried. Where it goes and what it says are `OrbDismissZone`'s; this only
/// draws it.
///
/// Click-through, like everything else Goo floats over other applications:
/// the orb under the hand is what the pointer is dragging, and the target
/// must never catch the drop itself.
final class DismissTarget {
    private var window: NSWindow?
    private let model = DismissTargetModel()
    /// Hides the target once no button is down, whatever happened to the
    /// drop. `onDropped` is the ordinary way it goes, but that needs `mouseUp`
    /// to reach the orb, and Mission Control, a screen lock or ⌘-Tab can take
    /// the mouse mid-drag — the same gap the orb's own latch had to close. Without
    /// this the target would float over every window until the next drag.
    private var watchdog: Timer?

    /// Shows the target on `screen`, or updates it if it is already up.
    ///
    /// - Parameters:
    ///   - hovering: whether the orb is over it now, so it can light up and
    ///     the hand knows letting go will count.
    ///   - running: whether the carried orb's agent is still working.
    func show(on screen: NSScreen, hovering: Bool, running: Bool) {
        model.label = OrbDismissZone.label(running: running)
        model.hovering = hovering
        model.destructive = running
        let window = ensureWindow()
        let frame = OrbDismissZone.frame(in: screen.visibleFrame)
        if window.frame != frame { window.setFrame(frame, display: true) }
        if !window.isVisible {
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; window.animator().alphaValue = 1 }
        }
        if watchdog == nil {
            watchdog = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                if NSEvent.pressedMouseButtons & 1 == 0 { self?.hide() }
            }
        }
    }

    /// The target drawn on its own, for `--agentpaletteshot`.
    static func preview(hovering: Bool, running: Bool) -> NSView {
        let model = DismissTargetModel()
        model.label = OrbDismissZone.label(running: running)
        model.hovering = hovering
        model.destructive = running
        let host = NSHostingView(rootView: DismissTargetView(model: model))
        host.frame = NSRect(origin: .zero, size: OrbDismissZone.size)
        return host
    }

    func hide() {
        watchdog?.invalidate()
        watchdog = nil
        guard let window, window.isVisible else { return }
        window.orderOut(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: OrbDismissZone.size),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        // Above the orbs, which float: the target is what the orb is carried
        // onto, and an orb drawn over it would hide the label saying what
        // letting go will do.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = NSHostingView(rootView: DismissTargetView(model: model))
        self.window = window
        return window
    }
}

final class DismissTargetModel: ObservableObject {
    @Published var label = ""
    @Published var hovering = false
    @Published var destructive = false
}

struct DismissTargetView: View {
    @ObservedObject var model: DismissTargetModel

    private var tint: Color { model.destructive ? .red : .white }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: model.destructive ? "stop.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
            Text(model.label)
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(model.hovering ? tint : .white.opacity(0.85))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Capsule().fill(.black.opacity(model.hovering ? 0.78 : 0.55)))
        .overlay(
            Capsule().strokeBorder(
                model.hovering ? tint.opacity(0.9) : .white.opacity(0.25),
                lineWidth: model.hovering ? 2 : 1))
        // Clear of the window's edge, where a stroke on the rim was cut into
        // stray ticks.
        .padding(2)
        .animation(.easeOut(duration: 0.12), value: model.hovering)
    }
}
