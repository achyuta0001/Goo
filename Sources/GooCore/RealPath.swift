import Foundation

/// A path as the kernel sees it, symlinks and all resolved.
///
/// Not `resolvingSymlinksInPath()`: Foundation deliberately strips a leading
/// `/private` from what that returns, so `/tmp` comes back as `/tmp` rather
/// than `/private/tmp` — the one symlink every Mac has. The Claude CLI names
/// its session folders from `getcwd()`, and Seatbelt matches real paths, so
/// both need `realpath(3)`. A path that does not exist yet falls back to its
/// standardized form.
public enum RealPath {
    public static func of(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else {
            return url.standardizedFileURL.path
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
