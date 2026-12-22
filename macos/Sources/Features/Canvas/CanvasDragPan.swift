#if os(macOS)
import AppKit

/// Cards dragged near the canvas's edge, or past it: the canvas pans that
/// way, faster the nearer the edge, and the cards stay under the pointer.
@MainActor
final class CanvasDragPan {
    /// How near the edge the pointer starts the pan, in screen points.
    static let band: CGFloat = 48
    /// The fastest pan, in screen points a frame.
    static let fastest: CGFloat = 22

    /// The pan, in screen points a frame (x right, y up), for the pointer at
    /// `point` over a canvas showing `rect`, both in window points.
    static func speed(at point: CGPoint, in rect: CGRect) -> CGVector {
        guard rect.width > 2 * band, rect.height > 2 * band else { return .zero }
        func along(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let depth = value < low + band ? -(low + band - value) : value > high - band ? value - (high - band) : 0
            let share = min(1, abs(depth) / band)
            return (depth < 0 ? -1 : 1) * fastest * share * share
        }
        return CGVector(dx: along(point.x, rect.minX, rect.maxX), dy: along(point.y, rect.minY, rect.maxY))
    }

    let origins: [UUID: CGPoint]
    let start: CGPoint
    var pointer: NSPoint
    private var timer: Timer?

    init(origins: [UUID: CGPoint], start: CGPoint, pointer: NSPoint, tick: @escaping @MainActor () -> Void) {
        self.origins = origins
        self.start = start
        self.pointer = pointer
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}

extension CanvasController {
    /// A move of cards that began at `origins` from `start` (document
    /// points) has the pointer at `pointer` (window points): near the
    /// canvas's edge it pans there until the pointer moves in or the move ends.
    func dragPan(_ origins: [UUID: CGPoint], from start: CGPoint, at pointer: NSPoint) {
        if let pan = dragPanning, pan.origins == origins, pan.start == start {
            pan.pointer = pointer
        } else {
            stopDragPan()
            dragPanning = CanvasDragPan(origins: origins, start: start, pointer: pointer) { [weak self] in self?.dragPanStep() }
        }
    }

    func stopDragPan() {
        dragPanning?.stop()
        dragPanning = nil
    }

    private func dragPanStep() {
        guard let pan = dragPanning, scrollView.drawn == nil else { return }
        let speed = CanvasDragPan.speed(at: pan.pointer, in: surface.convert(surface.bounds, to: nil))
        guard speed != .zero else { return }
        let document = scrollView.document
        let here = document.convert(pan.pointer, from: nil)
        let there = document.convert(NSPoint(x: pan.pointer.x + speed.dx, y: pan.pointer.y + speed.dy), from: nil)
        let origin = scrollView.contentView.bounds.origin
        scrollView.contentView.scroll(to: CGPoint(x: origin.x + there.x - here.x, y: origin.y + there.y - here.y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        let point = document.convert(pan.pointer, from: nil)
        move(pan.origins, by: CGSize(width: point.x - pan.start.x, height: point.y - pan.start.y))
    }
}
#endif
