#if os(macOS)
import AppKit
import Carbon
import Foundation
import Testing
@testable import Lostty

@MainActor
struct BugRecorderTests {
    @Test func rollingWindowDropsEntriesOlderThan30Seconds() {
        var now: TimeInterval = 100
        let recorder = BugRecorder(
            windowSeconds: 30,
            uptimeClock: { now },
            wallClock: { 1_700_000_000 + now }
        )

        recorder.recordFocus(kind: "windowBecomeKey", windowNumber: 1, windowTitle: "First")
        now = 115
        recorder.recordFocus(kind: "cardFocus", windowNumber: 1, windowTitle: "Second")
        now = 135
        recorder.recordFocus(kind: "cardFocus", windowNumber: 1, windowTitle: "Third")

        let snap = recorder.snapshot(includeLiveFocusedOutput: false)
        #expect(snap.entries.count == 2)
        if case .focus(let first) = snap.entries[0].kind {
            #expect(first.windowTitle == "Second")
        } else {
            Issue.record("Expected first retained entry to be focus")
        }
        if case .focus(let second) = snap.entries[1].kind {
            #expect(second.windowTitle == "Third")
        } else {
            Issue.record("Expected second retained entry to be focus")
        }
    }

    @Test func memoryBudgetEvictsOldestEntries() {
        var now: TimeInterval = 10
        let budget = 20_000
        let recorder = BugRecorder(
            windowSeconds: 30,
            maxBytes: budget,
            maxOutputBytes: 4_096,
            minOutputInterval: 0,
            uptimeClock: { now },
            wallClock: { 1_700_000_000 + now }
        )

        for i in 0..<25 {
            now += 0.1
            let payload = String(repeating: "x", count: 3_000) + "-\(i)"
            recorder.recordPaneOutput(surfaceID: "s1", title: "term", text: payload, force: true)
        }

        let snap = recorder.snapshot(includeLiveFocusedOutput: false)
        #expect(snap.approxBytes <= budget)
        #expect(snap.entries.count >= 1)
        #expect(snap.entries.count < 10)
    }

    @Test func aKeyThatTypesTextIsNeverNamed() {
        let recorder = BugRecorder(uptimeClock: { 50 }, wallClock: { 1_700_000_050 })
        let typed: [(code: Int, flags: NSEvent.ModifierFlags)] = [
            (kVK_ANSI_P, []), (kVK_ANSI_4, .shift), (kVK_ANSI_Keypad7, []), (kVK_Space, []), (kVK_ANSI_E, .option),
        ]
        for (code, flags) in typed {
            recorder.recordKey(keyCode: UInt16(code), modifierFlags: flags, isRepeat: false, isSecureInput: false, windowNumber: 7)
        }
        recorder.recordKey(keyCode: UInt16(kVK_ANSI_C), modifierFlags: .control, isRepeat: false, isSecureInput: false, windowNumber: 7)
        let snap = recorder.snapshot(includeLiveFocusedOutput: false)
        let keys = snap.entries.compactMap { entry in if case .key(let key) = entry.kind { key } else { nil } }
        #expect(keys.map(\.keyName) == ["<typed>", "<typed>", "<typed>", "<typed>", "<typed>", "c"])
        #expect(keys.dropLast().allSatisfy { $0.keyCode == nil })
        #expect(BugReplay.doorCommands(from: snap).count == 1, "typed text isn't replayed")
    }

    @Test func secureInputRedactsKeyNameAndKeyCode() {
        let recorder = BugRecorder(uptimeClock: { 50 }, wallClock: { 1_700_000_050 })
        recorder.recordKey(
            keyCode: UInt16(kVK_ANSI_A),
            modifierFlags: [.command, .shift],
            isRepeat: false,
            isSecureInput: false,
            windowNumber: 7
        )
        recorder.recordKey(
            keyCode: UInt16(kVK_ANSI_S),
            modifierFlags: [],
            isRepeat: false,
            isSecureInput: true,
            windowNumber: 7
        )

        let snap = recorder.snapshot(includeLiveFocusedOutput: false)
        #expect(snap.entries.count == 2)

        if case .key(let plain) = snap.entries[0].kind {
            #expect(plain.keyName == "a")
            #expect(plain.keyCode == UInt16(kVK_ANSI_A))
            #expect(plain.modifiers == ["cmd", "shift"])
            #expect(!plain.isSecureInput)
        } else {
            Issue.record("Expected key entry")
        }

        if case .key(let secret) = snap.entries[1].kind {
            #expect(secret.keyName == "<redacted:secure-input>")
            #expect(secret.keyCode == nil)
            #expect(secret.isSecureInput)
        } else {
            Issue.record("Expected redacted key entry")
        }
    }

    @Test func describeViewConvertsFrameToTopLeftCoordinates() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let button = NSButton(frame: NSRect(x: 20, y: 200, width: 100, height: 40))
        button.identifier = NSUserInterfaceItemIdentifier("split.memory")
        button.setAccessibilityIdentifier("split.memory.ax")
        button.setAccessibilityLabel("Memory")
        container.addSubview(button)
        window.contentView = container

        let info = BugRecorder.describeView(button, windowHeight: window.frame.height)
        #expect(info.identifier == "split.memory")
        #expect(info.accessibilityIdentifier == "split.memory.ax")
        #expect(info.accessibilityLabel == "Memory")
        // AppKit y=200, height=40 -> maxY=240 -> top-left y = 300 - 240 = 60
        #expect(info.frameTopLeft.x == 20)
        #expect(info.frameTopLeft.y == 60)
        #expect(info.frameTopLeft.width == 100)
        #expect(info.frameTopLeft.height == 40)
        #expect(!info.ancestors.isEmpty)
    }

    @Test func paneOutputDeduplicatesAndCapsTailBytes() {
        var now: TimeInterval = 1
        let recorder = BugRecorder(
            maxOutputBytes: 16,
            minOutputInterval: 1.0,
            uptimeClock: { now },
            wallClock: { 1_700_000_000 + now }
        )

        recorder.recordPaneOutput(surfaceID: "pane-1", title: "shell", text: "0123456789abcdefghij", force: false)
        now = 1.5
        // Within minOutputInterval -> skipped
        recorder.recordPaneOutput(surfaceID: "pane-1", title: "shell", text: "different output", force: false)
        now = 3.0
        // Same capped tail -> deduplicated
        recorder.recordPaneOutput(surfaceID: "pane-1", title: "shell", text: "0123456789abcdefghij", force: false)

        let snap = recorder.snapshot(includeLiveFocusedOutput: false)
        #expect(snap.entries.count == 1)
        if case .output(let out) = snap.entries[0].kind {
            #expect(out.text == "456789abcdefghij")
        } else {
            Issue.record("Expected pane output entry")
        }
    }

    @Test func snapshotRoundTripsThroughJSON() throws {
        let recorder = BugRecorder(uptimeClock: { 10 }, wallClock: { 1_700_000_010 })
        recorder.recordFocus(kind: "appBecomeActive")
        recorder.recordKey(keyCode: UInt16(kVK_Return), modifierFlags: [], isRepeat: false, isSecureInput: false, windowNumber: 1)

        let snap = recorder.snapshot(includeLiveFocusedOutput: false)
        let data = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(BugRecordSnapshot.self, from: data)
        #expect(decoded == snap)
    }

    @Test func classifyDragOutcomeDistinguishesSelectionPanCardMoveAndNothing() {
        #expect(BugRecorder.classifyDragOutcome(
            hadSelectionBefore: false, selectionHashBefore: nil,
            hasSelectionAfter: true, selectionHashAfter: 42,
            canvasOriginBefore: .zero, canvasOriginAfter: .zero,
            cardOriginBefore: .zero, cardOriginAfter: .zero
        ) == .selection)

        #expect(BugRecorder.classifyDragOutcome(
            hadSelectionBefore: true, selectionHashBefore: 42,
            hasSelectionAfter: true, selectionHashAfter: 99,
            canvasOriginBefore: .zero, canvasOriginAfter: .zero,
            cardOriginBefore: .zero, cardOriginAfter: .zero
        ) == .selection)

        #expect(BugRecorder.classifyDragOutcome(
            hadSelectionBefore: true, selectionHashBefore: 42,
            hasSelectionAfter: true, selectionHashAfter: 42,
            canvasOriginBefore: .zero, canvasOriginAfter: CGPoint(x: 20, y: 0),
            cardOriginBefore: .zero, cardOriginAfter: .zero
        ) == .pan)

        #expect(BugRecorder.classifyDragOutcome(
            hadSelectionBefore: false, selectionHashBefore: nil,
            hasSelectionAfter: false, selectionHashAfter: nil,
            canvasOriginBefore: .zero, canvasOriginAfter: .zero,
            cardOriginBefore: CGPoint(x: 10, y: 10), cardOriginAfter: CGPoint(x: 40, y: 10)
        ) == .cardMove)

        #expect(BugRecorder.classifyDragOutcome(
            hadSelectionBefore: false, selectionHashBefore: nil,
            hasSelectionAfter: false, selectionHashAfter: nil,
            canvasOriginBefore: .zero, canvasOriginAfter: .zero,
            cardOriginBefore: .zero, cardOriginAfter: .zero
        ) == .nothing)
    }

    @Test func classifyViewKindMatchesChromeIdentifiers() {
        let bottom = NSView()
        bottom.identifier = NSUserInterfaceItemIdentifier("OrcaBottomBar")
        #expect(BugRecorder.classifyViewKind(bottom) == .bottomBar)

        let title = NSView()
        title.identifier = NSUserInterfaceItemIdentifier("CardHeaderView")
        #expect(BugRecorder.classifyViewKind(title) == .titleBar)

        let pill = NSView()
        pill.identifier = NSUserInterfaceItemIdentifier("ProjectPill")
        #expect(BugRecorder.classifyViewKind(pill) == .pill)

        let plain = NSView()
        #expect(BugRecorder.classifyViewKind(plain) == .other)
    }
}
#endif
