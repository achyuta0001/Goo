import AppKit
import Foundation
import os

/// Somewhere a diagnostic can land that outlives the process that wrote it.
///
/// Goo logs with `print`, and a menu-bar application launched from Finder has
/// no standard output to print to. That has now cost two investigations: the
/// Mac went black with Goo idle in the background and there was nothing to
/// read afterwards, and the microphone went dead behind a working-looking orb
/// for the same reason. A third arrived on 2026-09-14 — `AVAudioEngine`
/// refusing to start — and the only record was one line in `status.json`,
/// which holds the *last* error and not the sequence that led to it.
///
/// `os_log` goes to the unified log whatever launched the app, is readable
/// after the fact with `log show`, and keeps its timestamps. That is the whole
/// requirement.
///
/// Everything here is `notice` or `error`, never `info` or `debug`. Those two
/// are held in memory and dropped, so `log show` finds nothing unless whoever
/// is looking already knows to pass `--info` — which is the same shape of
/// failure as printing to a standard output that does not exist: an
/// instrument that looks like it is running and cannot be read. Checked, not
/// assumed: the first version of this used `info`, and a plain `log show`
/// after a launch returned a header and no rows.
///
/// Read it back with:
///
///     log show --last 30m --predicate 'subsystem == "com.goo.assistant"'
///
/// Values are logged `.public` deliberately. The default redacts dynamic
/// values to `<private>`, which would reproduce exactly the problem this
/// exists to solve. Nothing here logs what the user said: modes, formats,
/// states and errors only.
enum Log {
    private static let subsystem = "com.goo.assistant"

    /// The microphone path: engine, tap, recogniser sessions, voice
    /// processing. The part with two incidents behind it and no trace of
    /// either.
    static let mic = Logger(subsystem: subsystem, category: "mic")

    /// Application lifecycle, and every window Goo puts on screen or takes
    /// off it, with the frame it covered.
    ///
    /// For the Mac going black on 2026-09-09 with Goo idle in the
    /// background: content area black, menu bar and dock alive, input dead,
    /// hard restart, no root cause. That investigation eliminated every
    /// window whose size could be read and could not read a single one of
    /// them, because nothing was written down. The frame is the point.
    ///
    /// Nothing here will fix that bug. It makes the next occurrence legible,
    /// which is what the entry in `decisions.md` asked for and is as much as
    /// can honestly be claimed.
    static let ui = Logger(subsystem: subsystem, category: "ui")

    /// One place to describe a window, so two call sites cannot disagree
    /// about what a window's identity looks like in the log.
    static func frame(_ rect: CGRect) -> String {
        "\(Int(rect.origin.x)),\(Int(rect.origin.y)) \(Int(rect.width))x\(Int(rect.height))"
    }
}
