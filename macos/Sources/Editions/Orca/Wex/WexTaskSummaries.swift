#if os(macOS)
import CryptoKit
import Foundation

/// wex: the pin's "Task:" line says what you asked in a few words, as the
/// artifact's does, not the request as typed. Haiku (or Codex) writes it,
/// once per request, kept across restarts. Until it answers, and when it
/// can't, the request's first line stands in. A request that is already one
/// short line is its own summary and costs no call.
@MainActor
final class WexTaskSummaries: ObservableObject {
    static let shared = WexTaskSummaries(url: OrcaData.folder.appendingPathComponent("task-summaries.json"),
                                         allowed: BackgroundWords.allowed)
    /// The most kept on disk, newest first.
    static let keep = 200
    /// A request this short, on one line, needs no summary.
    static let shortEnough = 60

    private struct Entry: Codable {
        var summary: String
        var at: Date
    }

    private let url: URL?
    /// By request (its hash, so no request text is kept on disk).
    @Published private var entries: [String: Entry]
    private var running: Set<String> = []
    private var summarizer: SummarizerKind?

    /// Whether a model may be asked now (`BackgroundWords`).
    private let allowed: () -> Bool

    init(url: URL?, allowed: @escaping () -> Bool = { true }) {
        self.url = url
        self.allowed = allowed
        entries = url.flatMap { try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: $0)) } ?? [:]
    }

    /// What the pin shows for `ask`: its summary, or its first line until
    /// there is one.
    func line(for ask: String) -> String {
        entries[Self.key(ask)]?.summary ?? Self.firstLine(ask)
    }

    /// Asks for `ask`'s summary, unless it has one, one is on its way, or
    /// it is short enough as it is.
    func request(_ ask: String) {
        let key = Self.key(ask)
        guard entries[key] == nil, !running.contains(key), !Self.isShort(ask), allowed() else { return }
        running.insert(key)
        Task {
            let kind = await summarizerKind()
            let summary = await Self.summarize(ask, kind: kind)
            running.remove(key)
            guard let summary else { return }
            entries[key] = Entry(summary: summary, at: Date())
            save()
        }
    }

    private func summarizerKind() async -> SummarizerKind {
        if let summarizer { return summarizer }
        let kind = await Task.detached(priority: .utility) { Summarizer.detect() }.value
        summarizer = kind
        return kind
    }

    private func save() {
        guard let url else { return }
        if entries.count > Self.keep {
            entries = Dictionary(uniqueKeysWithValues: entries.sorted { $0.value.at > $1.value.at }.prefix(Self.keep).map { ($0.key, $0.value) })
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }

    nonisolated static func key(_ ask: String) -> String {
        SHA256.hash(data: Data(ask.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func firstLine(_ ask: String) -> String {
        let first = ask.split(whereSeparator: \.isNewline).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return TurnRule.shown(first.map(String.init) ?? ask)
    }

    nonisolated static func isShort(_ ask: String) -> Bool {
        let shown = TurnRule.shown(ask)
        return !ask.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) && shown.count <= shortEnough
    }

    /// Haiku (or Codex) writes the line. Apple's on-device model answers
    /// with chatter, so it writes none.
    nonisolated static func summarize(_ ask: String, kind: SummarizerKind) async -> String? {
        switch kind {
        case .claude, .codex:
            guard case .success(let answer) = await Summarizer.run(
                kind, prompt: prompt(ask), handle: RunHandle(), ledger: OrcaUsage.ledger, source: .taskSummary) else {
                return nil
            }
            return clean(answer)
        case .apple, .none:
            return nil
        }
    }

    nonisolated static func prompt(_ ask: String) -> String {
        """
        Summarize the request below, sent to a coding agent, as a one-line task for the terminal's header. \
        Reply with only the line: at most 9 words, plain words, lower case unless a name, grammar optional \
        (drop filler like "please" or "can you"), no quotes or closing period.
        \(OrcaModelCalls.dataLine)

        \(ask.prefix(3000))
        """
    }

    /// The answer's first line, without quotes or a closing period; nil when
    /// it's empty or too long to be one line.
    nonisolated static func clean(_ answer: String) -> String? {
        let line = answer.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let summary = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’`*. ").union(.whitespaces))
        let words = summary.split(separator: " ").count
        return (1...14).contains(words) && summary.count <= 100 ? summary : nil
    }
}
#endif
