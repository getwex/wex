#if os(macOS)
import AppKit
import Testing
@testable import Lostty

struct WexCanvasTests {
    @Test func theDotsSitMidCellOnA24ptWorldGrid() {
        let origin = WexCanvas.gridOrigin
        // The view's top-left on the grid's origin: the first dot half a cell in.
        #expect(WexCanvas.firstDot(origin: origin, zoom: 1) == CGPoint(x: 12, y: 12))
        // Panned 20pt right at 100%: it comes 20pt nearer, wrapping round a cell.
        #expect(WexCanvas.firstDot(origin: CGPoint(x: origin.x + 20, y: origin.y), zoom: 1) == CGPoint(x: 16, y: 12))
        // At 50% the cells are 12pt on screen.
        #expect(WexCanvas.firstDot(origin: origin, zoom: 0.5) == CGPoint(x: 6, y: 6))
        #expect(WexCanvas.firstDot(origin: CGPoint(x: origin.x - 2, y: origin.y + 30), zoom: 0.5) == CGPoint(x: 7, y: 3))
    }

    @Test func theGlideFollowsTheArtifactsCurve() {
        // cubic-bezier(.25,.8,.3,1), as a browser computes it.
        #expect(WexCanvas.glideCurve(0) == 0)
        #expect(WexCanvas.glideCurve(1) == 1)
        #expect(abs(WexCanvas.glideCurve(0.1) - 0.3152) < 0.001)
        #expect(abs(WexCanvas.glideCurve(0.25) - 0.6830) < 0.001)
        #expect(abs(WexCanvas.glideCurve(0.5) - 0.9255) < 0.001)
        #expect(CanvasZoom.eased(0.5) == WexCanvas.glideCurve(0.5))
    }

    @Test func zonesAndSubZonesAreFramedAsTheArtifactDrawsThem() {
        let zone = WexCanvas.ZoneStyle(color: .blue, sub: false)
        #expect(zone.borderWidth == 2 && zone.radius == 16 && zone.labelSize == 15)
        #expect(zone.labelOrigin == CGPoint(x: 8, y: -28))
        #expect(zone.fill.alphaComponent == 1)
        let sub = WexCanvas.ZoneStyle(color: .blue, sub: true)
        #expect(sub.borderWidth == 1 && sub.radius == 12 && sub.labelSize == 14)
        #expect(sub.labelOrigin == CGPoint(x: 7, y: -26))
        #expect(abs(sub.border.alphaComponent - 0.55) < 0.001)
        #expect(abs(sub.fill.alphaComponent - 0.07) < 0.001)
    }

    @Test func colorsMixInSRGBAsCSSColorMixDoes() {
        func hex(_ color: NSColor) -> [Int] {
            let rgb = color.usingColorSpace(.sRGB)!
            return [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        // color-mix(in srgb, #4C8DF6 6%, #0C0B0E) and color-mix(in srgb, #4C8DF6 45%, #fff).
        #expect(hex(WexCanvas.ZoneStyle(color: .blue, sub: false).fill) == [16, 19, 28])
        #expect(hex(WexCanvas.ZoneStyle(color: .blue, sub: true).square) == [174, 204, 251])
    }
}
#endif
