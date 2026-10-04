import XCTest
@testable import GooCore

/// What a harness runs against, in words.
///
/// A disclosure absent from the output is a disclosure nobody sees, and that
/// once cost an hour twice — different settings, no
/// picture, and nothing in the launch line to say either. The two conditions
/// are what the tests hold to; the wording is the tests' to protect.
final class HarnessDisclosureTests: XCTestCase {
    func testTheInstalledAppReadsAsMatching() {
        let line = HarnessDisclosure.line(
            defaults: "com.goo.assistant", canCapture: true)
        XCTAssertEqual(line,
            "harness: defaults=com.goo.assistant (matches the app) capture=granted")
    }

    func testAnUnbundledBinarySaysSo() {
        // The one that cost an hour: `.build/debug/Goo` reads `Goo`'s
        // registered defaults, not `com.goo.assistant`, so
        // `goo.leanSystemPrompt` and `goo.disableTools` are both absent.
        let line = HarnessDisclosure.line(defaults: "Goo", canCapture: true)
        XCTAssertTrue(line.contains("defaults=Goo"), line)
        XCTAssertTrue(line.contains("not the app's"), line)
    }

    func testACaptureRefusalIsPositivelyStated() {
        // The other one: a process launched from a terminal is attributed to
        // that terminal, and Screen Recording is granted per attributor, so a
        // harness spawned that way returns `picture: none` and reads as the
        // rule withholding it — which is a different bug.
        let line = HarnessDisclosure.line(
            defaults: "com.goo.assistant", canCapture: false)
        XCTAssertTrue(line.contains("capture=denied"), line)
    }

    func testTheLineStartsHarnessSoItGrepsBesideBackend() {
        // Beside `backend:`, so the two are read together in the same launch
        // block. A test that pins the prefix is what stops it drifting.
        XCTAssertTrue(HarnessDisclosure
            .line(defaults: "com.goo.assistant", canCapture: true)
            .hasPrefix("harness: "))
    }
}
