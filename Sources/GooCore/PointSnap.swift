import Foundation

/// Puts the model's marker on a real control.
///
/// The model is given every control's exact position and asked to copy the one
/// it means. Mostly it does. But it is reading a picture as well as a list, and
/// when the two disagree it sometimes writes down where the thing *looks* like
/// it is — a few points off, or the icon inside the button rather than the
/// button. A marker that lands beside a control is worse than useless: the
/// user looks where they are told and there is nothing there.
///
/// Everything needed to fix it is already to hand. Goo knows where the controls
/// are; the model has named the one it means. Nudging the marker onto that
/// control costs nothing and cannot make the aim worse.
public enum PointSnap {
    /// The three tiers, with the answer handed back rather than applied:
    /// what the model called it, then what the marker landed inside, then
    /// whatever was close enough to have been meant.
    static func chosen(
        for tag: Mark, among allElements: [UIElement], within: Double
    ) -> UIElement? {
        // Some things Goo can name but not place: a menu item reports a zero
        // frame while its menu is closed.
        let elements = allElements.filter { $0.width > 0 && $0.height > 0 }
        guard !elements.isEmpty else { return nil }

        // What the model called it beats where it put it. The label is copied
        // from the list, so it identifies a row exactly; the coordinates are
        // retyped, and retyping is where digits go missing.
        let named = elements.filter {
            $0.label.caseInsensitiveCompare(tag.label) == .orderedSame
        }
        if let best = nearest(to: tag, among: named) { return best }

        // Otherwise the control the marker landed inside.
        let containing = elements.filter {
            tag.x >= $0.x && tag.x <= $0.x + $0.width
                && tag.y >= $0.y && tag.y <= $0.y + $0.height
        }
        if let best = nearest(to: tag, among: containing) { return best }

        // Otherwise whatever is close enough to have been meant.
        guard let closest = nearest(to: tag, among: elements),
              distance(tag, closest) <= within
        else { return nil }
        return closest
    }

    /// Where a mark ends up, and how big it is.
    ///
    /// - Parameter mark: **already in screen space.** The caller converts the
    ///   model's picture coordinates through `CaptureFrame` first, exactly as
    ///   pointing has always done.
    public static func resolve(
        _ mark: Mark, to allElements: [UIElement], within: Double = 48
    ) -> ResolvedMark {
        if let element = chosen(for: mark, among: allElements, within: within) {
            // Accessibility knows exactly where this is and exactly how big.
            // The model retyped its numbers from a picture; this did not.
            let (cx, cy) = element.center
            return ResolvedMark(
                mark: Mark(x: cx, y: cy,
                           width: element.width, height: element.height,
                           shape: mark.shape, label: mark.label),
                rect: MarkRect(x: element.x, y: element.y,
                               width: element.width, height: element.height),
                source: .accessibility)
        }
        guard let w = mark.width, let h = mark.height, w > 0, h > 0 else {
            return ResolvedMark(mark: mark, rect: nil, source: .none)
        }
        return ResolvedMark(
            mark: mark,
            rect: MarkRect(x: mark.x - w / 2, y: mark.y - h / 2,
                           width: w, height: h),
            source: .extents)
    }

    /// When a label names several controls — a row of cells reading "Open" —
    /// the nearest is the one the model was looking at.
    private static func nearest(to tag: Mark, among elements: [UIElement]) -> UIElement? {
        elements.min { distance(tag, $0) < distance(tag, $1) }
    }

    private static func distance(_ tag: Mark, _ element: UIElement) -> Double {
        let (cx, cy) = element.center
        return ((tag.x - cx) * (tag.x - cx) + (tag.y - cy) * (tag.y - cy)).squareRoot()
    }
}
