import AppKit
import GooCore
import ScreenCaptureKit

/// Grabs what the user is looking at, small enough to send with a question.
enum ScreenCapturer {
    /// Captures what the user is looking at, downscaled so the upload does not
    /// dominate the round trip.
    ///
    /// The focused window is the better default: it is a smaller image, so the
    /// answer comes back sooner, the detail that matters is not scaled away,
    /// and Goo is not shown every other window that happens to be open.
    ///
    /// The width is `goo.screenshot.maxWidth`, read here rather than by each
    /// caller so that `--marktest` sends the picture the app would.
    static func capture(
        maxWidth: CGFloat = CGFloat(Settings.shared.screenshotMaxWidth)
    ) async -> (image: Data, frame: CaptureFrame, hidden: [String], thumbnail: FrameThumbnail?)? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true)

            // Goo's own overlay and panels must not appear in the screenshot,
            // and nor must anything the user marked private — cut out by
            // ScreenCaptureKit, so the pixels never exist to be sent. See
            // `PrivateApps`.
            let privateList = Settings.shared.privateApps
            let excluded = content.applications.filter {
                $0.bundleIdentifier == Bundle.main.bundleIdentifier
                    || PrivateApps.contains($0.bundleIdentifier, in: privateList)
            }
            // Only those with a window actually on screen: an app running with
            // nothing showing hid nothing, and naming it would tell the model
            // a blank patch exists where there is none.
            let hidden = excluded
                .filter { $0.bundleIdentifier != Bundle.main.bundleIdentifier }
                .filter { app in
                    content.windows.contains {
                        $0.isOnScreen && $0.owningApplication?.processID == app.processID
                    }
                }
                .map(\.applicationName)

            let filter: SCContentFilter
            let size: CGSize
            // Where the picture starts on screen, so a marker drawn on the
            // picture can be put back where it belongs.
            let origin: CGPoint
            var wholeDisplay = false

            if Settings.shared.screenshotScope == .focusedWindow,
               let window = frontmostWindow(content.windows) {
                filter = SCContentFilter(desktopIndependentWindow: window)
                size = CGSize(width: window.frame.width, height: window.frame.height)
                origin = window.frame.origin
            } else {
                guard let display = displayUnderMouse(content.displays) else { return nil }
                filter = SCContentFilter(
                    display: display, excludingApplications: excluded, exceptingWindows: [])
                size = CGSize(width: CGFloat(display.width), height: CGFloat(display.height))
                origin = display.frame.origin
                wholeDisplay = true
            }

            guard size.width > 1, size.height > 1 else { return nil }

            let frame = CaptureFrame.forCapture(
                origin: (x: origin.x, y: origin.y),
                size: (width: size.width, height: size.height),
                maxWidth: maxWidth, wholeDisplay: wholeDisplay)

            let config = SCStreamConfiguration()
            config.width = Int(frame.width)
            config.height = Int(frame.height)
            config.captureResolution = .best
            config.showsCursor = true

            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: config)
            guard let data = jpeg(from: image) else { return nil }
            return (data, frame, hidden, thumbnail(of: image))
        } catch {
            return nil
        }
    }

    /// The largest on-screen window belonging to the frontmost application,
    /// which is the one the user is working in.
    private static func frontmostWindow(_ windows: [SCWindow]) -> SCWindow? {
        // A private app in front falls through to the whole display, with it
        // cut out: a picture of its window alone would be a picture of
        // nothing, and the rest of the screen may still be what was asked about.
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier,
              !PrivateApps.contains(front.bundleIdentifier, in: Settings.shared.privateApps)
        else { return nil }

        return windows
            .filter { $0.owningApplication?.processID == front.processIdentifier }
            .filter { $0.isOnScreen && $0.frame.width > 120 && $0.frame.height > 80 }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    private static func displayUnderMouse(_ displays: [SCDisplay]) -> SCDisplay? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
           let number = screen.deviceDescription[
            NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            if let match = displays.first(where: { $0.displayID == number.uint32Value }) {
                return match
            }
        }
        return displays.first
    }

    /// A small gray copy, for `FrameGate` to tell whether the model already
    /// has this picture. Drawn from the same image that is about to be sent,
    /// so the two cannot disagree about what was on screen.
    private static func thumbnail(of image: CGImage) -> FrameThumbnail? {
        let width = FrameThumbnail.width
        let height = FrameThumbnail.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            // Averaged, not sampled: a sampled thumbnail of a 1100-pixel
            // picture keeps one pixel in nine and flickers with the caret.
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? FrameThumbnail(width: width, height: height, pixels: pixels) : nil
    }

    /// JPEG, not PNG.
    ///
    /// A screenshot of a window came to six hundred kilobytes as PNG, which
    /// becomes eight hundred once base64 has had it, and every one of those
    /// bytes is on the path between the user finishing an action and Goo
    /// saying anything. The same picture is around a tenth of that as JPEG.
    ///
    /// The softening JPEG brings costs nothing here, because the picture is no
    /// longer how Goo works out where things are — the accessibility tree
    /// supplies exact coordinates alongside it. The image is for understanding
    /// what the user is looking at, and it is still plenty for that.
    private static func jpeg(from image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(
            using: .jpeg, properties: [.compressionFactor: 0.72])
    }
}
