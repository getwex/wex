#if os(macOS)
import AppKit
import SwiftUI

/// The canvas's zones, behind every card: the document's first subview,
/// as big as it. Takes clicks only on a zone's edges, so the marquee,
/// card clicks and panning work in a zone as anywhere else. Their labels
/// go in `labels`, over the zones and under every card.
final class CanvasZoneLayer: NSView {
    weak var canvas: CanvasController?
    let labels: CanvasZoneLabelLayer
    private var views: [UUID: CanvasZoneView] = [:]
    private var titles: [UUID: CanvasZoneTitle] = [:]

    override init(frame frameRect: NSRect) {
        labels = CanvasZoneLabelLayer(frame: frameRect)
        super.init(frame: frameRect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    /// Draws `zones` and their labels, projects under their domains,
    /// keeping the views of a zone that's still there (a drag on it goes on).
    func show(_ zones: [CanvasZone]) {
        guard let canvas else { return }
        let ordered = zones.filter { $0.parent == nil } + zones.filter { $0.parent != nil }
        let kept = Set(zones.map(\.id))
        for id in views.keys where !kept.contains(id) {
            views[id] = nil
            titles[id] = nil
        }
        let shown = ordered.map { zone in
            let view = views[zone.id] ?? CanvasZoneView(id: zone.id, canvas: canvas)
            let title = titles[zone.id] ?? CanvasZoneTitle(id: zone.id, canvas: canvas)
            views[zone.id] = view
            titles[zone.id] = title
            // wex: a sub-zone takes its project's color.
            let parent = zone.parent.flatMap { id in zones.first { $0.id == id } }
            let style = WexCanvas.ZoneStyle(color: parent?.color ?? zone.color, sub: parent != nil)
            view.show(zone, style: style)
            title.show(zone, style: style)
            return (view: view, title: title)
        }
        if subviews != shown.map(\.view) { subviews = shown.map(\.view) }
        if labels.subviews != shown.map(\.title) { labels.subviews = shown.map(\.title) }
    }

    func showSettings(_ id: UUID) {
        titles[id]?.label.showSettings()
    }
}

/// The zones' labels: the document's second subview, over the zones and
/// under every card, as big as it. Takes clicks only on a label.
final class CanvasZoneLabelLayer: NSView {
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

final class CanvasZoneView: NSView {
    private var handles: [CardEdgeHandle] = []
    private var isDomain = false
    /// The border as a stroked path, not the layer's border, which snaps to whole pixels:
    /// a browser draws wex's 2pt at 60% as 2.4px.
    private let edge = CAShapeLayer()
    private var style: WexCanvas.ZoneStyle?

    init(id: UUID, canvas: CanvasController) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .circular
        edge.fillColor = nil
        layer?.addSublayer(edge)
        for edges in CanvasModel.handleEdges {
            let handle = CardEdgeHandle(
                edges: edges,
                frame: { [weak canvas] in canvas?.model.zone(id)?.frame },
                resize: { [weak canvas] frame in canvas?.setZoneFrame(frame, of: id) },
                hold: { [weak canvas] holding in canvas?.holdZoneResize(holding) })
            handles.append(handle)
            addSubview(handle)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    /// wex's zone frame (`WexCanvas.ZoneStyle`).
    func show(_ zone: CanvasZone, style: WexCanvas.ZoneStyle) {
        isDomain = zone.parent != nil
        frame = zone.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = style.radius
        layer?.backgroundColor = style.fill.cgColor
        edge.strokeColor = style.border.cgColor
        edge.lineWidth = style.borderWidth
        CATransaction.commit()
        self.style = style
        needsLayout = true
    }

    override func layout() {
        super.layout()
        for handle in handles { handle.frame = CanvasModel.handleFrame(for: handle.edges, in: bounds) }
        guard let style else { return }
        // Stroked down the middle of the CSS border box: inset half its width, the corner too.
        let half = style.borderWidth / 2, rect = bounds.insetBy(dx: half, dy: half)
        guard rect.width > 0, rect.height > 0 else { return }
        let corner = max(0, min(style.radius - half, rect.width / 2, rect.height / 2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edge.frame = bounds
        edge.path = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        CATransaction.commit()
    }
}

/// A zone's label above its top edge, as wex draws it
/// (`WexCanvas.ZoneStyle`): its square and name only, as tall as the label
/// and no wider than the zone. Only the label takes clicks.
final class CanvasZoneTitle: NSView {
    let label: CanvasZoneLabel

    init(id: UUID, canvas: CanvasController) {
        label = CanvasZoneLabel(id: id, canvas: canvas)
        super.init(frame: .zero)
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    /// A sub-zone shows its own name alone, without its project's.
    func show(_ zone: CanvasZone, style: WexCanvas.ZoneStyle) {
        label.show(zone.shownName, style: style)
        let origin = style.labelOrigin
        frame = CGRect(
            x: zone.frame.minX + origin.x, y: zone.frame.minY + origin.y,
            width: max(0, zone.frame.width - origin.x), height: label.pillSize.height)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = label.pillSize
        label.frame = CGRect(x: 0, y: 0, width: min(size.width, bounds.width), height: size.height)
    }
}

/// A zone's name after a square of its color, as wex draws it. Dragging it
/// moves the zone and everything in it; a click opens its settings, a
/// right-click its menu.
extension NSView {
    /// The zone label this view is, or is in.
    var zoneLabel: CanvasZoneLabel? {
        self as? CanvasZoneLabel ?? superview?.zoneLabel
    }
}

final class CanvasZoneLabel: NSView {
    let id: UUID
    private weak var canvas: CanvasController?
    private var text = NSAttributedString()
    private var style: WexCanvas.ZoneStyle?
    /// Where a drag started on the document, and how far the zone has
    /// been allowed to follow it.
    private var drag: (start: CGPoint, allowed: CGSize, moved: Bool)?
    private var settings: NSPopover?

    init(id: UUID, canvas: CanvasController) {
        self.id = id
        self.canvas = canvas
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func show(_ name: String, style: WexCanvas.ZoneStyle) {
        guard name != text.string || style != self.style else { return }
        self.style = style
        text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: style.labelSize, weight: .semibold),
            .foregroundColor: WexCanvas.labelText,
        ])
        needsDisplay = true
        superview?.needsLayout = true
    }

    /// The square: .8em, rounded .24em, 8pt before the name.
    private var square: CGFloat { (style?.labelSize ?? 15) * 0.8 }
    private static let squareGap: CGFloat = 8

    var pillSize: NSSize {
        NSSize(width: (square + Self.squareGap + text.size().width).rounded(.up), height: style?.labelHeight ?? 21)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let style else { return }
        let box = CGRect(x: 0, y: (bounds.height - square) / 2, width: square, height: square)
        style.square.setFill()
        NSBezierPath(roundedRect: box, xRadius: square * 0.3, yRadius: square * 0.3).fill()
        // Centered in the row: a browser snaps the name's baseline to whole pixels, so
        // it lands within half a pixel of this either way.
        let size = text.size(), left = square + Self.squareGap
        text.draw(with: CGRect(
            x: left, y: (bounds.height - size.height) / 2, width: max(0, bounds.width - left), height: size.height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard let point = documentPoint(event) else { return }
        drag = (point, .zero, false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let canvas, var drag, let point = documentPoint(event) else { return }
        let delta = CGSize(width: point.x - drag.start.x, height: point.y - drag.start.y)
        let zoom = enclosingScrollView?.magnification ?? 1
        guard drag.moved || hypot(delta.width, delta.height) * zoom >= CanvasController.clickWobble else { return }
        drag.moved = true
        NSCursor.closedHand.setIfNeeded()
        if canvas.previewZoneMove(id, by: delta) { drag.allowed = delta }
        self.drag = drag
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        self.drag = nil
        guard drag.moved else {
            showSettings()
            return
        }
        canvas?.moveZone(id, by: drag.allowed)
        window?.invalidateCursorRects(for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        zoneMenu()
    }

    private func zoneMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [
            ("Zone Settings…", #selector(showSettings)),
            ("Zoom to Zone", #selector(zoomToZone)),
            ("Remove Zone", #selector(removeZone)),
        ] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        canvas?.orcaAddPastSessions(to: menu, zone: id)
        return menu
    }

    @objc func showSettings() {
        guard let canvas, let zone = canvas.model.zone(id) else { return }
        if let settings, settings.isShown {
            settings.close()
            return
        }
        let id = id
        let popover = NSPopover()
        // Not transient: a folder picker opened from it mustn't close it.
        popover.behavior = .semitransient
        let host = NSHostingController(rootView: CanvasZoneSettings(
            zone: zone,
            project: zone.parent.flatMap { canvas.model.zone($0) },
            members: canvas.memberTitles(of: id),
            update: { [weak canvas] change in canvas?.updateZone(id, change) },
            zoomToZone: { [weak self] in self?.zoomToZone() },
            remove: { [weak self] in self?.removeZone() }))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
        settings = popover
    }

    @objc private func zoomToZone() {
        settings?.close()
        canvas?.zoomToZone(id)
    }

    @objc private func removeZone() {
        settings?.close()
        canvas?.removeZone(id)
    }

    private func documentPoint(_ event: NSEvent) -> CGPoint? {
        enclosingScrollView?.documentView?.convert(event.locationInWindow, from: nil)
    }
}

extension CanvasZone {
    /// Its name on the canvas, as the side menu shows it: "Untitled" when cleared.
    var shownName: String { name.isEmpty ? "Untitled" : name }
}

extension CanvasZone.Color {
    /// A caption's text on the zone's faint fill: the tint lightened on the
    /// dark canvas, the pill's shade on the light one.
    func caption(dark: Bool) -> NSColor {
        dark ? tint.blended(withFraction: 0.4, of: .white) ?? tint : pill
    }

    var tint: NSColor {
        switch self {
        case .blue: Self.rgb(90, 150, 250)
        case .green: Self.rgb(70, 190, 120)
        case .orange: Self.rgb(232, 150, 70)
        case .purple: Self.rgb(150, 125, 255)
        case .pink: Self.rgb(235, 110, 175)
        case .teal: Self.rgb(45, 190, 192)
        case .yellow: Self.rgb(235, 190, 60)
        case .red: Self.rgb(235, 95, 90)
        }
    }

    /// The label's pill: a shade dark enough for white text.
    var pill: NSColor {
        switch self {
        case .blue: Self.rgb(0x2F, 0x63, 0xC4)
        case .green: Self.rgb(0x23, 0x78, 0x4A)
        case .orange: Self.rgb(0xA6, 0x5A, 0x17)
        case .purple: Self.rgb(0x6B, 0x4F, 0xD8)
        case .pink: Self.rgb(0xA8, 0x36, 0x7A)
        case .teal: Self.rgb(0x1D, 0x7F, 0x81)
        case .yellow: Self.rgb(0x8C, 0x6A, 0x0C)
        case .red: Self.rgb(0xB0, 0x36, 0x32)
        }
    }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }
}
#endif
