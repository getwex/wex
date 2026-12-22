#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Lostty

@MainActor
struct BugHitFrameGuardTests {
    private static let zoomLevels: [CGFloat] = [0.5, 0.75, 1.0, 1.25, 1.5]
    private static let backingScales: [CGFloat] = [1.0, 2.0]

    /// Builds a zoomed NSScrollView container matching Wex's canvas zoom model.
    private func makeZoomedWindow(
        content: NSView,
        windowSize: CGSize = CGSize(width: 900, height: 640),
        zoom: CGFloat,
        backingScale: CGFloat
    ) -> (NSWindow, NSScrollView) {
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: 100, y: 100), size: windowSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let scroll = NSScrollView(frame: NSRect(origin: .zero, size: windowSize))
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.25
        scroll.maxMagnification = 3.0
        scroll.documentView = content
        scroll.magnification = zoom
        window.contentView = scroll
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.contentsScale = backingScale
        window.layoutIfNeeded()
        return (window, scroll)
    }

    @Test func appKitControlsMatchDrawnFramesAcrossZoomsAndScales() {
        for scale in Self.backingScales {
            for zoom in Self.zoomLevels {
                let doc = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 420))
                let memoryBtn = NSButton(title: "Memory", target: nil, action: nil)
                memoryBtn.frame = NSRect(x: 24, y: 340, width: 100, height: 28)
                let cpuBtn = NSButton(title: "Processor", target: nil, action: nil)
                cpuBtn.frame = NSRect(x: 132, y: 340, width: 110, height: 28)
                let diskBtn = NSButton(title: "Disk writes", target: nil, action: nil)
                diskBtn.frame = NSRect(x: 250, y: 340, width: 110, height: 28)
                let seg = NSSegmentedControl(labels: ["Now", "History"], trackingMode: .selectOne, target: nil, action: nil)
                seg.frame = NSRect(x: 24, y: 280, width: 180, height: 26)
                doc.addSubview(memoryBtn)
                doc.addSubview(cpuBtn)
                doc.addSubview(diskBtn)
                doc.addSubview(seg)

                let (window, _) = makeZoomedWindow(content: doc, zoom: zoom, backingScale: scale)
                let violations = BugHitFrameAudit.audit(window: window, zoom: zoom, backingScale: scale)
                #expect(
                    violations.isEmpty,
                    "Unexpected hit-frame drift at zoom=\(zoom) scale=\(scale): \(violations)"
                )
            }
        }
    }

    @Test func swiftUIMonitorViewHostsCleanlyAcrossZoomsAndScales() {
        for scale in Self.backingScales {
            for zoom in Self.zoomLevels {
                let place = OrcaMonitorPlace(card: UUID())
                let host = NSHostingView(rootView: OrcaMonitorView(model: .shared, place: place))
                host.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
                let (window, _) = makeZoomedWindow(content: host, zoom: zoom, backingScale: scale)
                host.layoutSubtreeIfNeeded()
                let violations = BugHitFrameAudit.audit(window: window, zoom: zoom, backingScale: scale)
                #expect(
                    violations.isEmpty,
                    "Monitor view hit-frame drift at zoom=\(zoom) scale=\(scale): \(violations)"
                )
            }
        }
    }

    @Test func auditDetectsOccludedOrMismatchedControlHitFrame() {
        let doc = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let button = NSButton(title: "Outside Wex", target: nil, action: nil)
        button.frame = NSRect(x: 40, y: 120, width: 160, height: 32)
        doc.addSubview(button)

        // Overlay a sibling view that intercepts clicks on top of the button.
        let blocker = NSView(frame: NSRect(x: 40, y: 120, width: 160, height: 32))
        doc.addSubview(blocker)

        let (window, _) = makeZoomedWindow(content: doc, zoom: 1.0, backingScale: 2.0)
        let violations = BugHitFrameAudit.audit(window: window, zoom: 1.0, backingScale: 2.0)
        #expect(violations.count == 1)
        #expect(violations[0].label == "Outside Wex")
    }
}
#endif
