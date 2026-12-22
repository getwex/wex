#if os(macOS)
import AppKit
import OSLog

/// Menu item and shortcut ("Report UI Bug", ⌘⌥⇧B) that captures the current
/// Wex window, hit frames, zoom/scale metadata, 30s recorder buffer, and
/// WindowSnapshot into a self-contained folder.
@MainActor
enum BugReportUI {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.lawliang.lostty",
        category: "BugReportUI"
    )

    static func installMenuItem(after anchor: NSMenuItem?) {
        guard let anchor, let menu = anchor.menu else { return }
        let item = NSMenuItem(
            title: "Report UI Bug",
            action: #selector(MenuTarget.captureBugReport(_:)),
            keyEquivalent: "b"
        )
        item.keyEquivalentModifierMask = [.command, .option, .shift]
        item.target = MenuTarget.shared
        menu.insertItem(item, at: menu.index(of: anchor) + 1)
    }

    @discardableResult
    static func captureNow(window: NSWindow? = nil, outputRoot: URL? = nil) -> BugCaptureResult? {
        do {
            let result = try BugCapture.capture(window: window, outputRoot: outputRoot)
            logger.notice("Captured UI bug report at \(result.folderURL.path, privacy: .public)")
            if let reportURL = result.reportHTMLURL {
                registerVisual(reportURL)
            }
            if !TestDoor.keepsBack {
                NSWorkspace.shared.activateFileViewerSelecting([result.reportHTMLURL ?? result.folderURL])
            }
            return result
        } catch {
            logger.error("Failed to capture UI bug report: \(error.localizedDescription, privacy: .public)")
            if !TestDoor.keepsBack {
                let alert = NSAlert()
                alert.messageText = "Couldn't capture UI bug report"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            return nil
        }
    }

    /// Registers the HTML report with `wex +visual <file>` so the owner can open
    /// it directly from the Wex side menu.
    static func registerVisual(_ reportURL: URL) {
        let path = reportURL.path
        DispatchQueue.global(qos: .utility).async {
            let candidates = [
                Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/wex").path,
                "/Applications/Wex.app/Contents/MacOS/wex",
                "/opt/homebrew/bin/wex",
                "/usr/local/bin/wex"
            ]
            guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                return
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = ["+visual", path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
    }

    @MainActor
    private final class MenuTarget: NSObject {
        static let shared = MenuTarget()

        @objc func captureBugReport(_ sender: Any?) {
            _ = BugReportUI.captureNow()
        }
    }
}
#endif
