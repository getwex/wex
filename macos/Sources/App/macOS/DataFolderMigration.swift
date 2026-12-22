import Foundation

/// Moves the app's data folders to their Wex names, once.
///
/// For each folder, if the old one is a real folder and the new one doesn't
/// exist yet, it moves the folder and leaves a symlink at the old path, so
/// running terminals, older CLI builds and an older iPhone app reading it over
/// SSH keep working. A new folder already there (made by a test run or a
/// script before the app first ran as Wex) is moved aside to
/// "<name> (before move)" first, so the old data still lands under the new
/// name. It never deletes.
enum DataFolderMigration {
    struct Move: Equatable {
        let old: URL
        let new: URL
    }

    static func moves(home: URL) -> [Move] {
        let library = home.appendingPathComponent("Library")
        return [
            Move(old: library.appendingPathComponent("Application Support/Lostty"),
                 new: library.appendingPathComponent("Application Support/Wex")),
            Move(old: home.appendingPathComponent(".config/lostty"),
                 new: home.appendingPathComponent(".config/wex")),
            Move(old: library.appendingPathComponent("Caches/Lostty"),
                 new: library.appendingPathComponent("Caches/Wex")),
        ]
    }

    /// Runs the migration for the running app. Skipped in the test host so a
    /// test run never moves the developer's real folders.
    static func runIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        for move in moves(home: FileManager.default.homeDirectoryForCurrentUser) {
            migrate(move)
        }
    }

    /// Moves `old` to `new` and links `old` to it. True if it moved.
    @discardableResult
    static func migrate(_ move: Move) -> Bool {
        let fm = FileManager.default
        guard isRealFolder(move.old) else { return false }
        var setAside: URL?
        do {
            if exists(move.new) {
                let aside = aside(move.new)
                try fm.moveItem(at: move.new, to: aside)
                setAside = aside
            }
            try fm.moveItem(at: move.old, to: move.new)
        } catch {
            // Put a folder set aside back, so nothing is left half moved.
            if let setAside { try? fm.moveItem(at: setAside, to: move.new) }
            Ghostty.logger.warning("data folder: couldn't move \(move.old.path): \(error.localizedDescription)")
            return false
        }
        // The two are siblings: a relative link survives a moved home.
        let target = move.old.deletingLastPathComponent() == move.new.deletingLastPathComponent()
            ? move.new.lastPathComponent : move.new.path
        do {
            try fm.createSymbolicLink(atPath: move.old.path, withDestinationPath: target)
        } catch {
            Ghostty.logger.warning("data folder: couldn't link \(move.old.path): \(error.localizedDescription)")
        }
        return true
    }

    /// A free name beside `url` for a folder moved out of the way.
    static func aside(_ url: URL) -> URL {
        let parent = url.deletingLastPathComponent()
        var n = 1
        while true {
            let name = "\(url.lastPathComponent) (before move\(n == 1 ? "" : " \(n)"))"
            let candidate = parent.appendingPathComponent(name)
            if !exists(candidate) { return candidate }
            n += 1
        }
    }

    /// A folder, not a link to one: lstat, as a URL's resource values can
    /// answer for what a link points to.
    private static func isRealFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    /// Anything at `url`, a dangling symlink included.
    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
}
