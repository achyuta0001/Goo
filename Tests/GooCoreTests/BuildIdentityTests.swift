import XCTest
@testable import GooCore

/// Which binary answered.
///
/// For six days in September the app in `/Applications` was the 2026-09-07
/// build while `main` collected marks and then barge-in, and a bug reported in
/// that window was a bug reported against code nobody had shipped. Alpha
/// testing multiplies that: a tester's report is worth what is known about the
/// build that produced it.
final class BuildIdentityTests: XCTestCase {
    private let built = Date(timeIntervalSince1970: 1_789_936_000)

    func testTheLineCarriesThePlaceTheVersionAndWhenItWasBuilt() {
        let line = BuildIdentity.line(
            bundlePath: "/Applications/Goo.app", version: "0.2.0", build: "41", built: built)
        XCTAssertTrue(line.contains("/Applications/Goo.app"), line)
        XCTAssertTrue(line.contains("0.2.0"), line)
        XCTAssertTrue(line.contains("41"), line)
        // A date somebody can compare against a commit without arithmetic.
        // Day rather than minute, the formatter being in the local zone.
        XCTAssertTrue(line.contains("built 2026-09-"), line)
    }

    func testTheLineSaysWhichEdition() {
        // A report from a free user and one from a Pro user are about
        // different binaries; the line has to say which.
        let line = BuildIdentity.line(
            bundlePath: "/Applications/Goo.app", version: "0.2.1", build: "3", built: built)
        XCTAssertTrue(line.hasSuffix(Edition.current.rawValue), line)
    }

    func testAnInstalledBuildIsNamedAsSuch() {
        // The distinction the reports actually turn on: was this the app or
        // was it a branch build somebody left running.
        XCTAssertTrue(
            BuildIdentity.line(bundlePath: "/Applications/Goo.app", version: "0.2.0",
                               build: "41", built: built)
                .contains("installed"))
        XCTAssertTrue(
            BuildIdentity.line(bundlePath: "/Users/someone/Developer/goo/.build/debug",
                               version: "0.2.0", build: "41", built: built)
                .contains("built here"))
    }

    func testNothingKnownIsSaidRatherThanLeftOut() {
        // A debug binary has no bundle keys at all, and a line that quietly
        // drops them reads as a line about a release build.
        let line = BuildIdentity.line(
            bundlePath: "/tmp/Goo", version: nil, build: nil, built: nil)
        XCTAssertTrue(line.contains("version unknown"), line)
        XCTAssertFalse(line.contains("built unknown "), line)
    }
}
