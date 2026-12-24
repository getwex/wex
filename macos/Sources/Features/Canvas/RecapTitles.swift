#if os(macOS)
import Foundation

/// Claude Code titles a conversation once, from its first messages, and
/// keeps that title however far the work moves on. Its recaps (`※ recap`)
/// say what the session is about now. Claude Code writes one to the
/// conversation file once you've been away from an idle session for a few
/// minutes, so Lostty watches each Claude pane's file and reads what's
/// added. Each new recap becomes the card's topic, in a few words from
/// Haiku: rules cut half of them badly. So does each turn that answers a
/// new message of yours: its topic, from what you asked and the reply.
@MainActor
final class RecapTitles {
    static let shared = RecapTitles(store: RecapTitles.storeURL, allowed: BackgroundWords.allowed)
    /// How much of a conversation file's end to look through first.
    nonisolated static let tailBytes = 512 * 1024

    /// Where the titles are kept, so a restart keeps each card's topic:
    /// its recaps are read again only once its next turn ends.
    nonisolated static var storeURL: URL? {
        let id = Bundle.main.bundleIdentifier ?? "com.lawliang.lostty"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Wex/recap-titles-\(id).json")
    }

    private let store: URL?
    /// Lostty is quitting: its panes closing don't end their conversations.
    private var quitting = false
    /// Whether a model may be asked now (`BackgroundWords`).
    private let allowed: () -> Bool

    init(store: URL? = nil, allowed: @escaping () -> Bool = { true }) {
        self.store = store
        self.allowed = allowed
        if let store, let data = try? Data(contentsOf: store),
           let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            titles = Dictionary(uniqueKeysWithValues: saved.compactMap { key, title in UUID(uuidString: key).map { ($0, title) } })
        }
    }

    /// Lostty quits or restarts: the titles stay for the panes it brings back.
    func quit() { quitting = true }

    private func save() {
        guard let store, !quitting else { return }
        let saved = Dictionary(uniqueKeysWithValues: titles.map { ($0.key.uuidString, $0.value) })
        try? FileManager.default.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: store, options: .atomic)
    }

    /// Each pane's title from its conversation's latest recap or your latest message.
    private(set) var titles: [UUID: String] = [:]
    /// A pane's title changed.
    var changed: (UUID) -> Void = { _ in }

    private struct Watch {
        var path: String
        var source: DispatchSourceFileSystemObject
        /// Where reading got to: the end of the last whole line read.
        var offset: UInt64?
        /// The recap the title was made from.
        var titled: String?
        /// The message of yours the title was last made from.
        var asked: String?
        var naming = false
        var running = false
        /// The file grew during a look: look once more after it.
        var again = false
    }

    private var watches: [UUID: Watch] = [:]
    private var summarizer: SummarizerKind?

    /// A turn ended in `pane`: from then on its conversation file is
    /// watched for recaps, starting with the latest one already there, and
    /// the turn's topic is named if it answered a new message of yours.
    func turnEnded(pane: UUID, path: String) {
        guard let location = TranscriptLocation.allowed(path), location.agent == .claude, allowed() else { return }
        let path = location.url.path
        if watches[pane]?.path != path { watch(pane, path: path) }
        name(pane)
    }

    /// Watches `path` for `pane`, in place of any file watched before. The
    /// title stays: the first turn after a restart, or after a wake that
    /// moved the conversation, still works on what its title says. A
    /// conversation that really ended has `forget` called already.
    func watch(_ pane: UUID, path: String) {
        watches.removeValue(forKey: pane)?.source.cancel()
        let file = open(path, O_EVTONLY)
        guard file >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .extend], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.check(pane) } }
        source.setCancelHandler { close(file) }
        watches[pane] = Watch(path: path, source: source)
        source.resume()
        check(pane)
    }

    /// The topic of the turn that answered your latest message, when that
    /// turn worked. A go-ahead ("yes, continue") is named too: the reply
    /// says what it started. A question answered, or a request passed on
    /// to another terminal, isn't what this one works on, even before it
    /// has a name.
    private func name(_ pane: UUID) {
        guard let watch = watches[pane], !watch.naming else { return }
        let (path, asked, current) = (watch.path, watch.asked, titles[pane])
        watches[pane]?.naming = true
        Task {
            let kind = await summarizerKind()
            let (turn, title) = await Task.detached(priority: .utility) { () -> (LastTurn?, String?) in
                guard let turn = Self.lastTurn(atPath: path), turn.asked != asked else { return (nil, nil) }
                guard turn.worked else { return (turn, nil) }
                return (turn, await Self.title(turn: turn, now: current, kind: kind))
            }.value
            guard watches[pane]?.path == path else { return }
            watches[pane]?.naming = false
            guard let turn else { return }
            watches[pane]?.asked = turn.asked
            guard let title, titles[pane] != title else { return }
            titles[pane] = title
            save()
            changed(pane)
        }
    }

    /// The pane's conversation ended or the pane closed: its recap is old.
    func forget(_ pane: UUID) {
        guard !quitting else { return }
        watches.removeValue(forKey: pane)?.source.cancel()
        guard titles.removeValue(forKey: pane) != nil else { return }
        save()
        changed(pane)
    }

    private func check(_ pane: UUID) {
        guard var watch = watches[pane], allowed() else { return }
        guard !watch.running else {
            watches[pane]?.again = true
            return
        }
        watch.running = true
        watches[pane] = watch
        let (path, offset, titled) = (watch.path, watch.offset, watch.titled)
        Task {
            let kind = await summarizerKind()
            let (read, title) = await Task.detached(priority: .utility) { () -> (RecapRead?, String?) in
                guard let read = Self.readRecap(atPath: path, from: offset) else { return (nil, nil) }
                guard let recap = read.recap, recap != titled else { return (read, nil) }
                return (read, await Self.title(recap, kind: kind))
            }.value
            guard var watch = watches[pane], watch.path == path else { return }
            watch.running = false
            if let read {
                watch.offset = read.end
                if let title {
                    watch.titled = read.recap
                    if titles[pane] != title {
                        titles[pane] = title
                        save()
                        changed(pane)
                    }
                } else if read.recap.map({ $0 != titled }) == true, kind != .apple, kind != .none {
                    // A lapsed sign-in shows up as a failure: look again at the next recap.
                    summarizer = nil
                }
            }
            let again = watch.again
            watch.again = false
            watches[pane] = watch
            if again { check(pane) }
        }
    }

    /// Only Claude: these are Claude conversations, and naming one must not
    /// show it to another company.
    nonisolated static func detect(
        locate: (String) -> String? = { ClaudeCLI.locate(command: $0) },
        status: (String, [String]) -> String? = { Summarizer.statusOutput($0, $1) }
    ) -> SummarizerKind {
        Summarizer.detect(locate: { $0 == "claude" ? locate($0) : nil }, status: status, apple: { false })
    }

    private func summarizerKind() async -> SummarizerKind {
        if let summarizer { return summarizer }
        let kind = await Task.detached(priority: .utility) { Self.detect() }.value
        summarizer = kind
        return kind
    }

    /// Haiku (or Codex) names the recap's work. Apple's on-device model
    /// answers with chatter and lists, so it makes none.
    nonisolated static func title(
        _ recap: String, kind: SummarizerKind, ledger: UsageLedger = OrcaUsage.ledger
    ) async -> String? {
        switch kind {
        case .claude, .codex:
            guard case .success(let answer) = await Summarizer.run(
                kind, prompt: prompt(recap), handle: RunHandle(), ledger: ledger, source: .recapTitle) else {
                return nil
            }
            return clean(answer)
        case .apple, .none:
            return nil
        }
    }

    /// Haiku (or Codex) names the topic of `turn`, keeping `now` while the work is the same.
    nonisolated static func title(
        turn: LastTurn, now: String?, kind: SummarizerKind, ledger: UsageLedger = OrcaUsage.ledger
    ) async -> String? {
        switch kind {
        case .claude, .codex:
            guard case .success(let answer) = await Summarizer.run(
                kind, prompt: prompt(turn, now: now), handle: RunHandle(), ledger: ledger, source: .recapTitle) else {
                return nil
            }
            return clean(answer)
        case .apple, .none:
            return nil
        }
    }

    nonisolated static func prompt(_ turn: LastTurn, now: String?) -> String {
        let keep = now.map { "Its title now is \"\($0)\". If the work is still about that, reply with it unchanged.\n" } ?? ""
        return """
        Title this terminal tab from a developer's latest message to a coding agent and the agent's reply. \
        Reply with only the title: 2 to 5 words naming what they're working on now, sentence case, \
        no quotes or period. Leave out status words like done, merged, installed or pending.
        \(keep)\(OrcaModelCalls.dataLine)

        Developer: \(turn.asked)

        Agent: \(turn.reply)
        """
    }

    /// Your latest message that the agent did work for, and the agent's words
    /// after it: a turn that only answered or passed a request on is skipped,
    /// so the work before it still names the terminal. Messages from other
    /// sessions, commands and hook notes aren't yours. A long turn's tool output can bury your message: the file's
    /// end is read in longer stretches, up to 8 MB, until it's found.
    nonisolated static func lastTurn(atPath path: String) -> LastTurn? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd() else { return nil }
        for stretch in [tailBytes, 4 * tailBytes, 16 * tailBytes] {
            let start = end > UInt64(stretch) ? end - UInt64(stretch) : 0
            try? file.seek(toOffset: start)
            guard var data = try? file.readToEnd() else { return nil }
            // Cut mid-file, the first line (maybe mid-character) is partial: from the next.
            if start > 0 { data = data.drop { $0 != UInt8(ascii: "\n") } }
            if let text = String(bytes: data, encoding: .utf8), let turn = lastTurn(in: text) { return turn }
            if start == 0 { return nil }
        }
        return nil
    }

    nonisolated static func lastTurn(in text: String) -> LastTurn? {
        var reply: [String] = []
        var worked = false
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let message = object["message"] as? [String: Any] else { continue }
            let words = Self.words(message["content"])
            switch object["type"] as? String {
            case "assistant":
                if !words.isEmpty { reply.insert(words, at: 0) }
                worked = worked || Self.works(message["content"])
            case "user":
                guard Self.isYours(object), !words.isEmpty else { continue }
                let said = reply.joined(separator: "\n")
                if worked, !said.isEmpty {
                    return LastTurn(asked: String(words.prefix(1500)), reply: String(said.suffix(1500)), worked: true)
                }
                reply = []
                worked = false
            default:
                continue
            }
        }
        return nil
    }

    /// Whether an agent's message does work: changes a file, or runs a
    /// command that commits, builds, tests or installs. Reading and
    /// looking around, as answering a question does, isn't, and neither is
    /// a scratch file in a temporary folder, such as a page or a message.
    nonisolated static func works(_ content: Any?) -> Bool {
        guard let parts = content as? [[String: Any]] else { return false }
        return parts.contains { part in
            guard part["type"] as? String == "tool_use", let tool = part["name"] as? String else { return false }
            if ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(tool) {
                let file = (part["input"] as? [String: Any])?["file_path"] as? String ?? ""
                return !["/tmp/", "/private/tmp/", "/private/var/folders/"].contains { file.hasPrefix($0) }
            }
            guard tool == "Bash", let command = (part["input"] as? [String: Any])?["command"] as? String else { return false }
            return command.range(of: #"\bgit (commit|merge)\b|xcodebuild|\bzig build\b|\bswift (build|test)\b|install\.sh|\bplugin test\b"#,
                                 options: .regularExpression) != nil
        }
    }

    /// Typed by you: Claude Code marks it human. Older files have no mark:
    /// then not a hook's note and not tagged like `<cross-session-message>`.
    nonisolated static func isYours(_ object: [String: Any]) -> Bool {
        if let origin = object["origin"] as? [String: Any] { return origin["kind"] as? String == "human" }
        guard object["isMeta"] as? Bool != true, let message = object["message"] as? [String: Any] else { return false }
        let words = Self.words(message["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
        return !words.hasPrefix("<") && !words.hasPrefix("[Request interrupted")
    }

    /// A message's text: the string, or its text parts. A tool's result has none.
    nonisolated static func words(_ content: Any?) -> String {
        if let text = content as? String { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let parts = content as? [[String: Any]], !parts.contains(where: { $0["type"] as? String == "tool_result" })
        else { return "" }
        return parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func prompt(_ recap: String) -> String {
        """
        Title this terminal tab from the coding-session recap below. Reply with only the title: 2 to 5 words \
        naming the feature or project the session is about. Ignore the "Next" part, and leave out status words \
        like merged, done, installed, fix, recap or pending, sentence case, no quotes or period.
        \(OrcaModelCalls.dataLine)

        \(recap)
        """
    }

    /// The answer's first line, without quotes or a closing period; nil
    /// when it's empty or too long to be a title.
    nonisolated static func clean(_ answer: String) -> String? {
        let line = answer.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let title = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’`*. ").union(.whitespaces))
        let words = title.split(separator: " ").count
        return (1...8).contains(words) ? title : nil
    }

    /// The last recap in what the conversation file added after `offset`
    /// (at first, its last `tailBytes`), without its "(disable recaps in
    /// /config)", and where its last whole line ends.
    nonisolated static func readRecap(atPath path: String, from offset: UInt64?) -> RecapRead? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd() else { return nil }
        // Shorter than where reading got to: rewritten, so read it afresh.
        let from = offset.flatMap { $0 <= end ? $0 : nil }
        let start = from ?? (end > UInt64(tailBytes) ? end - UInt64(tailBytes) : 0)
        try? file.seek(toOffset: start)
        guard var data = try? file.readToEnd() else { return nil }
        // Cut mid-file, the first line (maybe mid-character) is partial: from the next.
        if from == nil, start > 0 { data = data.drop { $0 != UInt8(ascii: "\n") } }
        // A line still being written waits for the next read.
        guard let last = data.lastIndex(of: UInt8(ascii: "\n")) else { return RecapRead(recap: nil, end: start) }
        guard let text = String(bytes: data[...last], encoding: .utf8) else { return nil }
        return RecapRead(recap: latestRecap(in: text), end: start + UInt64(last + 1))
    }

    nonisolated static func latestRecap(in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline).reversed() where line.contains("\"away_summary\"") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  object["subtype"] as? String == "away_summary",
                  let content = object["content"] as? String else { continue }
            let recap = content.replacingOccurrences(of: "(disable recaps in /config)", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !recap.isEmpty { return recap }
        }
        return nil
    }
}

/// Your latest message and the agent's words after it.
struct LastTurn: Equatable, Sendable {
    var asked: String
    var reply: String
    /// The turn changed files or built, committed, tested or installed.
    var worked = false
}

/// One read of a conversation file for recaps.
struct RecapRead: Equatable, Sendable {
    var recap: String?
    /// Where the read's last whole line ends.
    var end: UInt64
}
#endif
