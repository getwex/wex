#if os(macOS)
import Foundation
import Testing
@testable import Lostty

@MainActor
struct BugReplayTests {
    @Test func makeRestartHandoffWrapsWindowSnapshotAsFreshExitedHandoff() throws {
        let snapshot = WindowSnapshot(groups: [
            WindowSnapshot.Group(
                frame: CGRect(x: 100, y: 100, width: 900, height: 600),
                selected: 0,
                miniaturized: false,
                tabs: [],
                canvas: WindowSnapshot.Canvas(state: Data("{}".utf8), fullscreen: false),
                fullscreen: false
            )
        ])

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let handoff = BugReplay.makeRestartHandoff(from: snapshot, now: now)
        #expect(handoff.windows == snapshot)
        #expect(handoff.isFresh(now: now.addingTimeInterval(5), isAlive: { _ in false }))

        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wex-bug-replay-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let snapFile = tmpDir.appendingPathComponent("window-snapshot.json")
        try JSONEncoder().encode(snapshot).write(to: snapFile)

        let written = try BugReplay.writeHandoff(
            fromWindowSnapshotFile: snapFile,
            bundleID: "com.lawliang.lostty.debug-replaytest",
            appSupportWexURL: tmpDir,
            now: now
        )
        let loaded = RestartHandoff.peek(at: written)
        #expect(loaded?.windows == snapshot)
    }

    @Test func doorCommandsConvertClicksAndFoldDragStarts() {
        var t: TimeInterval = 10
        let recorder = BugRecorder(uptimeClock: { t }, wallClock: { 1_700_000_000 + t })

        // Standalone click
        recorder.record(.click(.init(
            phase: "down", button: "left", buttonNumber: 0, clickCount: 1, modifiers: [],
            windowNumber: 1, windowTitle: "Canvas",
            windowPoint: BugPoint(x: 100, y: 400),
            windowTopLeftPoint: BugPoint(x: 100, y: 200),
            screenPoint: BugPoint(x: 100, y: 400),
            hitView: nil
        )))

        // Mouse-down that becomes a drag (should be folded into down/drag/up, not duplicated as appclick)
        t = 10.5
        recorder.record(.click(.init(
            phase: "down", button: "left", buttonNumber: 0, clickCount: 1, modifiers: [],
            windowNumber: 1, windowTitle: "Canvas",
            windowPoint: BugPoint(x: 200, y: 300),
            windowTopLeftPoint: BugPoint(x: 200, y: 300),
            screenPoint: BugPoint(x: 200, y: 300),
            hitView: nil
        )))
        t = 10.7
        recorder.record(.drag(.init(
            button: "left", modifiers: [], windowNumber: 1, windowTitle: "Canvas",
            startWindowPoint: BugPoint(x: 200, y: 300),
            startTopLeftPoint: BugPoint(x: 200, y: 300),
            startScreenPoint: BugPoint(x: 200, y: 300),
            endWindowPoint: BugPoint(x: 320, y: 300),
            endTopLeftPoint: BugPoint(x: 320, y: 300),
            endScreenPoint: BugPoint(x: 320, y: 300),
            distance: 120, duration: 0.2,
            trailTopLeft: [BugPoint(x: 200, y: 300), BugPoint(x: 260, y: 300), BugPoint(x: 320, y: 300)],
            startHitView: nil, endHitView: nil, outcome: .nothing,
            hadSelectionBefore: false, hasSelectionAfter: false
        )))

        let cmds = BugReplay.doorCommands(from: recorder.snapshot(includeLiveFocusedOutput: false))
        #expect(cmds.map(\.command) == [
            "appclick 100 200",
            "down 200 300",
            "drag 260 300",
            "drag 320 300",
            "up 320 300"
        ])
    }
}
#endif
