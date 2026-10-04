import Foundation

/// A spring defined the way SwiftUI defines one — by how long it takes to
/// respond and how much it is damped — and stepped by elapsed time rather
/// than by frames.
///
/// The orb used to move by constants applied once per tick: the trail was
/// `current + (target - current) * 0.3`, the flight `stiffness 0.20, damping
/// 0.74`. Per tick means per frame, so the feel was a property of the frame
/// rate: resting at 30 Hz trailed the pointer about twice as loosely as
/// listening at 60, a hitch in the run loop changed the physics, and on a
/// 120 Hz display every one of those numbers would have meant something new
/// again.
///
/// This steps the exact solution of a damped harmonic oscillator towards a
/// fixed target, so one step of 1/30 s lands where two of 1/60 s do, to
/// rounding. The orb's feel is now a pair of numbers with units, and the same
/// on every display.
public struct OrbSpring: Equatable {
    /// Seconds for one undamped oscillation — roughly how long the spring
    /// takes to get there.
    public let response: Double
    /// 1 arrives without overshoot; below 1 overshoots and settles.
    public let dampingFraction: Double

    public init(response: Double, dampingFraction: Double) {
        self.response = max(0.001, response)
        self.dampingFraction = max(0, dampingFraction)
    }

    /// Beside the pointer. Critically damped, because overshooting the mouse
    /// would read as a bug rather than as motion; slack enough to read as a
    /// companion rather than a cursor artefact — about what the 60 Hz trail
    /// felt like, now at every rate.
    public static let trail = OrbSpring(response: 0.2, dampingFraction: 1)
    /// Flying to a target: a deliberate move that lands with a small overshoot
    /// and a settle, which is what makes the eye follow it and says "here".
    public static let flight = OrbSpring(response: 0.42, dampingFraction: 0.78)
    /// Shape changes — a gap opening, the orb brightening — which should
    /// arrive calmly and never bounce.
    public static let shape = OrbSpring(response: 0.32, dampingFraction: 1)
    /// Loudness, which has to keep up with a voice without flickering.
    public static let level = OrbSpring(response: 0.09, dampingFraction: 1)

    /// Where something at `position`, moving at `velocity`, is `dt` seconds
    /// later.
    public func step(
        position: Double, velocity: Double, target: Double, dt: Double
    ) -> (position: Double, velocity: Double) {
        guard dt > 0 else { return (position, velocity) }
        let omega = 2 * Double.pi / response
        let x0 = position - target
        let v0 = velocity

        if dampingFraction >= 0.9999 {
            // Critically damped: x(t) = e^(-ωt) (x0 + (v0 + ω x0) t).
            let decay = exp(-omega * dt)
            let b = v0 + omega * x0
            let x = decay * (x0 + b * dt)
            let v = decay * (v0 - omega * b * dt)
            return (target + x, v)
        }

        // Underdamped: x(t) = e^(-ζωt) (x0 cos ωd t + ((v0 + ζω x0) / ωd) sin ωd t).
        let zeta = dampingFraction
        let a = zeta * omega
        let wd = omega * (1 - zeta * zeta).squareRoot()
        let decay = exp(-a * dt)
        let c = cos(wd * dt), s = sin(wd * dt)
        let x = decay * (x0 * c + (v0 + a * x0) / wd * s)
        let v = decay * (v0 * c - (a * v0 + omega * omega * x0) / wd * s)
        return (target + x, v)
    }

    /// Whether something this close and this slow can be called arrived.
    public static func isSettled(
        position: Double, velocity: Double, target: Double, tolerance: Double = 0.001
    ) -> Bool {
        abs(position - target) < tolerance && abs(velocity) < tolerance * 10
    }
}

/// One value riding a spring. The orb keeps several — the gap, the
/// brightness, the voice — and each wants the same three lines.
public struct SpringValue: Equatable {
    public var value: Double
    public var velocity: Double = 0
    public var target: Double
    public var spring: OrbSpring

    public init(_ value: Double, spring: OrbSpring) {
        self.value = value
        self.target = value
        self.spring = spring
    }

    public mutating func advance(by dt: Double) {
        let next = spring.step(position: value, velocity: velocity, target: target, dt: dt)
        value = next.position
        velocity = next.velocity
    }

    /// Straight to the target, for a change that must not be animated.
    public mutating func snap() {
        value = target
        velocity = 0
    }

    public var isSettled: Bool {
        OrbSpring.isSettled(position: value, velocity: velocity, target: target)
    }
}
