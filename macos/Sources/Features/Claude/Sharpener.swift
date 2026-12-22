#if os(macOS)
import AppKit
import CryptoKit

/// Lostty's prompt sharpener: a Claude Code mod each pane loads, which
/// rewrites a sloppy prompt before Claude reads it and logs every prompt
/// through `+sharpen-log`. The app loads the mod, says above the pane's
/// bottom bar what the latest rewrite did (SharpenLine), and keeps each
/// pane's switch, off until turned on from the bottom bar.
enum Sharpener {
    static let pluginDirsKey = "CLAUDE_CODE_PLUGIN_DIRS"

    /// The mods for panes to load: copies of the bundled ones
    /// (`zig-out/share/ghostty/lostty-mods`), made once per launch, because
    /// Claude Code writes type files into a mod's folder, which would break
    /// the app's signature. lostty-sharpener holds every part, the turn view
    /// too, since a pane keeps the folders it was opened with: a part added
    /// there reaches panes opened before it. lostty-turn-view is now empty,
    /// kept so panes opened while it held the turn view don't run it twice.
    static let modPaths: [String] = ["lostty-sharpener", "lostty-turn-view"].compactMap { name in
        guard let bundled = Bundle.main.resourceURL?.appendingPathComponent("ghostty/lostty-mods/\(name)") else { return nil }
        let copy = modsFolder(forApp: Bundle.main.bundleURL).appendingPathComponent(name)
        return copyMod(from: bundled, to: copy) ? copy.path : nil
    }

    /// Where an app keeps its copies. An installed app (in /Applications)
    /// shares one folder, so a new install reaches the panes already open.
    /// Any other build (a worktree's Debug app, a test host) gets its own:
    /// its different copy would otherwise swap the shared one at each
    /// launch, and every Claude terminal would print "changed — reloaded".
    nonisolated static func modsFolder(forApp app: URL) -> URL {
        let mods = folder.deletingLastPathComponent().appendingPathComponent("mods")
        let path = app.standardizedFileURL.path
        if path.hasPrefix("/Applications/") { return mods }
        let digest = SHA256.hash(data: Data(path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return mods.appendingPathComponent("builds/\(digest)")
    }

    /// Replaces `target` with a copy of `source`, unless it holds the same
    /// already: Claude Code reloads a mod whose folder changes, and says so in
    /// every terminal.
    nonisolated static func copyMod(from source: URL, to target: URL) -> Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: source.path) else { return false }
        if holds(target, source) { return true }
        try? files.removeItem(at: target)
        do {
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: source, to: target)
            return true
        } catch {
            return false
        }
    }

    /// Whether every file of `source` is in `target` as it is. What Claude
    /// Code adds there (its type files) doesn't count.
    nonisolated static func holds(_ target: URL, _ source: URL) -> Bool {
        guard let walk = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey]) else { return false }
        for case let file as URL in walk where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let name = String(file.standardizedFileURL.path.dropFirst(source.standardizedFileURL.path.count))
            guard let mine = try? Data(contentsOf: file), let theirs = try? Data(contentsOf: target.appendingPathComponent(name)),
                  mine == theirs else { return false }
        }
        return true
    }

    /// `existing` with `mods` added, so a pane keeps the owner's own folders.
    static func pluginDirs(existing: String?, mods: [String]) -> String {
        let dirs = (existing ?? "").split(separator: ":").map(String.init)
        return (dirs + mods.filter { !dirs.contains($0) }).joined(separator: ":")
    }

    /// Where `+sharpen-log` keeps the log, and the mod looks for each
    /// pane's switch (`on/<pane>`).
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wex/sharpener")
    }

    /// One prompt from the log: what was typed and what Claude got, and the
    /// tags the sharpener gave it. A rewrite also has the phrases it cut
    /// from the one, the asks it added to the other and the field terms it
    /// swapped in, word for word (entries from before each don't).
    struct Entry: Decodable, Equatable, Sendable, Identifiable {
        struct Added: Decodable, Equatable, Sendable {
            let text: String
            /// A few words for the line: "a screenshot".
            let label: String
        }

        /// A field term in the rewrite, and their wording it stands for.
        struct Term: Decodable, Equatable, Sendable {
            let from: String
            let to: String
        }

        let id: String
        let original: String
        let sent: String
        var verdict: String?
        var rule: String?
        var pane: String?
        var cut: [String]?
        var added: [Added]?
        var tags: [String]?
        var terms: [Term]?

        /// "animation · timing"; nil when it has no tags.
        var tagsNote: String? {
            guard let tags, !tags.isEmpty else { return nil }
            return tags.joined(separator: " · ")
        }

        var isRewrite: Bool { verdict == "rewritten" }

        /// "+ review first, a screenshot"; nil when it added nothing.
        var addedNote: String? {
            guard let added, !added.isEmpty else { return nil }
            return "+ " + added.map(\.label).joined(separator: ", ")
        }

        /// What it did, in a sentence.
        var summary: String {
            let numbers = ["no", "one", "two", "three", "four", "five", "six"]
            var did: [String] = []
            if cut?.isEmpty == false { did.append("trimmed the filler") }
            if let count = terms?.count, count > 0 {
                did.append("used \(numbers[min(count, 6)]) field \(count == 1 ? "term" : "terms")")
            }
            if let count = added?.count, count > 0 {
                did.append("added \(numbers[min(count, 4)]) useful \(count == 1 ? "ask" : "asks")")
            }
            guard let last = did.popLast() else { return "Reworded to be clearer." }
            let all = did.isEmpty ? last : did.joined(separator: ", ") + " and " + last
            return all.prefix(1).uppercased() + all.dropFirst() + "."
        }
    }

    /// Prompts the owner didn't type, or that are commands: the panel's
    /// list leaves them out.
    private static let unlisted: Set<String> = ["origin", "meta", "notice", "slash"]

    /// `pane`'s latest prompts in `log`, newest first.
    nonisolated static func recent(pane: UUID, in log: String, limit: Int = 4) -> [Entry] {
        var found: [Entry] = []
        for line in log.split(separator: "\n").reversed() where line.contains(pane.uuidString) {
            guard let entry = try? JSONDecoder().decode(Entry.self, from: Data(line.utf8)),
                  entry.pane == pane.uuidString, !unlisted.contains(entry.rule ?? "") else { continue }
            found.append(entry)
            if found.count == limit { break }
        }
        return found
    }

    nonisolated static func readRecent(pane: UUID) -> [Entry] {
        readTail().map { recent(pane: pane, in: $0) } ?? []
    }

    /// Where `phrases` are in `text`, as whole words, each looked for after
    /// the one before it first, then from the start.
    nonisolated static func marks(_ phrases: [String], in text: String) -> [Range<String.Index>] {
        var marks: [Range<String.Index>] = []
        func find(_ phrase: String, from start: String.Index) -> Range<String.Index>? {
            var start = start
            while let range = text.range(of: phrase, range: start..<text.endIndex) {
                let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
                let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
                let opens = !(before?.isLetter == true && phrase.first?.isLetter == true)
                let closes = !(after?.isLetter == true && phrase.last?.isLetter == true)
                if opens, closes, !marks.contains(where: { $0.overlaps(range) }) { return range }
                start = text.index(after: range.lowerBound)
            }
            return nil
        }
        for phrase in phrases where !phrase.isEmpty {
            if let range = find(phrase, from: marks.last?.upperBound ?? text.startIndex) ?? find(phrase, from: text.startIndex) {
                marks.append(range)
            }
        }
        return marks.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The entry `id` names in `log`, newest first.
    nonisolated static func entry(id: String, in log: String) -> Entry? {
        for line in log.split(separator: "\n").reversed() where line.contains("\"\(id)\"") {
            if let entry = try? JSONDecoder().decode(Entry.self, from: Data(line.utf8)), entry.id == id {
                return entry
            }
        }
        return nil
    }

    /// The entry `id` names, read from the end of the log.
    nonisolated static func readEntry(id: String) -> Entry? {
        readTail().flatMap { entry(id: id, in: $0) }
    }

    private nonisolated static func readTail() -> String? {
        let url = folder.appendingPathComponent("log.jsonl")
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let tail: UInt64 = 1 << 20
        try? handle.seek(toOffset: size > tail ? size - tail : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        return tailText(data, cut: size > tail)
    }

    /// The log's last bytes as text. A `cut` tail starts mid-line, maybe
    /// mid-character, so its first line is dropped.
    nonisolated static func tailText(_ data: Data, cut: Bool) -> String? {
        var data = data
        if cut, let newline = data.firstIndex(of: UInt8(ascii: "\n")) {
            data = data.subdata(in: data.index(after: newline)..<data.endIndex)
        }
        return String(bytes: data, encoding: .utf8)
    }
}

/// Each pane's switch, what the sharpener is doing with its prompt, and its
/// latest rewrite until its next prompt goes out as typed or its
/// conversation ends.
@MainActor
final class PaneSharpens: ObservableObject {
    static let shared = PaneSharpens(folder: Sharpener.folder)

    /// What the bottom bar's button says in place of its name, for a moment.
    enum Phase: Equatable {
        /// The model is reading the prompt.
        case reading
        /// The prompt was fine and went out as typed.
        case clean

        /// Reading ends when the mod says what became of the prompt; this
        /// is for a mod that never does. Past its two time limits (14 s).
        var lasts: Duration { self == .reading ? .seconds(20) : .seconds(3) }
    }

    @Published private(set) var entries: [UUID: Sharpener.Entry] = [:]
    @Published private(set) var phases: [UUID: Phase] = [:]
    private var phaseEnds: [UUID: Task<Void, Never>] = [:]
    /// Panes with the switch on. The mod reads one empty file per pane in
    /// `on/`, so a switch holds across Restart to Update.
    @Published private(set) var on: Set<UUID>
    private let onFolder: URL
    private let dictatedFolder: URL

    init(folder: URL) {
        onFolder = folder.appendingPathComponent("on")
        dictatedFolder = folder.appendingPathComponent("dictated")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: onFolder.path)) ?? []
        on = Set(names.compactMap(UUID.init(uuidString:)))
    }

    func isOn(_ pane: UUID) -> Bool { on.contains(pane) }

    /// What voice types into `pane`, for the mod: Claude Code takes long
    /// dictation as a paste, and the mod sharpens a paste that is exactly this.
    func noteDictated(_ text: String, in pane: UUID) {
        guard isOn(pane) else { return }
        try? FileManager.default.createDirectory(at: dictatedFolder, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: dictatedFolder.appendingPathComponent(pane.uuidString), options: .atomic)
    }

    func setOn(_ isOn: Bool, for pane: UUID) {
        let file = onFolder.appendingPathComponent(pane.uuidString)
        if isOn {
            try? FileManager.default.createDirectory(at: onFolder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil)
            on.insert(pane)
        } else {
            try? FileManager.default.removeItem(at: file)
            on.remove(pane)
            clear(pane)
        }
    }

    func show(_ entry: Sharpener.Entry, on pane: UUID) {
        setPhase(nil, on: pane)
        entries[pane] = entry
    }

    /// The latest rewrite goes; `phase` says why, if it's worth saying.
    func clear(_ pane: UUID, _ phase: Phase? = nil) {
        setPhase(phase, on: pane)
        if entries[pane] != nil { entries[pane] = nil }
    }

    func setPhase(_ phase: Phase?, on pane: UUID) {
        phaseEnds.removeValue(forKey: pane)?.cancel()
        if phases[pane] != phase { phases[pane] = phase }
        guard let phase else { return }
        phaseEnds[pane] = Task { [weak self] in
            try? await Task.sleep(for: phase.lasts)
            guard !Task.isCancelled else { return }
            self?.phases[pane] = nil
        }
    }

    /// Reads `id`'s entry off the main thread, then shows it.
    func load(_ id: String, on pane: UUID) {
        Task.detached(priority: .utility) {
            guard let entry = Sharpener.readEntry(id: id) else { return }
            await MainActor.run { PaneSharpens.shared.show(entry, on: pane) }
        }
    }
}
#endif
