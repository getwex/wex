#if os(macOS)
import CoreGraphics
import Testing
@testable import Lostty

@MainActor
struct CanvasDragPanTests {
    let canvas = CGRect(x: 300, y: 0, width: 900, height: 700)

    @Test func thePointerAwayFromTheEdgesDoesntPan() {
        #expect(CanvasDragPan.speed(at: CGPoint(x: 750, y: 350), in: canvas) == .zero)
    }

    @Test func nearerTheEdgeItPansFasterThatWay() {
        let near = CanvasDragPan.speed(at: CGPoint(x: 1180, y: 350), in: canvas)
        let nearer = CanvasDragPan.speed(at: CGPoint(x: 1195, y: 350), in: canvas)
        #expect(near.dx > 0 && nearer.dx > near.dx && near.dy == 0)
        #expect(CanvasDragPan.speed(at: CGPoint(x: 750, y: 10), in: canvas).dy < 0)
    }

    @Test func pastTheEdgeItPansAtFullSpeed() {
        let speed = CanvasDragPan.speed(at: CGPoint(x: 100, y: 900), in: canvas)
        #expect(speed.dx == -CanvasDragPan.fastest && speed.dy == CanvasDragPan.fastest)
    }
}
#endif
