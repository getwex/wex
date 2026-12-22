import AppKit

extension CanvasController {
    /// The side menu took you to zone `id`: the artifact's `.flash`, a 4pt ring outside the zone's
    /// edge, white at 50%, after .38s, holding, then shrinking into the edge as it fades.
    func wexFlash(zone id: UUID) {
        WexFlash.flash("z" + id.uuidString) { [weak self] in
            guard let self, let zone = model.zone(id) else { return nil }
            let radius = WexCanvas.ZoneStyle(color: zone.color, sub: zone.parent != nil).radius
            return WexFlashRing.show(around: zone.frame, radius: radius, in: surface.zones)
        }
    }

    /// A card the side menu took you to, or a new agent's: the same ring outside its edge (radius 12).
    func wexFlash(card id: UUID) {
        WexFlash.flash("c" + id.uuidString) { [weak self] in
            guard let cardView = self?.view(id), let parent = cardView.superview else { return nil }
            return WexFlashRing.show(around: cardView.frame, radius: 12, in: parent, below: cardView)
        }
    }
}

/// The artifact's flash(el): one ring per pane, zone or card. A flash cuts off that one's ring
/// still playing, and .38s later starts a new one, unless a flash from within those .38s already
/// did (the element's class is on then, so adding it again does nothing).
@MainActor
enum WexFlash {
    private static var lit = Set<String>()
    private static var playing: [String: () -> Void] = [:]

    /// `start` draws the ring and returns how to take it away, or nil when there's nothing to flash.
    static func flash(_ key: String, start: @escaping () -> (() -> Void)?) {
        playing.removeValue(forKey: key)?()
        lit.remove(key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
            guard !lit.contains(key), let stop = start() else { return }
            lit.insert(key)
            playing[key] = stop
        }
    }
}

/// The artifact's `@keyframes flash` on a CAShapeLayer: `box-shadow: 0 0 0 4px` in
/// rgba(232,226,238,.5), held to 60%, then spread and alpha both to 0, with CSS's `ease` on that
/// stretch; 1s.
enum WexFlashBand {
    static func play(_ band: CAShapeLayer, around rect: CGRect, radius: CGFloat, done: @escaping () -> Void) {
        let spread: CGFloat = 4
        band.fillColor = nil
        band.strokeColor = NSColor(srgbRed: 232 / 255, green: 226 / 255, blue: 238 / 255, alpha: 0.5).cgColor
        band.opacity = 0
        let full = path(around: rect, radius: radius, spread: spread)
        let none = path(around: rect, radius: radius, spread: 0)
        let times: [NSNumber] = [0, 0.6, 1]
        let ease = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
        func keys(_ path: String, _ values: [Any]) -> CAKeyframeAnimation {
            let anim = CAKeyframeAnimation(keyPath: path)
            anim.values = values
            anim.keyTimes = times
            anim.timingFunctions = [CAMediaTimingFunction(name: .linear), ease]
            return anim
        }
        let group = CAAnimationGroup()
        group.animations = [
            keys("opacity", [1, 1, 0]),
            keys("lineWidth", [spread, spread, 0]),
            keys("path", [full, full, none]),
        ]
        group.duration = 1
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        band.add(group, forKey: "wexFlash")
        CATransaction.commit()
    }

    /// The band's middle line: `spread / 2` outside the edge, its corners radius + spread / 2.
    private static func path(around rect: CGRect, radius: CGFloat, spread: CGFloat) -> CGPath {
        let corner = radius + spread / 2
        let box = rect.insetBy(dx: -spread / 2, dy: -spread / 2)
        guard corner > 0 else { return CGPath(rect: box, transform: nil) }
        return CGPath(roundedRect: box, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }
}

/// A zone's or a card's flash: a view 4pt bigger than the frame each side (canvas points, so it
/// scales with the zoom), so AppKit places it.
final class WexFlashRing: NSView {
    private let band = CAShapeLayer()

    /// Returns how to take the ring away.
    static func show(around rect: CGRect, radius: CGFloat, in parent: NSView, below sibling: NSView? = nil) -> (() -> Void)? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        let ring = WexFlashRing(frame: rect.insetBy(dx: -4, dy: -4))
        parent.addSubview(ring, positioned: .below, relativeTo: sibling)
        let edge = CGRect(origin: CGPoint(x: 4, y: 4), size: rect.size)
        WexFlashBand.play(ring.band, around: edge, radius: radius) { [weak ring] in
            ring?.removeFromSuperview()
        }
        return { [weak ring] in ring?.removeFromSuperview() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        band.frame = bounds
        layer?.addSublayer(band)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
