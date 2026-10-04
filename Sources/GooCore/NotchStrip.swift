import CoreGraphics
import Foundation

/// How wide the strip beside the notch has to be, and what it says.
///
/// The strip was a fixed 560 points whatever was in it, which is most of the
/// top of a laptop display painted black to hold the word "Thinking". It is
/// supposed to be the smallest thing that can tell you what Goo is doing.
///
/// The width has to be symmetric around the notch, because the notch is a real
/// hole in the screen and the card has to line up with it. So both wings are
/// the size the larger one needs, and the way to keep the strip small is to
/// keep the caption short rather than to shrink one side.
public enum NotchStrip {
    /// Room for the stop button, the glyph, and the gutter between them, which
    /// is the least either wing can be.
    public static let minWing: CGFloat = 54
    /// Past this the strip is a bar across the screen again. Text longer than
    /// this truncates instead.
    public static let maxWing: CGFloat = 150
    /// Space between the text and the edges either side of it.
    public static let gutter: CGFloat = 22

    /// Width is quantised so that a caption growing a word at a time — which is
    /// what dictation looks like — does not make the strip breathe in and out
    /// on every syllable.
    static let step: CGFloat = 40

    /// How wide one wing must be to hold text of this width.
    public static func wing(forTextWidth width: CGFloat) -> CGFloat {
        guard width > 0 else { return minWing }
        let stepped = ((width + gutter) / step).rounded(.up) * step
        return min(maxWing, max(minWing, stepped))
    }

    /// The whole strip: the notch itself with a wing either side.
    public static func cardWidth(notchWidth: CGFloat, textWidth: CGFloat) -> CGFloat {
        notchWidth + 2 * wing(forTextWidth: textWidth)
    }

    /// The tail of a caption, which is the part worth reading.
    ///
    /// A live transcript grows from the left, so its beginning scrolls out of
    /// interest while the newest words are the ones being said now. Cutting to
    /// the tail also bounds what has to be measured and drawn.
    /// The limit is what a wing at its widest can actually show. Keeping more
    /// than that only moves the truncation from here into the drawing, where it
    /// happens silently and the measurement no longer matches what is on screen.
    public static func caption(_ raw: String, limit: Int = 24) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return "…" + String(trimmed.suffix(limit))
    }
}
