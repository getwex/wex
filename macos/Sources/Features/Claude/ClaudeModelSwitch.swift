#if os(macOS)
import AppKit
import LosttyRemote

/// The bar's model menu: the models each agent's own picker lists.
/// `ClaudeModelQueue` switches.
enum ClaudeModelSwitch {
    /// How long Codex's and Gemini's lists are kept: Gemini's asks Google.
    static let keepOthers: TimeInterval = 600
    @MainActor private static var others: [TerminalAgent: (models: [AgentModel], at: Date)] = [:]
    @MainActor private static var loading: Set<TerminalAgent> = []

    /// `agent`'s models for the menu. Codex's and Gemini's are read off
    /// the main thread (`TmuxRemote.agentModelsCommand`); until then, and
    /// when that lists none, the fallback.
    @MainActor
    static func menuModels(for agent: TerminalAgent, now: Date = Date()) -> [AgentModel] {
        if agent == .claude { return menuModels(now: now) }
        let kept = others[agent]
        if kept == nil || now.timeIntervalSince(kept!.at) >= keepOthers, loading.insert(agent).inserted {
            Task {
                let models = await Task.detached { listed(agent) }.value
                others[agent] = (models.isEmpty ? agent.fallbackModels : models, Date())
                loading.remove(agent)
                PaneAgentModels.shared.listsChanged()
            }
        }
        return kept?.models ?? agent.fallbackModels
    }

    /// What `agent`'s own listing prints, as the phone reads it.
    nonisolated static func listed(_ agent: TerminalAgent) -> [AgentModel] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", TmuxRemote.agentModelsCommand(agent)]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        process.environment = environment
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return TmuxRemote.parseAgentModels(String(bytes: data, encoding: .utf8) ?? "", for: agent).models
    }

    static let catalogFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/cache/model-catalog")

    /// How long the bar's menu keeps a reading of the catalog. SwiftUI
    /// builds the menu each time a bar draws, which is every few seconds
    /// on every card.
    static let keep: TimeInterval = 60
    @MainActor private static var kept: (models: [AgentModel], at: Date)?

    /// The listed name that is the model `shown` ("Sonnet" for "Sonnet 5.5"); nil when the list lacks it.
    static func checked(_ shown: String, in names: [String]) -> String? {
        if names.contains(shown) { return shown }
        return names.first { shown.hasPrefix($0 + " ") }
    }

    /// A model id as the menu names it: the catalog's name, else "claude-haiku-5-5[1m]" read as "Haiku 5.5".
    @MainActor
    static func name(of id: String) -> String {
        if let listed = menuModels().first(where: { $0.id == id }) { return listed.name }
        return readable(id)
    }

    nonisolated static func readable(_ id: String) -> String {
        let parts = (id.split(separator: "[").first ?? "").split(separator: "-")
        guard parts.count >= 2, parts[0] == "claude" else { return id }
        let version = parts.dropFirst(2).prefix { $0.count <= 2 && $0.allSatisfy(\.isNumber) }.joined(separator: ".")
        return parts[1].capitalized + (version.isEmpty ? "" : " " + version)
    }

    /// `models(in:)` of Claude's own catalog, read at most once a minute.
    @MainActor
    static func menuModels(now: Date = Date()) -> [AgentModel] {
        if let kept, now.timeIntervalSince(kept.at) < keep { return kept.models }
        let models = models()
        kept = (models, now)
        return models
    }

    /// The models in the newest `…-cc.json` catalog, in its order; Claude's
    /// aliases for each family's latest when there's none.
    static func models(in folder: URL = catalogFolder) -> [AgentModel] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let newest = files.filter { $0.lastPathComponent.hasSuffix("-cc.json") }.max { modified($0) < modified($1) }
        let listed = newest.flatMap { try? Data(contentsOf: $0) }.map(models(fromCatalog:)) ?? []
        return listed.isEmpty ? fallback : listed
    }

    /// Claude's aliases, Haiku too: the phone's list leaves it out, and the bar must switch back to it.
    static var fallback: [AgentModel] {
        let aliases = TerminalAgent.claude.fallbackModels
        return aliases.contains { $0.id == "haiku" } ? aliases : aliases + [AgentModel(id: "haiku", name: "Haiku")]
    }

    static func models(fromCatalog data: Data) -> [AgentModel] {
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let catalog = root?["catalog"] as? [String: Any]
        let config = catalog?["config"] as? [String: Any]
        let entries = config?["models"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard let id = entry["id"] as? String, AgentModel.isName(id), seen.insert(id).inserted else { return nil }
            let name = (entry["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return AgentModel(id: id, name: name)
        }
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }
}

/// Codex's and Gemini's model in each pane, as their hooks name it, or as
/// the bar last switched it. Claude's comes with its usage report.
@MainActor
final class PaneAgentModels: ObservableObject {
    struct Model: Equatable {
        let agent: TerminalAgent
        let id: String
    }

    static let shared = PaneAgentModels()

    @Published private(set) var models: [UUID: Model] = [:]
    /// The agent each pane's hooks say runs there, Claude included.
    @Published private(set) var agents: [UUID: TerminalAgent] = [:]
    /// Bumped when a model list loads, so the bar redraws with its names.
    @Published private(set) var lists = 0
    /// When each pane's agent's own hook said it quit. For a few seconds, until a hook says one runs again,
    /// tmux can still show it running on its way out, and its status line can still report.
    private var quitAt: [UUID: Date] = [:]
    static let quitSettles: TimeInterval = 5

    func seen(_ pane: UUID, _ agent: TerminalAgent, _ id: String) {
        guard agent != .claude, AgentModel.isName(id) else { return }
        let model = Model(agent: agent, id: id)
        if models[pane] != model { models[pane] = model }
    }

    func saw(_ pane: UUID, _ agent: TerminalAgent) {
        quitAt[pane] = nil
        if agents[pane] != agent { agents[pane] = agent }
    }

    func quitByHook(_ pane: UUID, at now: Date = Date()) {
        forget(pane)
        quitAt[pane] = now
    }

    func justQuit(_ pane: UUID, now: Date = Date()) -> Bool {
        quitAt[pane].map { now.timeIntervalSince($0) < Self.quitSettles } ?? false
    }

    func forget(_ pane: UUID) {
        if models[pane] != nil { models[pane] = nil }
        if agents[pane] != nil { agents[pane] = nil }
    }

    func listsChanged() { lists += 1 }

    /// The model's name as its agent's list gives it, else its id.
    func name(_ model: Model) -> String {
        ClaudeModelSwitch.menuModels(for: model.agent).first { $0.id == model.id }?.name ?? model.id
    }
}

/// Model switches picked in the bar, by pane. Each waits until the pane's
/// agent is idle with its input box showing, then switches. Claude's goes
/// through its `/model` picker, its ❯ moved to the model and `s` pressed: that
/// switches this session only, where `/model <id>` would also make it the
/// default for every new session.
/// Text in Claude's box goes to Claude Code's stash (Ctrl+S) first, which
/// puts it back once the command is sent. Mid-conversation, Claude Code asks
/// "Switch model?" (its cache is lost); the owner chose the switch in the
/// bar, so Lostty answers with its preselected "Yes, switch to …". Codex and Gemini have no stash:
/// one typed line is cut (Ctrl+E, Ctrl+U) and pasted back after (Ctrl+Y);
/// more than one waits for the box to empty, as only a line comes back.
@MainActor
final class ClaudeModelQueue: ObservableObject {
    struct Switch: Equatable {
        let model: AgentModel
        let agent: TerminalAgent
    }

    struct Hands {
        /// Whether the pane's agent is idle; nil once the pane is gone.
        var idle: (UUID) -> Bool?
        var input: (UUID) -> TicketDelivery.Input
        var draft: (UUID, TerminalAgent) -> TicketDelivery.Draft
        /// Sends control keys, as Ghostty's `text:` action spells them.
        var keys: (UUID, String) -> Bool
        var type: (UUID, String) -> Bool
        /// Whether Claude Code shows its "Switch model?" question.
        var asksToSwitch: (UUID) -> Bool
        /// The pane's screen; nil once it's gone.
        var screen: (UUID) -> String?
        /// The switch was typed.
        var switched: (UUID, Switch) -> Void
        var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void
    }

    static let shared = ClaudeModelQueue(hands: .app)
    /// How often a waiting switch looks again.
    static let retry: TimeInterval = 1
    /// From the stash or cut to the command, so the box empties first.
    static let stashDelay: TimeInterval = 0.3
    /// From the command to pasting the cut line back: past its Return and
    /// the agent taking the command.
    static let pasteDelay: TimeInterval = 1.5

    static let stashKey = "\\x13"
    static let cutKeys = "\\x05\\x15"
    static let pasteKey = "\\x19"
    static let returnKey = "\\r"
    static let upKey = "\\x1b[A"
    static let downKey = "\\x1b[B"
    static let escapeKey = "\\x1b"
    /// The picker's "use this session only".
    static let sessionKey = "s"
    /// How often, and how many times, Lostty reads the picker and moves its ❯ a row.
    static let pickDelay: TimeInterval = 0.12
    static let pickTries = 60
    /// How often, and how many times, Lostty looks for Claude Code's
    /// "Switch model?" after typing the command.
    static let confirmDelay: TimeInterval = 0.1
    static let confirmTries = 40

    @Published private(set) var queued: [UUID: Switch] = [:]
    private let hands: Hands
    private var looking = false

    init(hands: Hands) {
        self.hands = hands
    }

    /// Switches the pane's `agent` to `model` now, or once it's free;
    /// picking the model it has drops a switch still waiting.
    func pick(_ model: AgentModel, in pane: UUID, agent: TerminalAgent = .claude, current: String) {
        guard AgentModel.isName(model.id) else { return }
        queued[pane] = model.name == current ? nil : Switch(model: model, agent: agent)
        trySwitches()
    }

    func cancel(_ pane: UUID) {
        queued[pane] = nil
    }

    func trySwitches() {
        for (pane, next) in queued {
            guard let idle = hands.idle(pane) else {
                queued[pane] = nil
                continue
            }
            guard idle else { continue }
            if trySwitch(next, in: pane) {
                queued[pane] = nil
                hands.switched(pane, next)
            }
        }
        guard !queued.isEmpty, !looking else { return }
        looking = true
        hands.schedule(Self.retry) { [weak self] in
            self?.looking = false
            self?.trySwitches()
        }
    }

    /// Whether the switch went in.
    private func trySwitch(_ next: Switch, in pane: UUID) -> Bool {
        let command = "/model \(next.model.id)"
        if next.agent == .claude {
            switch hands.input(pane) {
            case .none:
                return false
            case .empty:
                guard hands.type(pane, "/model") else { return false }
                choose(next.model, in: pane)
                return true
            case .typed:
                guard hands.keys(pane, Self.stashKey) else { return false }
                hands.schedule(Self.stashDelay) { [weak self, hands] in
                    if hands.type(pane, "/model") { self?.choose(next.model, in: pane) }
                }
                return true
            }
        }
        switch hands.draft(pane, next.agent) {
        case .none, .lines:
            return false
        case .empty:
            return hands.type(pane, command)
        case .line:
            guard hands.keys(pane, Self.cutKeys) else { return false }
            hands.schedule(Self.stashDelay) { [hands] in
                guard hands.type(pane, command) else { return }
                hands.schedule(Self.pasteDelay) { _ = hands.keys(pane, Self.pasteKey) }
            }
            return true
        }
    }

    /// Claude Code's model picker as `screen` shows it: its rows top to bottom, the model names without
    /// the ✔ on the current one; nil when it isn't open.
    struct Picker: Equatable {
        var rows: [String]
        var pointed: Int?
        /// The "More models" row, which opens more rows under it.
        var more: Int?
        var moreOpen = false
    }

    nonisolated static func picker(in screen: String) -> Picker? {
        let lines = TicketDelivery.lines(of: screen).map(\.text)
        guard let top = lines.lastIndex(of: "Select model"),
              let end = lines[top...].firstIndex(where: { $0.contains("to navigate") && $0.contains("esc to cancel") }) else { return nil }
        var picker = Picker(rows: [])
        for line in lines[(top + 1)..<end] {
            let pointed = line.hasPrefix("❯")
            let row = (pointed ? line.dropFirst() : Substring(line)).trimmingCharacters(in: .whitespaces)
            let name: Substring
            if let first = row.first, first == "▸" || first == "▾" {
                picker.more = picker.rows.count
                picker.moreOpen = first == "▾"
                name = row.dropFirst()
            } else if let dot = row.firstIndex(of: "."), dot > row.startIndex, row[..<dot].allSatisfy(\.isNumber) {
                name = row[row.index(after: dot)...]
            } else {
                continue
            }
            let words = name.trimmingCharacters(in: .whitespaces).components(separatedBy: "  ").first ?? ""
            if pointed { picker.pointed = picker.rows.count }
            picker.rows.append(words.replacingOccurrences(of: "✔", with: "").trimmingCharacters(in: .whitespaces))
        }
        return picker.rows.isEmpty ? nil : picker
    }

    /// The picker's row for `model`: its name, or for an alias's name ("Sonnet") the first of that family.
    nonisolated static func row(of model: AgentModel, in rows: [String]) -> Int? {
        rows.firstIndex(of: model.name) ?? rows.firstIndex { $0.hasPrefix(model.name + " ") }
    }

    /// Moves the picker's ❯ to `model` a row at a time, opening "More models" when it's under there, then
    /// presses `s`. Escape when it can't find it.
    private func choose(_ model: AgentModel, in pane: UUID, tries: Int = ClaudeModelQueue.pickTries) {
        hands.schedule(Self.pickDelay) { [weak self, hands] in
            guard let self, let screen = hands.screen(pane) else { return }
            guard let picker = Self.picker(in: screen), let pointed = picker.pointed else {
                if tries > 1 { choose(model, in: pane, tries: tries - 1) }
                return
            }
            let key: String
            if let target = Self.row(of: model, in: picker.rows) {
                if target == pointed {
                    _ = hands.keys(pane, Self.sessionKey)
                    confirmSoon(pane)
                    return
                }
                key = target < pointed ? Self.upKey : Self.downKey
            } else if let more = picker.more, !picker.moreOpen {
                key = more == pointed ? Self.returnKey : more < pointed ? Self.upKey : Self.downKey
            } else {
                key = Self.downKey
            }
            guard tries > 1 else {
                _ = hands.keys(pane, Self.escapeKey)
                return
            }
            _ = hands.keys(pane, key)
            choose(model, in: pane, tries: tries - 1)
        }
    }

    /// Claude Code's "Switch model?" question, its yes still offered.
    static func asksToSwitch(in screen: String) -> Bool {
        screen.contains("Switch model?") && screen.contains("Yes, switch to")
    }

    /// Says yes to Claude Code's "Switch model?" if it asks, within a few
    /// seconds of the command.
    private func confirmSoon(_ pane: UUID, tries: Int = ClaudeModelQueue.confirmTries) {
        hands.schedule(Self.confirmDelay) { [weak self, hands] in
            if hands.asksToSwitch(pane) {
                _ = hands.keys(pane, Self.returnKey)
            } else if tries > 1 {
                self?.confirmSoon(pane, tries: tries - 1)
            }
        }
    }
}

@MainActor
extension ClaudeModelQueue.Hands {
    static var app: Self {
        @MainActor func screen(_ pane: UUID) -> String? {
            guard let view = PaneTyping.surface(pane) else { return nil }
            let pid = ProcessInfo.processInfo.processIdentifier
            let session = CanvasController.shared
                .flatMap { TmuxOwnership.showing(pane, ownedBy: pid, in: $0.tmuxSessions).first?.id }
            return TicketDelivery.screen(of: view, session: session)
        }
        return Self(
            idle: { pane in PaneTyping.surface(pane).map { _ in ClaudeRuntime.shared.phase(pane).isOff } },
            input: { pane in screen(pane).map(TicketDelivery.input(in:)) ?? .none },
            draft: { pane, agent in screen(pane).map { TicketDelivery.draft(in: $0, of: agent) } ?? .none },
            keys: { pane, keys in PaneTyping.surface(pane)?.surfaceModel?.perform(action: "text:" + keys) ?? false },
            type: { pane, text in PaneTyping.surface(pane).map { TicketDelivery.type(text, into: $0) } ?? false },
            asksToSwitch: { pane in screen(pane).map(ClaudeModelQueue.asksToSwitch(in:)) ?? false },
            screen: { pane in screen(pane) },
            switched: { pane, next in PaneAgentModels.shared.seen(pane, next.agent, next.model.id) },
            schedule: { delay, work in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
            })
    }
}
#endif
