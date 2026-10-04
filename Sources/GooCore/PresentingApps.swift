import Foundation

/// Applications the orb stays out of while they are in front: slides and
/// meetings, where a drop beside the pointer ends up on somebody else's screen.
///
/// Decided 2026-09-30, with the owner, for presenting and screen sharing. The
/// same shape as `PrivateApps`, a list of bundle identifiers edited in
/// Settings, but a softer rule: calling Goo still shows the orb here, because
/// somebody who presses the chord mid-meeting has chosen to. Full-screen
/// slides were already covered by `DisplayAwake`; this is for the presenter
/// view, the meeting window and a shared screen, which are not full screen.
///
/// Browser meetings (Google Meet) cannot be told apart from the browser, so
/// they are not here. ⌥-click and ⌃⌥⌘O hide the orb for those.
public enum PresentingApps {
    public static let defaults: [PrivateApps.App] = [
        .init(bundleID: "com.apple.iWork.Keynote", name: "Keynote"),
        .init(bundleID: "com.microsoft.Powerpoint", name: "PowerPoint"),
        .init(bundleID: "us.zoom.xos", name: "Zoom"),
        // New Teams, then classic.
        .init(bundleID: "com.microsoft.teams2", name: "Microsoft Teams"),
        .init(bundleID: "com.microsoft.teams", name: "Microsoft Teams (classic)"),
        // The Webex app, then Webex Meetings.
        .init(bundleID: "Cisco-Systems.Spark", name: "Webex"),
        .init(bundleID: "com.webex.meetingmanager", name: "Webex Meetings"),
    ]

    public static func contains(_ bundleID: String?, in list: [String]) -> Bool {
        PrivateApps.contains(bundleID, in: list)
    }
}
