import AppKit
import QuartzCore

/// wex's canvas background: #0C0B0E and a dot every 24 world points, so the dots spread and
/// gather as the canvas zooms and move with it as it pans, each 1.2pt on screen at any zoom
/// (the artifact's `.grid`). One row of dots is a picture, repeated down the view by a
/// replicator: a pan only moves it, a zoom redraws the one row.
final class WexCanvasGrid: NSView {
    weak var scrollView: CanvasScrollView?
    private let rows = CAReplicatorLayer()
    private let row = CALayer()
    /// What the row was drawn for.
    private var drawn: (gap: CGFloat, columns: Int, scale: CGFloat)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        rows.anchorPoint = .zero
        row.anchorPoint = .zero
        rows.addSublayer(row)
        layer?.addSublayer(rows)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = WexCanvas.background.cgColor
        drawn = nil
        update()
    }

    override func layout() {
        super.layout()
        update()
    }

    /// The canvas panned or zoomed: the dots follow it.
    func update() {
        guard let scrollView, bounds.width > 0, bounds.height > 0 else { return }
        let zoom = scrollView.shownZoom
        let gap = WexCanvas.gridStep * zoom
        let scale = window?.backingScaleFactor ?? 2
        let fade = WexCanvas.dotFade
        // One column and row of dots start off the view, so a pan never shows an edge.
        let columns = Int((bounds.width / gap).rounded(.up)) + 2
        let count = Int((bounds.height / gap).rounded(.up)) + 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The row in whole pixels, so its picture is shown 1:1, not squeezed into its bounds.
        let size = CGSize(width: ((CGFloat(columns - 1) * gap + 2 * fade) * scale).rounded(.up) / scale,
                          height: (2 * fade * scale).rounded(.up) / scale)
        if drawn?.gap != gap || drawn?.columns != columns || drawn?.scale != scale {
            row.contents = picture(gap: gap, columns: columns, size: size, scale: scale)
            row.contentsScale = scale
            row.bounds = CGRect(origin: .zero, size: size)
            drawn = (gap, columns, scale)
        }
        let flipped = layer?.isGeometryFlipped == true
        rows.instanceCount = count
        rows.instanceTransform = CATransform3DMakeTranslation(0, flipped ? gap : -gap, 0)
        let first = WexCanvas.firstDot(origin: scrollView.shownRect.origin, zoom: zoom)
        let top = first.y - gap - size.height / 2
        rows.position = CGPoint(x: first.x - gap - fade, y: flipped ? top : bounds.height - top - size.height)
        CATransaction.commit()
    }

    /// One row of dots, `gap` apart, the first `fade` in from the left, halfway down.
    private func picture(gap: CGFloat, columns: Int, size: CGSize, scale: CGFloat) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let color = WexCanvas.dot.cgColor
        let fade = WexCanvas.dotFade
        guard let context = CGContext(
            data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)),
            bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info),
            let gradient = CGGradient(
                colorsSpace: space, colors: [color, color, color.copy(alpha: 0) ?? color] as CFArray,
                locations: [0, WexCanvas.dotRadius / fade, 1])
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        for column in 0..<columns {
            let middle = CGPoint(x: fade + CGFloat(column) * gap, y: size.height / 2)
            context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                       endRadius: fade, options: [])
        }
        return context.makeImage()
    }
}
