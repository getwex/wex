import AppKit

/// The wex canvas, from the artifact's `.canvas`, `.grid`, `.zone`, `apply`, `zoomAt` and the
/// canvas's mouse and wheel handlers: its dots, zoom, glide curve and zone frames.
enum WexCanvas {
    static let background = NSColor(losttyHex: 0x0C0B0E)

    /// `radial-gradient(circle,#26222c 1.2px,transparent 1.3px)` on a 24pt world grid: the dots
    /// spread and gather with the zoom but stay 1.2pt on screen.
    static let dot = NSColor(losttyHex: 0x26222C)
    static let dotRadius: CGFloat = 1.2
    static let dotFade: CGFloat = 1.3
    static let gridStep: CGFloat = 24
    /// The grid's world origin: where the first cards go, as the artifact's (0, 0).
    static let gridOrigin = CanvasModel.middle

    static let minZoom: CGFloat = 0.15
    static let maxZoom: CGFloat = 1.5

    /// A press on the bare canvas that moves less than this is a tap.
    static let tapSlop: CGFloat = 4

    /// A new agent's card has room for its terminal; shells keep the smaller default.
    static let agentCardSize = CGSize(width: 740, height: 700)

    /// Where the first dot sits on screen, 0 ≤ x, y < the dots' spacing, when the view shows
    /// the document from `origin` at `zoom`. Each dot is in the middle of its 24pt cell.
    static func firstDot(origin: CGPoint, zoom: CGFloat) -> CGPoint {
        let gap = gridStep * zoom
        func first(_ start: CGFloat, _ anchor: CGFloat) -> CGFloat {
            let screen = (anchor + gridStep / 2 - start) * zoom
            let rest = screen.truncatingRemainder(dividingBy: gap)
            return rest < 0 ? rest + gap : rest
        }
        return CGPoint(x: first(origin.x, gridOrigin.x), y: first(origin.y, gridOrigin.y))
    }

    /// `zoomAt(Math.exp(-e.deltaY*.01))` for a ⌃- or ⌘-scroll. A browser's deltaY is the
    /// scroll's own delta reversed, 40px a wheel click.
    static func scrollZoomFactor(_ event: NSEvent) -> CGFloat {
        let deltaY = -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : wheelClick)
        return exp(-deltaY * 0.01)
    }

    /// How far a mouse wheel's click pans, in screen points, as a browser scrolls it.
    static let wheelClick: CGFloat = 40

    /// The glide's curve, cubic-bezier(.25,.8,.3,1): its progress at `time` (0…1).
    static func glideCurve(_ time: Double) -> Double {
        bezier(time, x1: 0.25, y1: 0.8, x2: 0.3, y2: 1)
    }

    /// A CSS cubic-bezier timing function at `time`, solved for x by Newton's method,
    /// falling back to bisection.
    static func bezier(_ time: Double, x1: Double, y1: Double, x2: Double, y2: Double) -> Double {
        let time = min(max(time, 0), 1)
        func curve(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            3 * (1 - s) * (1 - s) * s * p1 + 3 * (1 - s) * s * s * p2 + s * s * s
        }
        func slope(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            3 * (1 - s) * (1 - s) * p1 + 6 * (1 - s) * s * (p2 - p1) + 3 * s * s * (1 - p2)
        }
        var s = time
        for _ in 0..<8 {
            let error = curve(s, x1, x2) - time
            let d = slope(s, x1, x2)
            if abs(error) < 1e-7 { return curve(s, y1, y2) }
            if abs(d) < 1e-6 { break }
            s -= error / d
        }
        var low = 0.0, high = 1.0
        s = time
        for _ in 0..<40 {
            let x = curve(s, x1, x2)
            if abs(x - time) < 1e-7 { break }
            if x < time { low = s } else { high = s }
            s = (low + high) / 2
        }
        return curve(s, y1, y2)
    }

    /// A zone's frame as `drawWorld` draws it, in world points.
    struct ZoneStyle: Equatable {
        var border: NSColor
        var fill: NSColor
        var borderWidth: CGFloat
        var radius: CGFloat
        /// The label row: its font size, and its top-left from the frame's outer top-left.
        var labelSize: CGFloat
        var labelOrigin: CGPoint
        var square: NSColor

        /// A zone (`color` its own) or a sub-zone (`color` its parent's).
        init(color: CanvasZone.Color, sub: Bool) {
            let zone = WexTheme.nsZone(color)
            if sub {
                border = zone.withAlphaComponent(0.55)
                fill = zone.withAlphaComponent(0.07)
                borderWidth = 1
                radius = 12
                labelSize = 14
                square = WexCanvas.mix(zone, 0.45, .white)
            } else {
                border = zone
                fill = WexCanvas.mix(zone, 0.06, WexCanvas.background)
                borderWidth = 2
                radius = 16
                labelSize = 15
                square = zone
            }
            // `.zl` sits at top -30 (a sub-zone's -27), left 6, from inside the border.
            labelOrigin = CGPoint(x: borderWidth + 6, y: borderWidth - (sub ? 27 : 30))
        }

        /// The label row's height: the page's line height, 1.35.
        var labelHeight: CGFloat { labelSize * 1.35 }
    }

    /// CSS `color-mix(in srgb, a share, b)`: mixed channel by channel in sRGB.
    static func mix(_ a: NSColor, _ share: CGFloat, _ b: NSColor) -> NSColor {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return a }
        func channel(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * share + y * (1 - share) }
        return NSColor(srgbRed: channel(a.redComponent, b.redComponent), green: channel(a.greenComponent, b.greenComponent),
                       blue: channel(a.blueComponent, b.blueComponent), alpha: 1)
    }

    /// The label's name: `#F4F1F6`.
    static let labelText = NSColor(losttyHex: 0xF4F1F6)
}

/// A press on the bare canvas: dragging pans it 1:1 with the pointer (drawn there as a
/// trackpad pan is, scrolled there on release), under the closed hand only while it drags;
/// a press that moves less than `tapSlop` is a tap.
@MainActor
struct WexCanvasPan {
    private let start: NSPoint
    private let origin: CGPoint
    private let zoom: CGFloat

    init(_ event: NSEvent, in scrollView: CanvasScrollView) {
        start = event.locationInWindow
        origin = scrollView.shownRect.origin
        zoom = scrollView.shownZoom
    }

    func dragged(_ event: NSEvent, in scrollView: CanvasScrollView) {
        // The window's y goes up, the document's down.
        let dx = event.locationInWindow.x - start.x, dy = event.locationInWindow.y - start.y
        scrollView.draw(at: (CGPoint(x: origin.x - dx / zoom, y: origin.y + dy / zoom), zoom))
        NSCursor.closedHand.set()
    }

    /// Settles the pan; true when it was a tap.
    func ended(_ event: NSEvent, in scrollView: CanvasScrollView) -> Bool {
        scrollView.settleDrawn()
        NSCursor.arrow.set()
        return hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) < WexCanvas.tapSlop
    }
}

extension CanvasController {
    /// The view with none saved, as the artifact's first (`view={x:-80,y:-80,z:.6}`): 60%, the
    /// first zone's corner (or, with no zone, the grid's origin) 80pt in from the top left.
    var wexFirstView: (center: CGPoint, zoom: CGFloat) {
        let zoom: CGFloat = 0.6
        let corner = model.zones.first { $0.parent == nil }?.frame.origin ?? WexCanvas.gridOrigin
        let size = scrollView.contentView.frame.size
        return (CGPoint(x: corner.x - 80 + size.width / zoom / 2, y: corner.y - 80 + size.height / zoom / 2), zoom)
    }
}
