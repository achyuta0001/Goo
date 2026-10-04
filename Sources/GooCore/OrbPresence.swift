import CoreGraphics
import Foundation

/// When the pointer orb is on screen at all.
public enum OrbVisibility: String, CaseIterable, Identifiable, Sendable {
    /// Only while Goo has been called: from the chord to a couple of seconds
    /// after the turn or walkthrough ends. The default from 2026-09-29 to
    /// 2026-09-30.
    case whenCalled
    /// Resting orb included, as it was before the setting existed. The
    /// default since 2026-09-30: the owner ran it this way and judged it the
    /// better first impression — a helper you can see is one you know is there.
    case always

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .whenCalled: return "Only when I call Goo"
        case .always: return "Always"
        }
    }
}

/// Whether the orb is drawn, given what Goo is doing and what is in front.
///
/// By default the orb is always on screen, which also lets a Goo that has
/// crashed look different from one that is merely quiet. The menu bar and
/// notch mark do that job too, and they are always there, so Only when I call
/// Goo can make the orb a thing that turns up when it is called and gets out
/// of the way otherwise.
///
/// Two things it must never sit over, whatever the setting:
///
/// - a private app (`PrivateApps`): the picture leaves those windows out, and
///   a drop hovering over a password is a tell that Goo is looking at it;
/// - full-screen content — a video, a slideshow — where a drop beside the
///   pointer is only a smudge on somebody's film.
///
/// And two it stays out of unless called, added 2026-09-30 for presenting:
///
/// - a presenting app (`PresentingApps`) in front: slides, a meeting;
/// - the user having hidden it (⌥-click, ⌃⌥⌘O or the menu), which lasts until
///   they next call Goo.
///
/// The full-screen rule yields to being asked, and so do these two. Resting and following are Goo's own
/// initiative, so full-screen content wins; listening, thinking, speaking and
/// pointing are the user having called it, and an orb that vanished from over
/// a full-screen video the moment they pressed the chord would look like Goo
/// had not heard. The private-app rule has no such exception.
public enum OrbPresence {
    /// How long a resting orb stays after the turn or walkthrough that called
    /// it, so it does not blink out on the last word.
    public static let lingerSeconds = 2.0

    /// The states in which the user has explicitly called Goo.
    public static func isCalled(_ state: OrbState) -> Bool {
        switch state {
        case .listening, .thinking, .speaking, .pointing: return true
        case .resting, .following: return false
        }
    }

    /// - Parameters:
    ///   - walkthroughActive: a guided walkthrough is running (`following`
    ///     while auto-follow is on a task), which counts as being called.
    ///   - lingering: Goo went back to resting less than `lingerSeconds` ago.
    public static func visible(
        setting: OrbVisibility, state: OrbState,
        privateFrontmost: Bool, fullScreenFrontmost: Bool,
        walkthroughActive: Bool, lingering: Bool = false,
        presentingFrontmost: Bool = false, hiddenByUser: Bool = false
    ) -> Bool {
        if privateFrontmost { return false }
        if isCalled(state) { return true }
        if fullScreenFrontmost || presentingFrontmost || hiddenByUser { return false }
        switch setting {
        case .always: return true
        case .whenCalled: return walkthroughActive || lingering
        }
    }
}

/// Whether a window covers a whole screen, from the window list.
///
/// Fed by `CGWindowListCopyWindowInfo`, and only with what it gives without
/// Screen Recording permission: owner, layer and bounds. No titles.
public enum FullScreenWindows {
    public struct Sample: Equatable {
        public var ownerPID: Int32
        public var layer: Int
        /// In Core Graphics' coordinates: origin at the top left of the
        /// primary display.
        public var bounds: CGRect

        public init(ownerPID: Int32, layer: Int, bounds: CGRect) {
            self.ownerPID = ownerPID
            self.layer = layer
            self.bounds = bounds
        }
    }

    /// A native full-screen space and a borderless full-screen window both
    /// cover the frame exactly; a maximised ordinary window is short by at
    /// least the menu bar. A couple of points of slack absorbs rounding.
    public static let tolerance: CGFloat = 2

    /// Whether `pid` has an ordinary window (layer 0) covering `screen`, given
    /// in the same coordinates as the samples.
    public static func covers(_ screen: CGRect, by pid: Int32, in samples: [Sample]) -> Bool {
        samples.contains { sample in
            sample.ownerPID == pid && sample.layer == 0
                && sample.bounds.minX <= screen.minX + tolerance
                && sample.bounds.minY <= screen.minY + tolerance
                && sample.bounds.maxX >= screen.maxX - tolerance
                && sample.bounds.maxY >= screen.maxY - tolerance
        }
    }
}

/// Whether the frontmost app is keeping the display awake — what a playing
/// video or a running slideshow does, and what an editor in full screen does
/// not.
///
/// Full screen alone said too much: people write code full screen, and the
/// orb went with it. Full screen *and* holding the display awake is the
/// video, the film, the talk.
public enum DisplayAwake {
    /// One power assertion, as `IOPMCopyAssertionsByProcess` lists it.
    public struct Assertion: Equatable {
        public var holderPID: Int32
        /// `AssertionOnBehalfOfPID`, when a helper holds it for an app — as
        /// WebKit's processes do for Safari.
        public var onBehalfOfPID: Int32?
        /// The holder's parent: Chrome's and Firefox's helpers are its
        /// children.
        public var parentPID: Int32?
        public var type: String

        public init(holderPID: Int32, onBehalfOfPID: Int32? = nil, parentPID: Int32? = nil,
                    type: String) {
            self.holderPID = holderPID
            self.onBehalfOfPID = onBehalfOfPID
            self.parentPID = parentPID
            self.type = type
        }
    }

    /// The assertion types that keep the screen on rather than only the Mac.
    public static let displayTypes: Set<String> = [
        "PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion",
    ]

    public static func held(by pid: Int32, in assertions: [Assertion]) -> Bool {
        assertions.contains { a in
            displayTypes.contains(a.type)
                && (a.holderPID == pid || a.onBehalfOfPID == pid || a.parentPID == pid)
        }
    }
}
