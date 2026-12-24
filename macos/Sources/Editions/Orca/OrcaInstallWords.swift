#if os(macOS)
import Combine
import Foundation

struct OrcaInstallWords: Codable, Equatable {
    let headline: String
    var detail: String?

    static func prompt(_ titles: String) -> String {
        """
        Write one Wex install card for someone who has forgotten the work. Use only the facts below.
        Line 1: a short headline (2 to 6 words, max 34 characters). Name what they see in the app
        (the side menu, a terminal card, the install queue) and what changes. Make it clear on its own.
        Line 2: optional, up to 42 characters. Say what they can do or will notice. Don't repeat line 1.
        Use everyday words. No preamble, labels, Markdown, quotes or extra lines. No branch names,
        hashes, files, code, type names, TurnPin, Orca, wt-9, OrcaAgentFeed, pane, hook or jargon.
        Keep the useful change, skip implementation details. Never invent a benefit.
        \(OrcaModelCalls.dataLine)

        \(titles.prefix(3000))
        """
    }

    static func clean(_ answer: String, branch: String?) -> Self? {
        let lines = answer.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(lines.count), var first = lines.first,
              lines.allSatisfy({ readable($0, branch: branch) }) else { return nil }
        if first.count > 34, first.hasPrefix("The ") {
            let subject = first.dropFirst(4)
            first = subject.prefix(1).uppercased() + subject.dropFirst()
        }
        guard first.count <= 34, (2...6).contains(first.split(separator: " ").count) else { return nil }
        return Self(headline: first, detail: lines.count == 2 ? lines.last : nil)
    }

    private static func readable(_ text: String, branch: String?) -> Bool {
        guard !text.isEmpty, text.count <= 42, !text.contains(where: { "/_#*\u{60}<>:{}[]".contains($0) }) else { return false }
        if let branch, text.localizedCaseInsensitiveContains(branch) { return false }
        let technical = #"(?i)\b(orca\w*|turnpin|panes?|hooks?|commits?|branches|branch|git|wt-?\d+|[a-f\d]{7,})\b|\w\.\w|\w-\w"#
        return text.range(of: technical, options: .regularExpression) == nil &&
            text.range(of: #"[a-z][A-Z]"#, options: .regularExpression) == nil
    }

    static func fallback(_ item: OrcaInstallQueueItem) -> Self {
        let topics = ["install queue", "side menu", "terminal card", "bottom bar", "terminal", "canvas",
                      "settings", "monitor", "website", "page", "phone", "tabs", "tickets"]
        var label: String?
        for subject in item.titles {
            let fields = subject.components(separatedBy: ": ")
            let tagged = fields.count >= 3 && ["wex", "lostty"].contains(fields[0].lowercased())
            let area = tagged ? fields[1].lowercased() : ""
            let body = tagged ? fields.dropFirst(2).joined(separator: ": ") : subject
            let clause = body.components(separatedBy: CharacterSet(charactersIn: ",;")).first ?? ""
            let phrase = clause.prefix(1).uppercased() + clause.dropFirst()
            let visible = topics.first { phrase.localizedCaseInsensitiveContains($0) }
            let topic = topics.contains(area) && area != "canvas" ? area : visible ?? (topics.contains(area) ? area : nil)
            guard let topic else { continue }
            let name = topic.prefix(1).uppercased() + topic.dropFirst()
            if label == nil { label = name }
            if phrase.localizedCaseInsensitiveContains(topic), let short = clean(phrase, branch: item.from) { return short }
            if readable(phrase, branch: item.from), phrase.split(separator: " ").count >= 3 {
                return Self(headline: name, detail: phrase)
            }
        }
        return Self(headline: (label ?? "Wex") + " update")
    }
}

/// A single writer shares work across installer cards and across the three stages.
@MainActor
final class OrcaInstallSummaries: ObservableObject {
    static let shared = OrcaInstallSummaries(url: OrcaData.folder.appendingPathComponent("install-summaries.json"),
                                             allowed: BackgroundWords.allowed)

    private struct Entry: Codable {
        let words: OrcaInstallWords
        let at: Date
    }

    private let url: URL
    @Published private var entries: [String: Entry]
    private var pending: [OrcaInstallQueueItem] = []
    private var requested = Set<String>()
    private var writing = false
    private var providers: [String: SummarizerKind] = [:]

    /// Whether a model may be asked now (`BackgroundWords`).
    private let allowed: () -> Bool

    init(url: URL, allowed: @escaping () -> Bool = { true }) {
        self.url = url
        self.allowed = allowed
        entries = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: url))) ?? [:]
    }

    func words(for item: OrcaInstallQueueItem) -> OrcaInstallWords {
        entries[item.key]?.words ?? .fallback(item)
    }

    static func write(
        _ item: OrcaInstallQueueItem, run: (String, String?, String) async -> String?
    ) async -> OrcaInstallWords? {
        let prompt = OrcaInstallWords.prompt(TurnMask.masked(item.titles.joined(separator: "\n")))
        let order: [(String, String?)] = [("codex", "gpt-6-luna"), ("claude", nil)]
        for (command, model) in order {
            if let answer = await run(command, model, prompt),
               let words = OrcaInstallWords.clean(answer, branch: item.from) { return words }
        }
        return nil
    }

    private func run(_ command: String, model: String?, prompt: String) async -> String? {
        if providers[command] == nil {
            providers[command] = await Task.detached(priority: .utility) {
                Summarizer.detect(locate: { $0 == command ? ClaudeCLI.locate(command: $0) : nil }, apple: { false })
            }.value
        }
        guard let kind = providers[command], kind != .none,
              case .success(let answer) = await Summarizer.run(
                kind, prompt: prompt, handle: RunHandle(), ledger: OrcaUsage.ledger, source: .installCards, model: model)
        else { return nil }
        return answer
    }

    func request(_ item: OrcaInstallQueueItem) {
        guard entries[item.key] == nil, allowed(), requested.insert(item.key).inserted else { return }
        pending.append(item)
        guard !writing else { return }
        writing = true
        Task {
            defer { writing = false }
            while !pending.isEmpty {
                let next = pending.removeFirst()
                guard allowed() else {
                    requested.remove(next.key)
                    continue
                }
                guard let words = await Self.write(next, run: run) else { continue }
                entries[next.key] = Entry(words: words, at: Date())
                if entries.count > 200, let oldest = entries.min(by: { $0.value.at < $1.value.at }) {
                    entries.removeValue(forKey: oldest.key)
                }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? JSONEncoder().encode(entries).write(to: url, options: .atomic)
            }
        }
    }
}
#endif
