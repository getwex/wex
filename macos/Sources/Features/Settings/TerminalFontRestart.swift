#if os(macOS)
import AppKit
import Foundation

/// A new terminal font shows at once when Wex could use it from the start.
/// One installed since Wex opened only shows after a restart, so when the
/// config names one (from Settings, or an edit and a reload), Wex asks
/// whether to restart now. Terminals stay open across the restart.
@MainActor
enum TerminalFontRestart {
    enum Verdict: Equatable {
        /// The terminals redraw in it now.
        case live
        /// Installed since Wex opened: it shows after a restart.
        case restart
        /// Not on this Mac.
        case missing
    }

    static func verdict(family: String, atLaunch: Set<String>, now: Set<String>) -> Verdict {
        if family == TerminalFontSettings.defaultFamily || atLaunch.contains(family) { return .live }
        return now.contains(family) ? .restart : .missing
    }

    /// The families this Wex could use when it started.
    private static var launchFamilies: Set<String> = []
    /// The family the config named at the last look.
    private static var family: String?

    /// At launch: what Wex can draw now, and the font it starts with.
    static func start() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        launchFamilies = available()
        family = configFamily()
    }

    /// After each reload of the config: a new family that can't show yet
    /// asks for a restart, one that isn't installed says so.
    static func configReloaded() {
        guard family != nil, let new = configFamily(), new != family else { return }
        family = new
        switch verdict(family: new, atLaunch: launchFamilies, now: available()) {
        case .live: return
        case .restart: askToRestart(new)
        case .missing: sayMissing(new)
        }
    }

    private static func available() -> Set<String> {
        Set(NSFontManager.shared.availableFontFamilies).union(BundledTerminalFonts.families)
    }

    private static func configFamily() -> String? {
        guard let url = TerminalFontPreferences.configFileURL() else { return nil }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return TerminalFontConfig.read(text).family ?? TerminalFontSettings.defaultFamily
    }

    private static func askToRestart(_ family: String) {
        let alert = NSAlert()
        alert.messageText = "Restart Wex to use \(family)?"
        alert.informativeText = "\(family) was installed after Wex opened, so the terminals show it once Wex restarts. Your terminals stay open."
        alert.addButton(withTitle: "Restart")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { LosttyRestart.restart(reason: .menu) }
    }

    private static func sayMissing(_ family: String) {
        let alert = NSAlert()
        alert.messageText = "\(family) isn't installed on this Mac"
        alert.informativeText = "The terminals keep their font. Install \(family), then choose it again."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
#endif
