import Foundation

/// Applications whose windows never go into a picture Goo sends.
///
/// Decided 2026-09-26, with the owner: password managers and the like are cut
/// out of the screenshot by ScreenCaptureKit itself, whether they are in front
/// or somewhere behind — a window left out of the capture is a window that
/// never left the Mac. When one of them is in front, its controls are not read
/// either and its window title is not sent, because a title is often the very
/// thing being protected ("Chase — login").
///
/// A list of bundle identifiers, edited in the dashboard. Banking apps are not
/// in the defaults: their identifiers differ by bank and by country, and a
/// guessed identifier protects nothing while looking as if it did.
public enum PrivateApps {
    public struct App: Equatable {
        public let bundleID: String
        public let name: String
    }

    public static let defaults: [App] = [
        App(bundleID: "com.1password.1password", name: "1Password"),
        App(bundleID: "com.agilebits.onepassword7", name: "1Password 7"),
        App(bundleID: "com.bitwarden.desktop", name: "Bitwarden"),
        App(bundleID: "com.apple.keychainaccess", name: "Keychain Access"),
        App(bundleID: "com.apple.Passwords", name: "Passwords"),
        App(bundleID: "org.keepassxc.keepassxc", name: "KeePassXC"),
        App(bundleID: "com.lastpass.LastPass", name: "LastPass"),
        // Both spellings: newer Enpass builds add ".App".
        App(bundleID: "in.sinew.Enpass-Desktop", name: "Enpass"),
        App(bundleID: "in.sinew.Enpass-Desktop.App", name: "Enpass"),
        App(bundleID: "me.proton.pass.electron", name: "Proton Pass"),
    ]

    public static func contains(_ bundleID: String?, in list: [String]) -> Bool {
        guard let bundleID else { return false }
        return list.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }
}
