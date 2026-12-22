#if os(macOS)
import AppKit
import SwiftUI

/// "Lostty Settings…" in the app menu, and its window. ⌘, (Preferences…)
/// still opens the config file.
@MainActor
enum SettingsUI {
    private static var window: NSWindow?

    static func installMenuItem(after anchor: NSMenuItem?) {
        guard let anchor, let menu = anchor.menu else { return }
        let item = NSMenuItem(title: "Wex Settings…", action: #selector(MenuTarget.open(_:)), keyEquivalent: "")
        item.target = MenuTarget.shared
        menu.insertItem(item, at: menu.index(of: anchor) + 1)
    }

    /// Opens the window. A test copy opens it behind every other window, so
    /// it never takes the owner's keyboard.
    static func show(activate: Bool = true) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(
                observer: .shared, font: .shared, updates: .shared, sleep: .shared, notifications: .shared))
            // The window keeps the view's own size; the title bar sits over the sidebar.
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.title = "Wex Settings"
            // The sidebar runs up under the window's buttons, as in Wex's own windows.
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(losttyHex: 0x141218)
            window.setContentSize(NSSize(width: SettingsLook.width, height: SettingsLook.height))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        // The config file may have been edited by hand since last time.
        TerminalFontPreferences.shared.refresh()
        QuickMessagesPreferences.shared.refresh()
        guard activate else {
            window?.orderBack(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @MainActor
    final class MenuTarget: NSObject {
        static let shared = MenuTarget()
        @objc func open(_ sender: Any?) { SettingsUI.show() }
    }
}
#endif
