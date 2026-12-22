#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import Lostty

@MainActor
struct BugCaptureTests {
    @Test func screenRectToWindowTopLeftConvertsCoordinates() {
        let windowFrame = CGRect(x: 100, y: 200, width: 800, height: 600)
        // Element near the top-left of the window in AppKit screen coords:
        // x = 100 + 25 = 125, top = 200 + 600 - 40 = 760 -> y = 760 - 30 = 730
        let screenRect = CGRect(x: 125, y: 730, width: 120, height: 30)
        let topLeft = BugCapture.screenRectToWindowTopLeft(screenRect, windowFrame: windowFrame)
        #expect(topLeft.x == 25)
        #expect(topLeft.y == 40)
        #expect(topLeft.width == 120)
        #expect(topLeft.height == 30)
    }

    @Test func captureWritesAllExpectedArtifactsIntoOneFolder() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 50, y: 50, width: 420, height: 300),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 300))
        let memoryTab = NSButton(title: "Memory", target: nil, action: nil)
        memoryTab.frame = NSRect(x: 20, y: 220, width: 90, height: 32)
        memoryTab.identifier = NSUserInterfaceItemIdentifier("monitor.tab.memory")
        root.addSubview(memoryTab)
        window.contentView = root

        let recorder = BugRecorder(uptimeClock: { 42 }, wallClock: { 1_700_000_042 })
        recorder.recordFocus(kind: "windowBecomeKey", windowNumber: window.windowNumber, windowTitle: "Test")

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wex-bug-capture-test-\(UUID().uuidString)", isDirectory: true)
        let result = try BugCapture.capture(
            window: window,
            outputRoot: tempRoot,
            recorder: recorder,
            includeWindowSnapshot: false
        )

        #expect(FileManager.default.fileExists(atPath: result.folderURL.path))
        #expect(FileManager.default.fileExists(atPath: result.metadataURL.path))
        #expect(FileManager.default.fileExists(atPath: result.hitFramesURL.path))
        #expect(FileManager.default.fileExists(atPath: result.recorderURL.path))
        if let screenshotURL = result.screenshotURL {
            #expect(FileManager.default.fileExists(atPath: screenshotURL.path))
        } else {
            Issue.record("Expected screenshot.png to be captured")
        }

        // Verify metadata decodes and has expected dimensions
        let metaData = try Data(contentsOf: result.metadataURL)
        let decodedMeta = try JSONDecoder().decode(BugCaptureMetadata.self, from: metaData)
        #expect(decodedMeta.windowFrame.width == 420)
        #expect(decodedMeta.windowFrame.height == 300)
        #expect(decodedMeta.recorderEntryCount == 1)

        // Verify hit frames include our NSButton in top-left coords
        let hitData = try Data(contentsOf: result.hitFramesURL)
        let decodedHits = try JSONDecoder().decode([BugHitElement].self, from: hitData)
        let buttonHit = decodedHits.first { $0.identifier == "monitor.tab.memory" }
        #expect(buttonHit != nil)
        #expect(buttonHit?.frameTopLeft.x == 20)
        #expect(buttonHit?.frameTopLeft.y == 48) // 300 - (220 + 32) = 48
        #expect(buttonHit?.frameTopLeft.width == 90)
        #expect(buttonHit?.frameTopLeft.height == 32)
        #expect(buttonHit?.hitTestMismatch == false)

        // Verify recorder snapshot round-tripped
        let recData = try Data(contentsOf: result.recorderURL)
        let decodedRec = try JSONDecoder().decode(BugRecordSnapshot.self, from: recData)
        #expect(decodedRec.entries.count == 1)
    }

    @Test func installMenuItemAddsReportUIBugWithShortcut() {
        let menu = NSMenu(title: "Wex")
        let anchor = NSMenuItem(title: "Open Config", action: nil, keyEquivalent: ",")
        menu.addItem(anchor)

        BugReportUI.installMenuItem(after: anchor)

        let item = menu.item(withTitle: "Report UI Bug")
        #expect(item != nil)
        #expect(item?.keyEquivalent == "b")
        #expect(item?.keyEquivalentModifierMask == [.command, .option, .shift])
        #expect(menu.index(of: item!) == 1)
    }
}
#endif
