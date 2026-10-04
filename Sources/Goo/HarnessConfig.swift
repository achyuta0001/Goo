import CoreGraphics
import GooCore
import Foundation

/// Reads the two facts `HarnessDisclosure` names, off the running process.
///
/// Kept out of `HarnessDisclosure` because that lives in GooCore, and both
/// of these depend on frameworks GooCore does not link — `Bundle.main` and
/// its info dictionary are Foundation but the bundle identity a harness has
/// is macOS-y, and `CGPreflightScreenCaptureAccess` is CoreGraphics. The
/// wording asserted in tests stays testable; the reading of the machine
/// happens where the machine is.
enum HarnessConfig {
    /// The disclosure line for this process, filled and formatted.
    static func disclosure() -> String {
        HarnessDisclosure.line(defaults: defaultsDomain(), canCapture: canCapture())
    }

    /// The domain `UserDefaults.standard` actually keys on for this process.
    ///
    /// `com.goo.assistant` inside the installed app, and the executable's own
    /// name — usually `Goo` — for a binary launched out of `.build`. The
    /// bundle identifier is what `UserDefaults.standard` uses when there is
    /// one; the process name is the fallback the framework itself falls back
    /// to, and is what an unbundled build's defaults are registered under.
    static func defaultsDomain() -> String {
        Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
    }

    /// Whether Screen Recording is granted to whatever attributed this
    /// process.
    ///
    /// Read *without* prompting: `CGPreflightScreenCaptureAccess` says
    /// what the answer is, `CGRequestScreenCaptureAccess` puts a dialog
    /// on the screen. A harness that asks aloud what it should have found
    /// out silently is a harness with a side effect.
    static func canCapture() -> Bool {
        CGPreflightScreenCaptureAccess()
    }
}
