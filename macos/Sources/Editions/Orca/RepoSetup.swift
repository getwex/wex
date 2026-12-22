#if os(macOS)
import AppKit
import CryptoKit

/// Orca: a repo can say how a new worktree gets ready (install packages,
/// generate code) in an executable `.wex/setup` (or `.lostty/setup`, its
/// name before the Wex rename). A new card runs it where you can see it, as
/// its first line, and starts its agent only if it worked. It runs only
/// once you've approved it: a repo you cloned can put anything there.
enum RepoSetup {
    static let script = ".wex/setup"
    static let legacyScript = ".lostty/setup"
    private static let approvedKey = "ApprovedRepoSetups"

    /// What a new card in `folder` types first: the setup (when `folder`
    /// has one) then `command`; nil when there's neither. A setup you
    /// haven't approved is skipped, and the card says so.
    static func firstLine(in folder: String, command: String?, approved: UserDefaults = .standard) -> String? {
        guard let found = found(in: folder) else { return command }
        let first = isApproved(found, in: folder, approved)
            ? "./" + found
            : "echo \"Skipped \(found): not approved yet. Open a new card in this project to approve it.\""
        return [first, command].compactMap { $0 }.joined(separator: " && ")
    }

    /// Shows a setup you haven't approved and asks whether to run it. Once
    /// per project, and again when the script changes.
    @MainActor static func askIfNeeded(in folder: String) {
        guard let found = found(in: folder), !isApproved(found, in: folder),
              let contents = contents(of: found, in: folder) else { return }
        let text = visible(String(decoding: contents, as: UTF8.self))
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Run this project's setup script?"
        alert.informativeText = "\((project(of: folder) as NSString).lastPathComponent) wants to run \(found) "
            + "(\(lines) lines) in this terminal. Run it only if you trust the project. Wex asks again if the script changes."
        alert.accessoryView = UntrustedURLAlert.textBox(text, height: 220)
        alert.addButton(withTitle: "Skip")
        alert.addButton(withTitle: "Run Setup")
        if alert.runModal() == .alertSecondButtonReturn { approve(contents, in: folder) }
    }

    static func approve(_ contents: Data, in folder: String, _ approved: UserDefaults = .standard) {
        var all = approved.dictionary(forKey: approvedKey) as? [String: String] ?? [:]
        all[project(of: folder)] = hash(contents)
        approved.set(all, forKey: approvedKey)
    }

    static func contents(of found: String, in folder: String) -> Data? {
        FileManager.default.contents(atPath: (folder as NSString).appendingPathComponent(found))
    }

    /// `text` with characters that could hide part of it spelled out.
    static func visible(_ text: String) -> String {
        text.unicodeScalars.map { scalar in
            switch scalar.properties.generalCategory {
            case _ where scalar == "\n" || scalar == "\t": String(scalar)
            case .control, .format, .lineSeparator, .paragraphSeparator: "\\u{\(String(scalar.value, radix: 16))}"
            default: String(scalar)
            }
        }.joined()
    }

    private static func found(in folder: String) -> String? {
        [script, legacyScript].first {
            FileManager.default.isExecutableFile(atPath: (folder as NSString).appendingPathComponent($0))
        }
    }

    private static func isApproved(_ found: String, in folder: String, _ approved: UserDefaults = .standard) -> Bool {
        guard let contents = contents(of: found, in: folder),
              let all = approved.dictionary(forKey: approvedKey) as? [String: String] else { return false }
        return all[project(of: folder)] == hash(contents)
    }

    /// Every worktree of a repo is one project.
    private static func project(of folder: String) -> String {
        RaceLaunch.mainCheckout(of: folder) ?? (folder as NSString).standardizingPath
    }

    private static func hash(_ contents: Data) -> String {
        SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
