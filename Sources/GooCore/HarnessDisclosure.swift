import Foundation

/// What a harness runs against, in a line beside `backend:`.
///
/// Both halves of one problem. A harness out of `.build` reads a different
/// `UserDefaults` domain than the installed app — same machine, same minute,
/// different `systemPrompt`, different `tools`, different first-turn cost —
/// and a process launched from a terminal inherits the terminal's Screen
/// Recording grant, so a screen-capture harness started that way captures
/// nothing and reports it as if the model refused the picture. Both cost an
/// hour to notice by hand, both are invisible in the output the harness
/// already prints, and both are one string away from being disclosure.
///
/// This is that string, and only that string. The reader that fills it —
/// `Bundle.main.bundleIdentifier`, `CGPreflightScreenCaptureAccess()` —
/// lives in `Sources/Goo`, because those are AppKit and CoreGraphics; the
/// wording is here, testable, and asserts the two conditions this note names.
public enum HarnessDisclosure {
    /// The disclosure line, always printed on its own row so it can be
    /// grepped for.
    ///
    /// - Parameters:
    ///   - defaults: the domain `UserDefaults.standard` is actually keyed to
    ///     for this process, which is `com.goo.assistant` in the installed
    ///     app and the executable's own name (usually `Goo`) out of `.build`.
    ///   - canCapture: whether Screen Recording is granted to whatever
    ///     attributed the process — the app for the installed build, the
    ///     shell for a debug binary launched from a terminal.
    public static func line(defaults: String, canCapture: Bool) -> String {
        // `matches the app` is the answer the reader is looking for, and it
        // is said when it does rather than left as an unspoken absence — an
        // absence is exactly what let this go unnoticed for a day.
        let matches = defaults == "com.goo.assistant"
        let defaultsPart = matches
            ? "defaults=\(defaults) (matches the app)"
            : "defaults=\(defaults) (not the app's — see README)"
        let capturePart = canCapture ? "capture=granted" : "capture=denied"
        return "harness: \(defaultsPart) \(capturePart)"
    }
}
