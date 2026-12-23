#if os(macOS)
import AppKit

/// The canvas trash button's Yes: each selected terminal's idle agent runs
/// the lostty-close-check skill, which answers with `lostty +close-check
/// done` or `pending` (the LOSTTY_CLOSE_CHECK user var). A card closes when
/// every pane in it would: no agent, or an agent that answered done. A busy
/// agent, a permission prompt or a half-typed prompt keeps it open unasked,
/// and so does no answer within two minutes. An agent the owner asked
/// directly ("is your work done?") answers done unasked, and Lostty closes
/// its pane.
@MainActor
final class CanvasCloseCheck {
    static let shared = CanvasCloseCheck()
    static let userVarName = "LOSTTY_CLOSE_CHECK"
    static let timeout: TimeInterval = 120

    enum Pane: Equatable {
        case closes, keeps, ask(HookAgent)
    }

    /// A terminal checked on its own: the others in its card stay open.
    struct Split {
        let card: CardController
        let pane: Ghostty.SurfaceView
    }

    /// Panes asked that haven't answered, each with its card.
    private var asked: [UUID: CardController] = [:]
    /// The asked panes that close alone, not with their card.
    private var alone: Set<UUID> = []

    static func pane(_ id: UUID) -> Pane {
        guard let agent = LastSessionStore.shared.agent(in: id) else { return .closes }
        let runtime = ClaudeRuntime.shared
        if !runtime.phase(id).isOff || runtime.actions[id] != nil || runtime.hasTyped(id) {
            return .keeps
        }
        return .ask(agent)
    }

    static let skill = "wex-close-check"
    /// Its name before the Wex rename, still installed where hooks weren't
    /// reinstalled since.
    static let legacySkill = "lostty-close-check"

    /// What's typed into an agent's prompt to run the skill.
    static func prompt(for agent: HookAgent, home: String = NSHomeDirectory()) -> String {
        let name = installedSkill(for: agent, home: home) ?? skill
        switch agent {
        case .claude: return "/\(name)"
        case .codex, .agy: return "Use the \(name) skill."
        }
    }

    /// The skill's name as installed for `agent`, Wex's first; nil if neither is.
    static func installedSkill(for agent: HookAgent, home: String = NSHomeDirectory()) -> String? {
        [skill, legacySkill].first {
            FileManager.default.fileExists(atPath: "\(home)/\(agent.skillsFolder)/\($0)/SKILL.md")
        }
    }

    static func skillInstalled(for agent: HookAgent) -> Bool {
        installedSkill(for: agent) != nil
    }

    /// `offered`: Lostty's skills were offered already, so a missing one
    /// leaves its agent unanswered rather than asking again.
    func run(_ cards: [CardController], splits: [Split] = [], window: NSWindow, offered: Bool = false) {
        let plans = cards.map { card in (card, card.surfaceTree.map { ($0.id, Self.pane($0.id)) }) }
        let lone = splits.map { ($0, Self.pane($0.pane.id)) }
        let agents = Set((plans.flatMap { $0.1.map(\.1) } + lone.map(\.1)).compactMap { if case .ask(let agent) = $0 { agent } else { nil } })
        let missing = agents.filter { !Self.skillInstalled(for: $0) }
        guard missing.isEmpty || offered else {
            offerSkills(window: window) { [weak self] in self?.run(cards, splits: splits, window: window, offered: true) }
            return
        }
        for (card, panes) in plans {
            if panes.contains(where: { $0.1 == .keeps }) { continue }
            let ask = panes.compactMap { id, pane in if case .ask(let agent) = pane { (id, agent) } else { nil } }
            guard !ask.isEmpty else {
                card.closeCard(confirm: false)
                continue
            }
            card.checkingClose = true
            for (id, agent) in ask {
                alone.remove(id)
                self.ask(id, agent, in: card)
            }
            let ids = ask.map(\.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) { [weak self, weak card] in
                MainActor.assumeIsolated {
                    guard let self, let card, ids.contains(where: { self.asked[$0] === card }) else { return }
                    self.stop(card)
                }
            }
        }
        for (split, plan) in lone {
            let id = split.pane.id
            switch plan {
            case .keeps: continue
            case .closes: Self.close(split.pane)
            case .ask(let agent):
                alone.insert(id)
                ask(id, agent, in: split.card)
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) { [weak self] in
                    MainActor.assumeIsolated {
                        if self?.alone.remove(id) != nil { self?.asked[id] = nil }
                    }
                }
            }
        }
    }

    private func ask(_ id: UUID, _ agent: HookAgent, in card: CardController) {
        asked[id] = card
        if PaneSleep.shared.phase(id) == nil {
            PaneTyping.type(id, [.text(Self.prompt(for: agent)), .enter])
        } else {
            askAwake(id, agent)
        }
    }

    /// A sleeping pane wakes first, and is asked once its Claude is back,
    /// idle with an empty input box; until the check times out.
    private func askAwake(_ id: UUID, _ agent: HookAgent) {
        guard asked[id] != nil else { return }
        PaneSleep.shared.wake(id)
        guard PaneSleep.shared.phase(id) == nil, ClaudeRuntime.shared.phase(id).isOff,
              let view = PaneTyping.surface(id), CanvasController.shared?.inputBox(of: view) == .empty else {
            DispatchQueue.main.asyncAfter(deadline: .now() + CanvasController.deliveryRetry) { [weak self] in
                MainActor.assumeIsolated { self?.askAwake(id, agent) }
            }
            return
        }
        PaneTyping.type(id, [.text(Self.prompt(for: agent)), .enter])
    }

    func userVarChanged(_ surface: Ghostty.SurfaceView, name: String, value: String) {
        guard name == Self.userVarName else { return }
        guard let card = asked.removeValue(forKey: surface.id) else {
            if value == "done" { Self.close(surface) }
            return
        }
        if alone.remove(surface.id) != nil {
            if value == "done" { Self.close(surface) }
            return
        }
        guard value == "done" else {
            stop(card)
            return
        }
        guard !asked.values.contains(where: { $0 === card }) else { return }
        card.checkingClose = false
        card.closeCard(confirm: false)
    }

    /// Close one pane, in a card or a window, without asking.
    private static func close(_ surface: Ghostty.SurfaceView) {
        NotificationCenter.default.post(
            name: Ghostty.Notification.ghosttyCloseSurface,
            object: surface,
            userInfo: ["process_alive": false])
    }

    /// The card stays open: forget its other panes' answers.
    private func stop(_ card: CardController) {
        asked = asked.filter { $0.value !== card || alone.contains($0.key) }
        card.checkingClose = false
    }

    /// The skill isn't installed: offer Lostty's skills (they go in with its
    /// hooks), then `retry`. Cancel calls the check off.
    private func offerSkills(window: NSWindow, retry: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "Install Wex's skills?"
        alert.informativeText = "The check asks each agent with Wex's wex-close-check skill. Wex installs its "
            + "skills with its hooks, in ~/.claude/skills and ~/.codex/skills."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let result = ClaudeHooksCLI().run("install")
            guard result.exitCode == 0 else {
                let failed = NSAlert()
                failed.alertStyle = .warning
                failed.messageText = "Wex could not install its skills"
                failed.informativeText = result.stderr.isEmpty ? "Unknown error." : result.stderr
                failed.beginSheetModal(for: window)
                return
            }
            retry()
        }
    }
}
#endif
