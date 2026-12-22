#if os(macOS)
import AppKit
import GhosttyKit
import Testing
@testable import Lostty

@MainActor
struct WexBottomPinTests {
    @Test func aSoftWrappedLineStillCountsEachOfItsRows() async throws {
        let app = try #require((NSApp.delegate as? AppDelegate)?.ghostty.app)
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("wex-bottom-pin-\(UUID().uuidString).sh")
        try "#!/bin/sh\nprintf '\\033[H\\033[2J%0200d\\nend\\n' 0\nexec sleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: script) }
        var config = Ghostty.SurfaceConfiguration()
        config.command = script.path
        let size = NSSize(width: 640, height: 360)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = Ghostty.SurfaceView(app, baseConfig: config)
        view.frame = NSRect(origin: .zero, size: size)
        window.contentView?.addSubview(view)
        window.orderFrontRegardless()
        defer { window.close() }
        view.sizeDidChange(size)
        let surface = try #require(view.surface)
        let cols = Int(ghostty_surface_size(surface).columns)
        try #require(cols > 0 && cols < 200)
        let wrapped = (200 + cols - 1) / cols
        var last: Int?
        for _ in 0..<50 where last != wrapped {
            try await Task.sleep(for: .milliseconds(100))
            last = WexBottomPin.lastLine(surface)
        }
        #expect(last == wrapped)
    }
}
#endif
