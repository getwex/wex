#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import Lostty

@MainActor
struct BugReportHTMLTests {
    @Test func renderEmbedsScreenshotHitFramesClicksAndDragOutcomes() throws {
        let meta = BugCaptureMetadata(
            formatVersion: 1,
            capturedAt: 1_700_000_100,
            capturedAtISO8601: "2026-12-18T17:00:00.000Z",
            bundleIdentifier: "com.lawliang.lostty",
            appVersion: "0.2",
            osVersion: "macOS 15",
            windowNumber: 42,
            windowTitle: "Canvas — Monitor",
            windowClassName: "NSWindow",
            windowFrame: BugRect(x: 0, y: 0, width: 1200, height: 800),
            windowContentFrame: BugRect(x: 0, y: 0, width: 1200, height: 772),
            screenName: "Built-in Retina Display",
            screenFrame: BugRect(x: 0, y: 0, width: 1728, height: 1117),
            screenVisibleFrame: BugRect(x: 0, y: 0, width: 1728, height: 1080),
            backingScaleFactor: 2.0,
            screenshotPixelWidth: 2400,
            screenshotPixelHeight: 1600,
            isCanvasWindow: true,
            canvasZoom: 0.72,
            canvasMagnification: 0.72,
            canvasVisibleRect: BugRect(x: 0, y: 0, width: 1666, height: 1111),
            hitFrameCount: 1,
            recorderEntryCount: 2,
            hasWindowSnapshot: true
        )

        let hit = BugHitElement(
            index: 0,
            source: "accessibility",
            role: "AXButton",
            subrole: nil,
            label: "Memory",
            identifier: "monitor.tab.memory",
            className: "SwiftUI.AccessibilityNode",
            viewKind: .card,
            isEnabled: true,
            actions: ["AXPress"],
            frameTopLeft: BugRect(x: 100, y: 120, width: 80, height: 24),
            screenFrame: BugRect(x: 100, y: 656, width: 80, height: 24),
            centerHitClassName: "CardContentView",
            centerHitViewKind: .card,
            hitTestMismatch: true
        )

        let recorder = BugRecorder(uptimeClock: { 10 }, wallClock: { 1_700_000_010 })
        recorder.record(.drag(.init(
            button: "left",
            modifiers: [],
            windowNumber: 42,
            windowTitle: "Canvas — Monitor",
            startWindowPoint: BugPoint(x: 200, y: 300),
            startTopLeftPoint: BugPoint(x: 200, y: 500),
            startScreenPoint: BugPoint(x: 200, y: 300),
            endWindowPoint: BugPoint(x: 340, y: 300),
            endTopLeftPoint: BugPoint(x: 340, y: 500),
            endScreenPoint: BugPoint(x: 340, y: 300),
            distance: 140,
            duration: 0.25,
            trailTopLeft: [BugPoint(x: 200, y: 500), BugPoint(x: 340, y: 500)],
            startHitView: HitViewInfo(
                className: "SurfaceView",
                viewKind: .terminalSurface,
                identifier: nil,
                accessibilityIdentifier: nil,
                accessibilityLabel: nil,
                accessibilityRole: nil,
                frameInWindow: BugRect(x: 180, y: 200, width: 400, height: 300),
                frameTopLeft: BugRect(x: 180, y: 300, width: 400, height: 300),
                ancestors: ["CardView"]
            ),
            endHitView: nil,
            outcome: .nothing,
            hadSelectionBefore: false,
            hasSelectionAfter: false
        )))

        let html = try BugReportHTML.render(
            metadata: meta,
            hitElements: [hit],
            recorder: recorder.snapshot(includeLiveFocusedOutput: false),
            screenshotPNGData: Data([0x89, 0x50, 0x4E, 0x47])
        )

        #expect(html.contains("data:image/png;base64,iVBORw=="))
        #expect(html.contains("monitor.tab.memory"))
        #expect(html.contains("\"outcome\":\"nothing\""))
        #expect(html.contains("\"viewKind\":\"terminalSurface\""))
        #expect(html.contains("bug-report-data"))
    }
}
#endif
