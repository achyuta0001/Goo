import AppKit

/// Moves the actual mouse pointer to a target on screen.
///
/// Drawing an arrow over a button tells you where it is; moving the pointer
/// there puts your hand on it. The motion is eased rather than teleported so
/// the eye can follow it, and it yields the moment the user pushes back —
/// fighting someone for their own cursor is the one thing this must never do.
final class CursorPilot {
    private var animation: Timer?
    private var expected: CGPoint?

    /// True while Goo is driving the pointer.
    var isMoving: Bool { animation != nil }

    /// Glides the pointer to a screen point in accessibility coordinates, which
    /// share their origin with `CGWarpMouseCursorPosition`: top left of the
    /// primary display.
    func glide(to target: CGPoint, duration: TimeInterval = 0.5, completion: (() -> Void)? = nil) {
        cancel()

        let start = currentLocation()
        let steps = max(2, Int(duration * 60))
        var step = 0

        animation = Timer.scheduledTimer(withTimeInterval: duration / Double(steps), repeats: true) {
            [weak self] timer in
            guard let self else { timer.invalidate(); return }

            // If the pointer is not where we last put it, the user has taken
            // over. Their input wins, always.
            if let expected = self.expected, self.distance(self.currentLocation(), expected) > 12 {
                self.cancel()
                return
            }

            step += 1
            let t = Self.easeOut(Double(step) / Double(steps))
            let next = CGPoint(
                x: start.x + (target.x - start.x) * t,
                y: start.y + (target.y - start.y) * t)

            CGWarpMouseCursorPosition(next)
            // Without this the system keeps reporting the pre-warp location for
            // a moment, and hover states do not update under the new position.
            CGAssociateMouseAndMouseCursorPosition(1)
            self.expected = next

            if step >= steps {
                self.cancel()
                completion?()
            }
        }
        RunLoop.main.add(animation!, forMode: .common)
    }

    func cancel() {
        animation?.invalidate()
        animation = nil
        expected = nil
    }

    /// The pointer's position in the same top-left origin space as the target.
    private func currentLocation() -> CGPoint {
        ScreenGeometry.pointer
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    /// Fast at first, settling gently onto the target.
    private static func easeOut(_ t: Double) -> Double {
        1 - pow(1 - min(1, max(0, t)), 3)
    }
}
