import Foundation

/// How the picture Goo sent relates to the screen it came from.
///
/// The two had drifted apart. The picture is the focused window, cropped to it
/// and scaled down so the upload does not dominate the round trip; the
/// coordinates handed to the model, and asked back from it, were global screen
/// points. So the model was reading a picture whose top-left corner is the
/// window's, at around six tenths of life size, and answering in a space with a
/// different origin and a different scale.
///
/// When the control was in the list it copied the number across and landed on
/// it. When it was not — a canvas, a view the accessibility tree does not
/// reach, a control it could see but Goo could not offer — it estimated from
/// the picture, in the picture's own pixels, and the marker went wherever those
/// numbers happened to fall on the screen. Which is the whole of "it pointed at
/// something else".
///
/// One space fixes it, and the picture's is the one to keep: it is the only
/// space the model can actually see.
public struct CaptureFrame: Equatable, Sendable {
    /// Where the picture's top-left corner sits on screen, in screen points
    /// with the origin at the top left of the primary display.
    public let originX: Double
    public let originY: Double
    /// Picture pixels per screen point.
    public let scale: Double
    /// The picture itself.
    public let width: Double
    public let height: Double

    /// Whether this is the whole display rather than one window.
    ///
    /// The briefing said "showing the focused window" either way, which is a
    /// plain falsehood half the time — and the half where the model is looking
    /// at every window the user has open and being told it is looking at one.
    public let showsWholeDisplay: Bool

    public init(
        originX: Double, originY: Double, scale: Double,
        width: Double, height: Double, showsWholeDisplay: Bool = false
    ) {
        self.showsWholeDisplay = showsWholeDisplay
        self.originX = originX
        self.originY = originY
        self.scale = max(0.0001, scale)
        self.width = width
        self.height = height
    }

    /// A screen point, as it appears in the picture.
    public func toPicture(x: Double, y: Double) -> (x: Double, y: Double) {
        ((x - originX) * scale, (y - originY) * scale)
    }

    /// A point in the picture, back on the screen.
    public func toScreen(x: Double, y: Double) -> (x: Double, y: Double) {
        (originX + x / scale, originY + y / scale)
    }

    /// Whether a point in the picture is actually within it. A model asked for
    /// picture coordinates occasionally answers in screen ones anyway, and the
    /// giveaway is a number that falls outside a picture this size.
    public func contains(x: Double, y: Double) -> Bool {
        x >= 0 && y >= 0 && x <= width && y <= height
    }

    /// Works out the frame for a capture before it is taken.
    ///
    /// Small piece of arithmetic, and the whole coordinate system rests on it:
    /// every position Goo gives the model and every marker it reads back passes
    /// through this scale. It was computed inside the capture, where nothing
    /// could reach it, and the class of bug it produces — everything off by a
    /// constant factor, or by the window's origin — was the hardest thing to
    /// find today.
    ///
    /// - Parameters:
    ///   - origin: the top-left of what is being captured, in screen points.
    ///   - size: how big it is, in screen points.
    ///   - maxWidth: the widest the picture may be.
    public static func forCapture(
        origin: (x: Double, y: Double), size: (width: Double, height: Double),
        maxWidth: Double, wholeDisplay: Bool
    ) -> CaptureFrame {
        // Never enlarged. A window narrower than the limit is sent at life size,
        // because scaling it up costs bytes and adds nothing to see.
        let scale = min(1, maxWidth / max(1, size.width))
        return CaptureFrame(
            originX: origin.x, originY: origin.y, scale: scale,
            width: (size.width * scale).rounded(),
            height: (size.height * scale).rounded(),
            showsWholeDisplay: wholeDisplay)
    }

    /// Reads a marker the model wrote, in whichever space it actually used.
    ///
    /// Asking for one space and being given the other is not a hypothetical:
    /// the elements are listed in picture coordinates, but a window near the
    /// top left of a large screen has screen coordinates that are perfectly
    /// plausible picture ones. Preferring the picture reading, and falling back
    /// to the screen reading only when the picture one lands outside the
    /// picture, gets both cases right without asking the model to be careful.
    public func screenPoint(fromModel x: Double, _ y: Double) -> (x: Double, y: Double) {
        contains(x: x, y: y) ? toScreen(x: x, y: y) : (x, y)
    }

    /// The screen rectangle for a top-left corner and extents the model
    /// measured on the picture.
    ///
    /// `x` and `y` are the rectangle's top-left corner, because that is what
    /// the model writes. This read it as the centre, and the two agree only
    /// on a rectangle with no height: a live `--marktest` asked for a
    /// 935x490 region at 150,55 — the terminal's output area — and had its
    /// top pulled 337 points above the picture and clamped flat against the
    /// edge, while the 12-point prompt line beside it landed 8 points out and
    /// looked fine. The error is half the height, so the marks it ruins are
    /// the large ones, which is to say every mark on a canvas — the case
    /// marks exist for.
    ///
    /// Clamped to the capture, because a rectangle bigger than the picture is
    /// a mis-measurement rather than a request to outline the display. The
    /// corner goes through `screenPoint`, so a mark outside the picture is
    /// read as screen coordinates exactly as a point would be — and its
    /// extents are left unscaled too, since a model answering in screen
    /// space was never describing picture pixels to begin with.
    public func screenRect(fromModel x: Double, _ y: Double,
                           _ w: Double, _ h: Double)
        -> (x: Double, y: Double, width: Double, height: Double) {
        let (cornerX, cornerY) = screenPoint(fromModel: x, y)
        let inPicture = contains(x: x, y: y)
        let sw = inPicture ? w / scale : w
        let sh = inPicture ? h / scale : h
        var left = cornerX
        var top = cornerY

        guard inPicture else { return (left, top, sw, sh) }

        var right = left + sw
        var bottom = top + sh

        let minX = originX
        let minY = originY
        let maxX = originX + width / scale
        let maxY = originY + height / scale
        left = min(max(left, minX), maxX)
        right = min(max(right, minX), maxX)
        top = min(max(top, minY), maxY)
        bottom = min(max(bottom, minY), maxY)
        return (left, top, right - left, bottom - top)
    }
}
