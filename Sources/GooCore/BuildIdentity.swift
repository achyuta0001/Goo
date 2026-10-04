import Foundation

/// Which binary answered, in a line.
///
/// For six days in September the app in `/Applications` was the 2026-09-07
/// build while `main` collected marks and then barge-in, and a bug reported in
/// that window turned out to be a bug reported against code nobody had
/// shipped. The install was checked by hand afterwards, and the conclusion
/// written down was that which binary answered is part of the result.
///
/// It was written down and not recorded. The launch line says how many screens
/// there are and nothing about the app writing it, so a report from an alpha
/// tester — the one case where the tester is not the person who built it —
/// arrives with the same hole in it.
public enum BuildIdentity {
    public static func line(
        bundlePath: String, version: String?, build: String?, built: Date?
    ) -> String {
        var parts: [String] = []
        // First, because it is the question: the app, or a branch build
        // somebody left running.
        parts.append(bundlePath.hasPrefix("/Applications/") ? "installed" : "built here")
        parts.append(bundlePath)
        if let version {
            parts.append(build.map { "\(version) (\($0))" } ?? version)
        } else {
            parts.append("version unknown")
        }
        if let built {
            parts.append("built \(formatter.string(from: built))")
        }
        parts.append(Edition.current.rawValue)
        return parts.joined(separator: " · ")
    }

    /// The line for the running process, read off its own bundle.
    public static func current(bundle: Bundle = .main) -> String {
        let path = bundle.bundlePath
        let built = (try? FileManager.default.attributesOfItem(atPath: bundle.executablePath ?? path))
            .flatMap { $0[.modificationDate] as? Date }
        return line(
            bundlePath: path,
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            built: built)
    }

    /// Minutes, not seconds: this is compared against a commit by eye.
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}
