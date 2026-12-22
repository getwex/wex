#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import Lostty

@MainActor
struct CanvasHostingViewTests {
    /// C-01: under the canvas zoom, SwiftUI sits 1:1 with the window over the area it's drawn in, so a
    /// click reaches it where it's drawn (SwiftUI misreads points in a magnified view).
    @Test func swiftUISitsOneToOneWithTheWindowAtEveryZoom() throws {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = NSScrollView(frame: try #require(window.contentView).bounds)
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.1
        scroll.maxMagnification = 4
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 3000, height: 3000))
        scroll.documentView = document
        window.contentView?.addSubview(scroll)
        let view = CanvasHostingView(rootView: Color.gray)
        document.addSubview(view)
        view.frame = NSRect(x: 150, y: 120, width: 300, height: 200)
        let host = try #require(view.subviews.first)

        for zoom in [0.25, 0.5, 0.75, 1, 1.5, 2] {
            scroll.magnification = zoom
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            #expect(abs(host.convert(NSSize(width: 1, height: 1), to: nil).width - 1) < 0.001, "zoom \(zoom)")
            let drawn = document.convert(view.frame, to: nil)
            let hosted = host.convert(host.bounds, to: nil)
            #expect(abs(drawn.minX - hosted.minX) < 0.5 && abs(drawn.minY - hosted.minY) < 0.5, "zoom \(zoom)")
            #expect(abs(drawn.width - hosted.width) < 0.5 && abs(drawn.height - hosted.height) < 0.5, "zoom \(zoom)")
        }
    }
}
#endif
