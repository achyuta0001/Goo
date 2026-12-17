import Foundation

// The change test is adapted from Freefall's `src/freefall/capture/gate.py`
// (https://github.com/walidboulanouar/freefall), MIT licence, Copyright (c)
// 2026 Freefall contributors: a small gray thumbnail, compared by mean
// absolute difference against the last frame that was kept. The notice is in
// THIRD_PARTY_NOTICES.md.

/// A tiny gray copy of a picture, for telling whether two pictures differ.
public struct FrameThumbnail: Equatable, Sendable {
    /// Wide enough that a toggle in a laptop window covers several cells,
    /// small enough that comparing two is nothing. Freefall uses 96x60 for a
    /// stream of frames; Goo compares once per question and can afford more.
    public static let width = 128
    public static let height = 80

    public let width: Int
    public let height: Int
    /// One byte of luminance per cell, row by row.
    public let pixels: [UInt8]

    public init(width: Int = Self.width, height: Int = Self.height, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// How far apart two thumbnails are: the mean absolute difference, 0 to
    /// 255, and the share of cells that changed by more than `cellStep`.
    public func difference(from other: FrameThumbnail, cellStep: Int = 24)
        -> (mean: Double, changedShare: Double)
    {
        guard width == other.width, height == other.height,
              pixels.count == other.pixels.count, !pixels.isEmpty
        else { return (255, 1) }
        var total = 0
        var changed = 0
        for index in pixels.indices {
            let step = abs(Int(pixels[index]) - Int(other.pixels[index]))
            total += step
            if step > cellStep { changed += 1 }
        }
        return (Double(total) / Double(pixels.count), Double(changed) / Double(pixels.count))
    }
}

/// Whether this turn's picture is new to the model, or one it already has.
///
/// Every picture costs about fifteen hundred tokens to send, and again on
/// every later turn that re-reads the conversation. A follow-up asked with the
/// screen exactly as it was — "and what does that one do?", "say it shorter"
/// — sends the same picture a second time to a model that is still holding
/// the first. Freefall gates its stream of frames the same way: a frame goes
/// up when it differs from the last one kept.
///
/// Goo's version keeps Goo's rule about mistakes. A picture sent that was not
/// needed is an overpayment; a picture withheld that was needed is Goo
/// answering about a screen that has moved on. So the picture is sent on any
/// doubt at all, and the reasons are kept apart so the log can say which one
/// spoke:
///
/// - nothing has been sent in this model context, or the backend keeps only
///   a window of history and may have let the last picture fall off it;
/// - the picture is framed differently — another app, another window size,
///   the whole display rather than one window;
/// - the controls Goo can read have changed, even if the pixels barely have;
/// - the pixels have changed, by Freefall's measure or by a few cells;
/// - the question is asking to be shown how, where the picture is what the
///   marks are drawn from (the same exception `MenuMemory` makes);
/// - the last picture is old, or has already stood in for several turns.
///
/// Only when none of those holds is the picture left out, and the briefing
/// then says plainly that the screen is unchanged since the last picture.
public struct FrameGate: Equatable, Sendable {
    /// Freefall's threshold for the mean difference, on a 0–255 scale. Below
    /// it a frame is the same frame: a caret, a clock, compression noise.
    public static let meanThreshold = 1.5
    /// Or this share of cells changed outright. A ticked checkbox moves the
    /// mean by almost nothing and four cells by a lot; at 128x80, one cell in
    /// two thousand is six cells.
    public static let changedShareThreshold = 0.0005
    /// A picture older than this is sent again whatever it looks like.
    public static let maxAge: TimeInterval = 300
    /// And one picture stands in for at most this many turns in a row. The
    /// model reads the latest picture best; one three questions back is
    /// further away than it looks.
    public static let maxReuses = 3

    public enum Verdict: String, Equatable, Sendable {
        case reuse
        case off
        case firstInContext
        case newContext
        case reframed
        case controlsChanged
        case pixelsChanged
        case guidance
        case stale

        public var sends: Bool { self != .reuse }
    }

    private struct Sent: Equatable, Sendable {
        let thumbnail: FrameThumbnail
        let frame: CaptureFrame
        let app: String
        let controls: String
        let contextID: UUID
        let at: Date
        var reuses: Int
    }

    private var last: Sent?

    public init() {}

    /// Whether the picture just taken must go up.
    ///
    /// - Parameters:
    ///   - controls: `FrameGate.controls(...)` for this screen.
    ///   - contextID: the backend's context, nil when there is none to speak
    ///     of. See `MenuMemory`, which keys on the same thing for the same
    ///     reason.
    public func verdict(
        thumbnail: FrameThumbnail?, frame: CaptureFrame, app: String, controls: String,
        contextID: UUID?, keepsWholeConversation: Bool, wantsGuidance: Bool,
        enabled: Bool, now: Date = Date()
    ) -> Verdict {
        guard enabled, let thumbnail else { return .off }
        guard let last else { return .firstInContext }
        guard keepsWholeConversation, let contextID, contextID == last.contextID else {
            return .newContext
        }
        guard frame == last.frame, app == last.app else { return .reframed }
        if wantsGuidance { return .guidance }
        if now.timeIntervalSince(last.at) > Self.maxAge || last.reuses >= Self.maxReuses {
            return .stale
        }
        if controls != last.controls { return .controlsChanged }
        let change = thumbnail.difference(from: last.thumbnail)
        if change.mean >= Self.meanThreshold || change.changedShare >= Self.changedShareThreshold {
            return .pixelsChanged
        }
        return .reuse
    }

    /// Records a picture that reached the backend. Called after the send,
    /// with the context read back out of it: a send can replace the process.
    public mutating func sent(
        thumbnail: FrameThumbnail?, frame: CaptureFrame, app: String, controls: String,
        contextID: UUID, now: Date = Date()
    ) {
        guard let thumbnail else {
            last = nil
            return
        }
        last = Sent(
            thumbnail: thumbnail, frame: frame, app: app, controls: controls,
            contextID: contextID, at: now, reuses: 0)
    }

    /// Records a turn that went up leaning on the last picture.
    public mutating func reused() {
        last?.reuses += 1
    }

    /// Forgets the last picture, so the next one goes up whatever it shows.
    public mutating func forget() {
        last = nil
    }

    /// A fingerprint of the controls Goo read, for noticing what pixels miss.
    ///
    /// Positions rounded the way `UIWatcher` rounds them, so a pixel of drift
    /// is not a change and a scroll is. `focus` is the focused element's state
    /// — typing into a field that already has focus changes nothing else.
    public static func controls(windowTitle: String?, elements: [UIElement], focus: String) -> String {
        let list = elements.map {
            "\($0.role):\($0.label):\(Int($0.x / 20)):\(Int($0.y / 20)):\(Int($0.width / 20))"
        }
        return ([windowTitle ?? "", focus] + list).joined(separator: "|")
    }
}
