#if os(macOS)
import Carbon
import Foundation
import Testing
@testable import Lostty

@MainActor
struct BugStateLogTests {
    @Test func stateChangeRecordsOldNewCauseAndSkipsNoOp() {
        var now: TimeInterval = 10
        let recorder = BugRecorder(uptimeClock: { now }, wallClock: { 1_700_000_000 + now })

        recorder.recordStateChange(
            feature: "canvas.cursor",
            key: "selects",
            oldState: "false",
            newState: "false",
            cause: .click,
            detail: "noOp"
        )
        #expect(recorder.count == 0)

        now = 11
        recorder.recordStateChange(
            feature: "canvas.cursor",
            key: "selects",
            oldState: "false",
            newState: "true",
            cause: .click,
            detail: "canvasDoubleClick"
        )
        now = 12.5
        recorder.recordStateChange(
            feature: "canvas.cursor",
            key: "selects",
            oldState: "true",
            newState: "false",
            cause: .timer,
            detail: "unexpectedReset"
        )

        let snap = recorder.snapshot(includeLiveFocusedOutput: false)
        #expect(snap.entries.count == 2)
        if case .state(let first) = snap.entries[0].kind {
            #expect(first.feature == "canvas.cursor")
            #expect(first.key == "selects")
            #expect(first.oldState == "false")
            #expect(first.newState == "true")
            #expect(first.cause == .click)
            #expect(first.detail == "canvasDoubleClick")
        } else {
            Issue.record("Expected state entry")
        }
        if case .state(let second) = snap.entries[1].kind {
            #expect(second.cause == .timer)
            #expect(second.newState == "false")
        } else {
            Issue.record("Expected timer state entry")
        }
    }

    @Test func replayIncludesKeysAndTimerGaps() {
        var now: TimeInterval = 1
        let recorder = BugRecorder(uptimeClock: { now }, wallClock: { 1_700_000_000 + now })
        recorder.recordKey(
            keyCode: UInt16(kVK_Escape),
            modifierFlags: [],
            isRepeat: false,
            isSecureInput: false,
            windowNumber: 1
        )
        now = 1.4
        recorder.recordStateChange(
            feature: "canvas.cursor",
            key: "selects",
            oldState: "true",
            newState: "false",
            cause: .timer,
            detail: "tick"
        )
        let cmds = BugReplay.doorCommands(from: recorder.snapshot(includeLiveFocusedOutput: false))
        #expect(cmds.count == 2)
        #expect(cmds[0].command == "key escape")
        #expect(cmds[1].command == "wait 400")
    }

    @Test func htmlReportIncludesStateTimelineAndNoInputHighlight() throws {
        var now: TimeInterval = 5
        let recorder = BugRecorder(uptimeClock: { now }, wallClock: { 1_700_000_000 + now })
        recorder.recordStateChange(
            feature: "canvas.cursor",
            key: "selects",
            oldState: "false",
            newState: "true",
            cause: .unknown,
            detail: "directMutation"
        )

        let meta = BugCaptureMetadata(
            formatVersion: 1,
            capturedAt: 1_700_000_005,
            capturedAtISO8601: "2026-12-18T17:00:05.000Z",
            bundleIdentifier: "com.lawliang.lostty",
            appVersion: "0.2",
            osVersion: "macOS 15",
            windowNumber: 1,
            windowTitle: "Canvas",
            windowClassName: "NSWindow",
            windowFrame: BugRect(x: 0, y: 0, width: 800, height: 600),
            windowContentFrame: BugRect(x: 0, y: 0, width: 800, height: 572),
            screenName: "Display",
            screenFrame: nil,
            screenVisibleFrame: nil,
            backingScaleFactor: 2.0,
            screenshotPixelWidth: 1600,
            screenshotPixelHeight: 1200,
            isCanvasWindow: true,
            canvasZoom: 1.0,
            canvasMagnification: 1.0,
            canvasVisibleRect: nil,
            hitFrameCount: 0,
            recorderEntryCount: 1,
            hasWindowSnapshot: false
        )

        let html = try BugReportHTML.render(
            metadata: meta,
            hitElements: [],
            recorder: recorder.snapshot(includeLiveFocusedOutput: false),
            screenshotPNGData: nil
        )
        #expect(html.contains("State Timeline"))
        #expect(html.contains("NO INPUT"))
        #expect(html.contains("canvas.cursor"))
    }
}
#endif
