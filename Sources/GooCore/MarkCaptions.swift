import CoreGraphics
import Foundation

/// Where a set of mark captions sit.
///
/// Each caption used to be placed knowing only about its own mark: above it,
/// flipped below when the screen edge was in the way, clamped sideways. That is
/// enough for one mark and wrong for a set, in two ways that were both
/// photographed in a `--liveask` frame. Two marks close together got two
/// captions in the same place, one on top of the other, so neither could be
/// read. And "the screen edge" was the display's own edge, while the menu bar
/// sits twenty-five points inside it — so a mark near the top of a window put
/// its caption over the menu bar, which is both unreadable and the one strip of
/// the screen Goo should never cover.
///
/// Placed as a set, in GooCore, for the reason `OrbDock` and `OrbGeometry` are
/// here: it is arithmetic about rectangles, it has properties worth asserting,
/// and checking it on screen costs a machine with a display and a pair of eyes.
public enum MarkCaptions {
    /// Between a caption and its mark, and between two captions.
    private static let gap: CGFloat = 6

    /// How far a caption will be pushed away from its own mark to find room.
    /// Two rows either side; past that the set is denser than the screen and
    /// something has to overlap.
    private static let rows = 2

    /// One caption waiting to be placed.
    public struct Caption: Equatable {
        /// The mark it belongs to, in the same space as `usable`. A mark that
        /// resolved to no rectangle is a zero-size rect at its point, which
        /// anchors a caption just as well.
        public let anchor: CGRect
        public let size: CGSize

        public init(anchor: CGRect, size: CGSize) {
            self.anchor = anchor
            self.size = size
        }
    }

    /// The frame for each caption, in the order they were given.
    ///
    /// - Parameter usable: the part of the screen a caption may occupy, in the
    ///   view's own coordinates — the screen's visible frame, so the menu bar
    ///   and the Dock are already out of it.
    ///
    /// Earlier captions win. They are numbered in the order the model wrote
    /// them and the answer refers to them by number, so caption 1 goes where
    /// caption 1 belongs and the later ones move.
    public static func place(_ captions: [Caption], in usable: CGRect) -> [CGRect] {
        // Every mark's own rectangle is an obstacle as well. A caption laid
        // over the box it is naming hides the control the user was told to
        // look at, which is worse than a caption that has moved.
        let shapes = captions.map(\.anchor)

        var placed: [CGRect] = []
        for (index, caption) in captions.enumerated() {
            // A key path cannot address a tuple element, so this is the
            // longhand form of `map(\.element)`.
            let others = shapes.enumerated()
                .filter { $0.offset != index && !$0.element.isEmpty }
                .map { $0.element }
            let taken = placed + others
            let candidates = self.candidates(for: caption, in: usable)
            let frame = candidates.first { candidate in
                !taken.contains { $0.intersects(candidate.insetBy(dx: -gap, dy: -gap)) }
            }
            // Nothing clear anywhere: take the first choice rather than
            // dropping the caption. A caption on top of another is hard to
            // read; a mark the answer numbers and the screen never shows is
            // the user being told to look at nothing.
            placed.append(frame ?? candidates[0])
        }
        return placed
    }

    /// Where one caption would go, in order of preference: directly above its
    /// mark, directly below it, then a row further out each way.
    ///
    /// Every one of them is already inside `usable`, so a caption cannot be
    /// pushed off the screen or over the menu bar looking for room.
    private static func candidates(for caption: Caption, in usable: CGRect) -> [CGRect] {
        let size = caption.size
        let step = size.height + gap

        // Sideways first, and the same for every candidate: the caption starts
        // at its mark's left edge and slides back inside the usable width. A
        // caption wider than the screen starts at the left edge and truncates,
        // which `MarkCanvas` already asks for.
        let x = size.width >= usable.width
            ? usable.minX
            : min(max(caption.anchor.minX, usable.minX), usable.maxX - size.width)

        func frame(_ y: CGFloat) -> CGRect {
            CGRect(x: x, y: y, width: size.width, height: size.height)
        }
        func fits(_ y: CGFloat) -> Bool {
            y >= usable.minY && y + size.height <= usable.maxY
        }

        let above = caption.anchor.maxY + gap
        let below = caption.anchor.minY - gap - size.height

        // Above, below, then a row further out each way. Only the ones wholly
        // inside the usable area survive, which is what keeps a caption off
        // the menu bar — and what makes a mark at the top of the screen flip
        // below its own box rather than being slid down over it.
        var ys: [CGFloat] = []
        for row in 0...rows {
            ys.append(above + step * CGFloat(row))
            ys.append(below - step * CGFloat(row))
        }
        var frames = ys.filter(fits).map(frame)

        // A mark with room on neither side of it — a box as tall as the
        // screen, or a caption taller than what is left of it — would leave
        // that list empty and the caption unplaced. So the last resort is the
        // usable edge nearest where the caption wanted to be, which is inside
        // by construction.
        let clamped = min(max(above, usable.minY), max(usable.minY, usable.maxY - size.height))
        if !frames.contains(where: { $0.minY == clamped }) {
            frames.append(frame(clamped))
        }
        return frames
    }
}
