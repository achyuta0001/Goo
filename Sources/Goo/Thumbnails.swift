import AppKit
import GooCore

/// Stores a small copy of each screenshot so the dashboard can show what Goo
/// was looking at, without keeping full-resolution captures forever.
enum Thumbnails {
    /// How many pictures survive a prune.
    ///
    /// Named because two places have to agree about it: the sweep after each
    /// captured turn, and the line in the dashboard that tells the user what
    /// is kept. A disclosure with its own copy of the number is a disclosure
    /// that can quietly stop being true.
    static let keepNewest = 40

    static var directory: URL {
        let url = Settings.supportDirectory.appendingPathComponent("shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(for file: String) -> URL {
        directory.appendingPathComponent(file)
    }

    /// How many pictures are on the disk, and how much room they take.
    ///
    /// Read off the folder, not off the log. The log knows which turns have
    /// a thumbnail; the folder knows what is actually there, and those two
    /// can differ — a write that failed, a file deleted by hand, a turn that
    /// fell off the end of the transcript while its picture stayed. The
    /// number a user is shown about their own disk should come from the disk.
    static func kept() -> (pictures: Int, bytes: Int) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles])) ?? []
        let bytes = files.reduce(0) { total, file in
            total + ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return (files.count, bytes)
    }

    /// Writes a downscaled JPEG and returns its file name.
    static func write(png: Data, width: CGFloat = 320) -> String? {
        guard let source = NSImage(data: png) else { return nil }
        let scale = min(1, width / max(source.size.width, 1))
        let size = NSSize(
            width: source.size.width * scale, height: source.size.height * scale)

        let target = NSImage(size: size)
        target.lockFocus()
        source.draw(in: NSRect(origin: .zero, size: size))
        target.unlockFocus()

        guard let tiff = target.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(
                using: .jpeg, properties: [.compressionFactor: 0.55])
        else { return nil }

        let name = "\(UUID().uuidString).jpg"
        do {
            try jpeg.write(to: url(for: name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func delete(_ files: [String]) {
        for file in files {
            try? FileManager.default.removeItem(at: url(for: file))
        }
    }

    /// Every picture in the folder, for "Delete history". Read off the disk
    /// rather than the log, so a file the log lost track of goes too.
    static func deleteAll() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        delete(files)
    }
}
