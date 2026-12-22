#if os(macOS)
import Foundation
import LosttyRemote

/// The one name a terminal shows: in its card's header, the side menu,
/// Rename and the arrows at the canvas's edge. Your rename (or the title
/// you set on the terminal itself) wins, else the title its opener gave it,
/// else the feature its agent says it works on now (`wex +ticket working`),
/// which moves only when the agent names the next one. Without one, the
/// first topic it had (its recap, or Claude's own title), kept from then
/// on. Until it has any: its agent's name, or its folder's.
@MainActor
enum PaneName {
    /// Claude's own topic when each pane's conversation ended: until Claude
    /// titles the new one, its title still says the old work.
    private static var endedTopics: [UUID: String] = [:]

    static func conversationEnded(_ pane: UUID, title: String) {
        endedTopics[pane] = firstTopic(title: title, claim: nil, recap: nil)
        OrcaRowTitles.shared.conversationEnded(pane)
    }

    static func of(_ pane: Ghostty.SurfaceView, canvas: CanvasController?,
                   rows: [String: OrcaRowTitles.Row]? = nil) -> String {
        if let label = SessionSync.shared.labels[pane.id], !label.isEmpty { return label }
        if pane.hasUserSetTitle, !pane.title.isEmpty { return pane.title }
        if let name = given(row: (rows ?? OrcaRowTitles.shared.rows)[pane.id.uuidString],
                            feature: canvas?.featureClaims[pane.id]?.first) { return name }
        let title = canvas?.title(of: pane) ?? pane.title
        if let topic = firstTopic(title: title, claim: nil,
                                  recap: RecapTitles.shared.titles[pane.id], ended: endedTopics[pane.id]) {
            let id = pane.id
            // Not while a view is drawing: the rows publish.
            DispatchQueue.main.async { OrcaRowTitles.shared.settle(topic, for: id) }
            return topic
        }
        if let name = WexNewAgentName.byPane[pane.id] { return name }
        if let agent = OrcaStack.agent(in: pane) { return agent.name }
        return pane.pwd.map { URL(fileURLWithPath: $0).lastPathComponent }.flatMap { $0.isEmpty || $0 == "/" ? nil : $0 } ?? "zsh"
    }

    /// The name the terminal was given: your rename or its opener's title
    /// (`row`, not `named`), else the `feature` its agent works on now, else
    /// the first topic it settled on. Nil until it has one.
    static func given(row: OrcaRowTitles.Row?, feature: String?) -> String? {
        if let title = row?.title, !title.isEmpty, row?.named != true { return withoutAgent(title) }
        if let feature = feature?.trimmingCharacters(in: .whitespacesAndNewlines), !feature.isEmpty {
            return withoutAgent(feature)
        }
        if let title = row?.title, !title.isEmpty { return withoutAgent(title) }
        return nil
    }

    /// `title` without the agent or model that does the work, which the
    /// row's icon shows: "Settings redesign: Codex 6.3 Astra" is "Settings
    /// redesign", "Gemini Neon: icon exits" is "Icon exits". Only a part
    /// that names nothing but an agent goes ("UI design page: Gemini's own
    /// take" keeps "UI design page"); a title that is all agent stays.
    static func withoutAgent(_ title: String) -> String {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // "(Gemini)", "[Astra]" anywhere.
        for (open, close) in [("(", ")"), ("[", "]")] {
            while let start = text.range(of: open), let end = text.range(of: close, range: start.upperBound..<text.endIndex),
                  isAgentOnly(String(text[start.upperBound..<end.lowerBound])) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
                text = text.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
            }
        }
        // "Astra 6.3: …", "…: Claude", "… — Codex": parts with the separators between them.
        var parts: [String] = [], separators: [String] = []
        var rest = Substring(text)
        while let cut = [": ", " — ", " - "].compactMap({ rest.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            parts.append(String(rest[..<cut.lowerBound]))
            separators.append(String(rest[cut]))
            rest = rest[cut.upperBound...]
        }
        parts.append(String(rest))
        while parts.count > 1, isAgentOnly(parts[parts.count - 1]) { parts.removeLast(); separators.removeLast() }
        var dropped = false
        while parts.count > 1, isAgentOnly(parts[0]) { parts.removeFirst(); separators.removeFirst(); dropped = true }
        var kept = parts[0]
        for (separator, part) in zip(separators, parts.dropFirst()) { kept += separator + part }
        for word in [" with ", " by ", " via ", " on ", " using "] {
            if let range = kept.range(of: word, options: [.caseInsensitive, .backwards]),
               isAgentOnly(String(kept[range.upperBound...])) {
                kept = String(kept[..<range.lowerBound])
            }
        }
        kept = kept.trimmingCharacters(in: CharacterSet(charactersIn: " :-—·,"))
        guard !kept.isEmpty else { return title }
        return dropped ? kept.prefix(1).uppercased() + kept.dropFirst() : kept
    }

    private static let agentNames: Set<String> = [
        "claude", "codex", "gemini", "agy", "astra", "neon", "gpt", "openai", "opus", "sonnet", "haiku", "fable",
    ]
    /// Words that come with an agent's name and say nothing about the work.
    private static let agentFiller: Set<String> = [
        "own", "take", "version", "draft", "pass", "attempt", "copy", "try", "pro", "max", "mini", "flash",
        "the", "a", "and", "+", "&", "code", "cli",
    ]

    /// Whether `part` names an agent or model and nothing else.
    private static func isAgentOnly(_ part: String) -> Bool {
        let words = part.lowercased().split(whereSeparator: { $0 == " " || $0 == "/" || $0 == "," }).map {
            String($0).replacingOccurrences(of: "'s", with: "").replacingOccurrences(of: "’s", with: "")
        }
        guard words.contains(where: agentNames.contains) else { return false }
        return words.allSatisfy { word in
            agentNames.contains(word) || agentFiller.contains(word)
                || word.range(of: #"^v?[0-9]+(\.[0-9]+)*[a-z]?$"#, options: .regularExpression) != nil
        }
    }

    /// A topic worth keeping as the name: what the agent said it works on,
    /// its recap's, or Claude's own title once it says more than Claude
    /// Code's default. A shell's title, a command line, is none.
    static func firstTopic(title: String, claim: String?, recap: String?, ended: String? = nil) -> String? {
        for topic in [claim, recap] {
            if let topic = topic?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty { return topic }
        }
        guard CardController.titleIsClaude(title) else { return nil }
        let topic = CardController.bareTopic(title: title, claim: nil).trimmingCharacters(in: .whitespacesAndNewlines)
        return topic.isEmpty || topic == "Claude Code" || topic == ended ? nil : topic
    }
}
#endif
