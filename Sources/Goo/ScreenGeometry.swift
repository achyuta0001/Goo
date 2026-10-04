import AppKit

/// The one place that knows how the two coordinate systems on this machine
/// relate to each other.
///
/// macOS has two, and everything Goo does crosses between them. The
/// accessibility tree, ScreenCaptureKit and `CGWarpMouseCursorPosition` all
/// measure from the top-left corner of the primary display, downwards. Cocoa
/// windows measure from the bottom-left, upwards. Flipping between them needs
/// the height of the *primary* display specifically, whatever screen the point
/// happens to be on.
///
/// This existed twice, written slightly differently each time — once for
/// placing the marker and once for driving the pointer — which is how two
/// copies of a conversion drift apart and only one of them gets fixed.
enum ScreenGeometry {
    /// The display whose Cocoa origin is zero.
    ///
    /// `NSScreen.screens.first` is usually this one and is not promised to be:
    /// the array's order follows the display list, not the coordinate space. On
    /// a single screen the two agree, which is exactly why picking the wrong
    /// one is invisible until somebody plugs in a monitor and every marker
    /// lands on the wrong half of the desk.
    static var primary: NSScreen? {
        NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
    }

    private static var flipHeight: CGFloat {
        primary?.frame.maxY ?? 0
    }

    /// A top-left-origin point, as Cocoa would place it.
    static func cocoa(fromTopLeft point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: flipHeight - point.y)
    }

    /// A Cocoa point, in the space the accessibility tree speaks.
    static func topLeft(fromCocoa point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: flipHeight - point.y)
    }

    /// Where the pointer is, measured from the top left.
    static var pointer: CGPoint {
        topLeft(fromCocoa: NSEvent.mouseLocation)
    }
}
