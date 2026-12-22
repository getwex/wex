#if os(macOS)
import Combine
import Foundation

/// What was said in a pane, as `+claude-state` keeps it (asks.zig): one of
/// your messages, or how its agent ended a turn.
struct TurnLine: Codable, Equatable, Sendable {
    enum By: String, Codable, Sendable { case you, agent }

    let at: Double
    let by: By
    var session: String = ""
    let text: String

    var date: Date { Date(timeIntervalSince1970: at / 1000) }
}

/// A pane's request as the pin shows it: your last real ask, what you said
/// since, and how the agent last answered. Made from the lines alone, so a
/// restart rebuilds it.
struct TurnAsk: Equatable, Sendable {
    struct Said: Equatable, Sendable {
        let text: String
        let date: Date
    }

    /// A message of yours that wasn't a new ask.
    enum Since: Equatable, Sendable {
        /// "yes", and what the agent had offered.
        case goAhead(Said, to: String?)
        /// An answer, news or a question: it doesn't change the ask.
        case said(Said)
        /// More for the same ask, or words Lostty can't place.
        case added(Said)
    }

    var ask: Said
    /// In the order you sent them.
    var since: [Since] = []
    /// The ask this one took the place of, in case it shouldn't have.
    var before: Said?
    /// How the agent last answered; nil while it works on your newest
    /// message, and after a turn that ended without an answer to show.
    var reply: Said?
    /// The turn of your newest message is over: answered, stopped or failed.
    var hasEnded = false

    /// What `lines` come to, for the newest conversation in them.
    nonisolated static func replay(_ lines: [TurnLine]) -> TurnAsk? {
        guard let session = lines.last?.session else { return nil }
        var turn: TurnAsk?, lastReply = ""
        for line in lines where line.session == session {
            let said = Said(text: TurnMask.masked(line.text), date: line.date)
            if line.by == .agent {
                turn?.hasEnded = true
                // With no words: it ended, and its hook doesn't say how.
                if said.text.isEmpty {
                    if turn?.reply == nil { lastReply = "" }
                } else {
                    lastReply = said.text
                    turn?.reply = said
                }
            } else if var current = turn {
                current.hear(said, after: lastReply)
                turn = current
            } else {
                turn = TurnAsk(ask: said)
            }
        }
        return turn
    }

    private nonisolated mutating func hear(_ said: Said, after lastReply: String) {
        // Esc, a word changed, and sent again: one ask, not two.
        if reply == nil, since.isEmpty, TurnRule.isSameAsk(ask.text, said.text, seconds: said.date.timeIntervalSince(ask.date)) {
            ask = said
            return
        }
        let reading = TurnRule.reads(said.text, after: lastReply, isUnfinished: !hasEnded)
        reply = nil
        hasEnded = false
        switch reading {
        case .ask: self = TurnAsk(ask: said, before: ask)
        case .goAhead: since.append(.goAhead(said, to: TurnRule.question(endingIn: lastReply)))
        case .question, .news: since.append(.said(said))
        case .more: since.append(.added(said))
        }
    }

    /// Your newest words, when they came after the ask: the pin's second
    /// row, so a wrong guess about what the ask is never hides them.
    /// Your newest message, as you sent it, whatever it was: the pin shows
    /// it in place of the one before.
    var newest: Said {
        switch since.last {
        case .goAhead(let said, _), .said(let said), .added(let said): said
        case nil: ask
        }
    }

    var note: String? {
        switch since.last {
        case .goAhead(let said, let offer?): "you said “\(TurnRule.shown(said.text))” to: \(offer.oneLine)"
        case .goAhead(let said, nil), .said(let said): "then: \(TurnRule.shown(said.text))"
        case .added(let said): "+ \(TurnRule.shown(said.text))"
        case nil: nil
        }
    }
}

/// The live line: what the agent does now, or how its turn ended.
struct TurnNow: Equatable {
    enum Mood: Equatable { case working, waiting, done, failed }

    var mood: Mood
    var text: String
    /// When that began, for the time at its end.
    var since: Date?

    /// One step, or one think, going on this long is worth a look.
    static let longAfter: TimeInterval = 300

    /// `running` names the background tasks still going.
    static func of(phase: TracePhase, step: PaneStep?, wait: PaneWait?, asking: String?, reply: TurnAsk.Said?, running: [String]) -> TurnNow {
        let asking = asking.map(TurnMask.masked), running = running.map(TurnMask.masked)
        let names = running.prefix(3).joined(separator: ", ") + (running.count > 3 ? " and \(running.count - 3) more" : "")
        if let wait, wait.asksOwner {
            let what = asking.map { ": " + $0.replacingOccurrences(of: "Asking: ", with: "") } ?? ""
            return TurnNow(mood: .waiting, text: (wait == .question ? "Asks you" : "Needs your OK") + what, since: step?.since)
        }
        if case .racing(let since, let subagents) = phase {
            guard !subagents else {
                return TurnNow(mood: .working, text: "Waiting for \(names.isEmpty ? "its helpers" : names)", since: step?.since ?? since)
            }
            return TurnNow(mood: .working, text: step?.words.map { Self.asStep(TurnMask.masked($0)) } ?? "Thinking", since: step?.since ?? since)
        }
        let end = reply?.date ?? step?.since
        if wait == .failed { return TurnNow(mood: .failed, text: "Stopped by an error", since: end) }
        let still = names.isEmpty ? nil : "Still running: \(names)"
        // Stopped by you, or an agent whose hook doesn't give its reply (Gemini).
        guard let reply else { return TurnNow(mood: .done, text: ["Turn ended", still].compactMap(\.self).joined(separator: ". "), since: end) }
        if let question = TurnRule.question(endingIn: reply.text), reply.text.trimmed.suffix(400).contains(question.suffix(40)) {
            return TurnNow(mood: .waiting, text: ["Asks you: \(question.oneLine)", still].compactMap(\.self).joined(separator: " · "), since: end)
        }
        return TurnNow(mood: .done, text: "Replied" + (still.map { ". \($0)" } ?? ": \(TurnRule.opening(of: reply.text))"), since: end)
    }

    /// A step in the words the terminal's own step lines use (the turn-view
    /// mod's): "Edit index.html", not the hook's "Editing index.html".
    static func asStep(_ words: String) -> String {
        for (hook, step) in [("Editing ", "Edit "), ("Reading ", "Read "), ("Searching for ", "Search for ")] where words.hasPrefix(hook) {
            return step + words.dropFirst(hook.count)
        }
        return words
    }

    func isLong(now: Date) -> Bool {
        mood == .working && since.map { now.timeIntervalSince($0) >= Self.longAfter } == true
    }

    /// "31s", "4m 05s" while it works; "6m ago" after.
    func time(now: Date) -> String? {
        guard let since else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        if mood == .working {
            return seconds < 60 ? "\(seconds)s" : seconds < 3600
                ? String(format: "%dm %02ds", seconds / 60, seconds % 60) : String(format: "%dh %02dm", seconds / 3600, seconds / 60 % 60)
        }
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(seconds / 60)m ago"
        case ..<86400: return "\(seconds / 3600)h ago"
        default: return "\(seconds / 86400)d ago"
        }
    }
}

/// Each pane's request, read from the file its agent's hooks keep.
@MainActor
final class PaneTurns: ObservableObject {
    static let shared = PaneTurns(folder: turnViewFolder)

    nonisolated static var turnViewFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wex/turn-view")
    }

    @Published private(set) var turns: [UUID: TurnAsk] = [:]
    /// Whether terminals show every command, as Claude Code draws them; the
    /// turn-view mod looks for this file as each turn starts.
    @Published private(set) var showsEveryCommand: Bool
    private let folder: URL

    init(folder: URL) {
        self.folder = folder
        showsEveryCommand = FileManager.default.fileExists(atPath: folder.appendingPathComponent("off").path)
    }

    func setShowsEveryCommand(_ shows: Bool) {
        let file = folder.appendingPathComponent("off")
        if shows {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: file.path, contents: nil)
        } else {
            try? FileManager.default.removeItem(at: file)
        }
        showsEveryCommand = shows
    }

    private func file(_ pane: UUID) -> URL {
        folder.appendingPathComponent("asks/\(pane.uuidString).jsonl")
    }

    /// Counts each pane's reads since Lostty started, and what ended one: a
    /// read that comes back late shows nothing.
    private var reads: [UUID: Int] = [:]

    /// The pane shows: after a launch its agent may have been there already.
    func loadOnce(_ pane: UUID) {
        if reads[pane] == nil { load(pane) }
    }

    /// Reads `pane`'s file off the main thread: a hook said it has
    /// something new.
    func load(_ pane: UUID) {
        let file = file(pane), read = next(pane)
        Task.detached(priority: .userInitiated) {
            let turn = Self.data(file).flatMap { TurnAsk.replay(Self.lines($0)) }
            await MainActor.run { if self.reads[pane] == read { self.show(turn, on: pane) } }
        }
    }

    private func next(_ pane: UUID) -> Int {
        reads[pane, default: 0] += 1
        return reads[pane]!
    }

    /// Waits for a hook that is writing: it holds the file's lock.
    nonisolated static func data(_ file: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        flock(handle.fileDescriptor, LOCK_SH)
        return try? handle.readToEnd()
    }

    func show(_ turn: TurnAsk?, on pane: UUID) {
        if turns[pane] != turn { turns[pane] = turn }
    }

    /// The conversation was cleared.
    func clear(_ pane: UUID) {
        _ = next(pane)
        if turns[pane] != nil { turns[pane] = nil }
    }

    /// Its agent left. The file waits beside it as asks.zig's `.gone`, in
    /// case the same conversation is opened again; only Claude's own exit
    /// hook moves it there, so a shell taking the pane back does too.
    func agentGone(_ pane: UUID) {
        clear(pane)
        // Over an older one: moveItem would refuse.
        rename(file(pane).path, file(pane).appendingPathExtension("gone").path)
    }

    /// The pane closed: its words go too.
    func closed(_ pane: UUID) {
        clear(pane)
        // asks.zig's two.
        for path in ["", ".gone"].map({ file(pane).path + $0 }) { try? FileManager.default.removeItem(atPath: path) }
    }

    /// It was stopped, as the app saw on the screen: Claude's hooks don't say
    /// so (asks.zig writes the same line for the agents whose hooks do).
    func stopped(_ pane: UUID) {
        guard turns[pane]?.hasEnded == false else { return }
        let file = file(pane), read = next(pane)
        Task.detached(priority: .userInitiated) {
            let turn = Self.end(file, at: Date()).flatMap { TurnAsk.replay(Self.lines($0)) }
            await MainActor.run { if self.reads[pane] == read { self.show(turn, on: pane) } }
        }
    }

    /// Adds the end of the turn to `file`, unless a hook just did; all of it.
    nonisolated static func end(_ file: URL, at date: Date) -> Data? {
        guard let handle = try? FileHandle(forUpdating: file) else { return nil }
        defer { try? handle.close() }
        flock(handle.fileDescriptor, LOCK_EX)
        guard var data = try? handle.readToEnd() else { return nil }
        if let last = lines(data).last, last.by == .you,
           let line = try? JSONEncoder().encode(TurnLine(at: (date.timeIntervalSince1970 * 1000).rounded(), by: .agent, session: last.session, text: "")) {
            let end = line + Data("\n".utf8)
            try? handle.write(contentsOf: end)
            data += end
        }
        return data
    }

    nonisolated static func lines(_ data: Data) -> [TurnLine] {
        data.split(separator: UInt8(ascii: "\n")).compactMap { try? JSONDecoder().decode(TurnLine.self, from: Data($0)) }
    }
}

/// One pane's pin. It changes when that pane's agent does, not each time any
/// pane's does: a step anywhere changes `ClaudeRuntime.steps`.
@MainActor
final class PanePin: ObservableObject {
    @Published private(set) var turn: TurnAsk?
    @Published private(set) var now = TurnNow(mood: .working, text: "Thinking")
    private var watchers: Set<AnyCancellable> = []

    init(_ id: UUID, runtime: ClaudeRuntime = .shared, turns: PaneTurns = .shared, tasks: PaneTasks = .shared) {
        let turn = turns.$turns.map { $0[id] }.removeDuplicates()
        turn.sink { [weak self] in self?.turn = $0 }.store(in: &watchers)
        let agent = runtime.$phases.combineLatest(runtime.$steps, runtime.$waits, runtime.$actions)
            .map { Agent(phase: $0[id] ?? .off, step: $1[id], wait: $2[id], asking: $3[id]) }.removeDuplicates()
        let running = tasks.$lists.map { $0[id]?.filter { $0.status == .running }.map(\.title) ?? [] }.removeDuplicates()
        agent.combineLatest(turn, running)
            .map { TurnNow.of(phase: $0.phase, step: $0.step, wait: $0.wait, asking: $0.asking, reply: $1?.reply, running: $2) }
            .removeDuplicates().sink { [weak self] in self?.now = $0 }.store(in: &watchers)
    }

    private struct Agent: Equatable {
        let phase: TracePhase
        let step: PaneStep?
        let wait: PaneWait?
        let asking: String?
    }
}
#endif
