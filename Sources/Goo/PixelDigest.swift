import AppKit
import ScreenCaptureKit

/// A coarse visual fingerprint of the screen, for the things the accessibility
/// API cannot see.
///
/// A canvas, a video, a web page drawn without semantics — none of these change
/// any control the accessibility tree exposes, so nothing else in the watcher
/// would notice the user making progress in them.
///
/// The hash is deliberately blunt: a 16×16 grayscale reduction turned into 64
/// bits, one per cell, set when that cell is brighter than the frame's mean.
/// Compared by Hamming distance rather than equality, because a blinking cursor
/// or a ticking clock must not register as the user having done something. Under
/// strict equality that noise would actually *prevent* detection, since the
/// watcher requires two matching samples before it acts.
/// State is guarded by a lock rather than an actor: the watcher reads the hash
/// from a timer on the main run loop, and the capture that produces it finishes
/// on whatever thread ScreenCaptureKit hands back.
final class PixelDigest: @unchecked Sendable {
    static let shared = PixelDigest()

    private let lock = NSLock()
    private var storedHash: UInt64 = 0
    private var refreshing = false

    private init() {}

    var hash: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return storedHash
    }

    /// Kicks off a capture. Returns immediately; the hash updates when it lands.
    func refresh() {
        lock.lock()
        if refreshing {
            lock.unlock()
            return
        }
        refreshing = true
        lock.unlock()

        Task { [self] in
            let value = await PixelDigest.capture()
            // Taking the lock inside an async context is not allowed, so the
            // result is handed back to the main queue to be stored.
            DispatchQueue.main.async { self.store(value) }
        }
    }

    private func store(_ value: UInt64?) {
        lock.lock()
        if let value { storedHash = value }
        refreshing = false
        lock.unlock()
    }

    /// How many of the 64 cells differ.
    static func distance(_ lhs: UInt64, _ rhs: UInt64) -> Int {
        (lhs ^ rhs).nonzeroBitCount
    }

    private static func capture() async -> UInt64? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { return nil }

            // Goo's own windows are not part of what the user is doing.
            let own = content.windows.filter {
                $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
            }
            let filter = SCContentFilter(display: display, excludingWindows: own)

            let config = SCStreamConfiguration()
            config.width = 16
            config.height = 16
            config.showsCursor = false

            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: config)
            return averageHash(of: image)
        } catch {
            return nil
        }
    }

    /// One bit per cell: set when the cell is brighter than the frame's mean.
    private static func averageHash(of image: CGImage) -> UInt64? {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side)

        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }

        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        let mean = pixels.reduce(0) { $0 + Int($1) } / pixels.count
        var hash: UInt64 = 0
        for (index, value) in pixels.enumerated() where Int(value) > mean {
            hash |= (1 << UInt64(index))
        }
        return hash
    }
}
