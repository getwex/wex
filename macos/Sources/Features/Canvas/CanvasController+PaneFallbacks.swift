#if os(macOS)
import Foundation
import LosttyRemote

/// What a pane's shell or hooks never said, read from its tmux pane: its
/// folder (for the title bar's branch) and the agent it runs (for the
/// logo). An agent started with the pane, or one restored after Restart to
/// Update, may run before the shell reports where it is, and Gemini's
/// hooks speak only once it works.
extension CanvasController {
    struct PaneFacts: Equatable {
        var surface: UUID
        var command: String
        var folder: String
        /// Its terminal as `ps` names it, such as `ttys063`.
        var tty = ""
    }

    static let paneFactsFormat = "#{@lostty_surface}\t#{@lostty_owner}\t#{pane_current_command}\t#{pane_current_path}\t#{pane_tty}"

    /// Each pane of Lostty `pid`, from `list-panes -a -F paneFactsFormat`.
    nonisolated static func paneFacts(_ output: String, ownedBy pid: Int32) -> [PaneFacts] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 5, Int32(f[1]) == pid, let surface = UUID(uuidString: f[0]), f[3].hasPrefix("/") else { return nil }
            return PaneFacts(surface: surface, command: f[2], folder: f[3], tty: f[4].replacingOccurrences(of: "/dev/", with: ""))
        }
    }

    /// The agent a pane's running program is, by its process name. Claude
    /// Code names its process after its version, such as `2.1.340`.
    nonisolated static func agent(running command: String) -> TerminalAgent? {
        switch command.lowercased() {
        case "agy", "antigravity": .agy
        case "codex": .codex
        case "claude": .claude
        case let name where isVersion(name): .claude
        default: nil
        }
    }

    /// What's running in front on each terminal, for `agents(in:)`.
    nonisolated static let processesArguments = ["-axo", "pid=,ppid=,tty=,stat=,comm="]

    /// The agent in front on each terminal, from `ps processesArguments`.
    /// tmux names only the first program in front, and an agent started
    /// with its pane (LOSTTY_START) has a shell before it there. An agent
    /// another one started doesn't count.
    nonisolated static func agents(in processes: String) -> [String: TerminalAgent] {
        var parents: [Int32: Int32] = [:]
        var found: [(pid: Int32, tty: String, agent: TerminalAgent)] = []
        for line in processes.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true).map(String.init)
            guard f.count == 5, let pid = Int32(f[0]), let parent = Int32(f[1]) else { continue }
            parents[pid] = parent
            let name = (f[4].trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent
            if f[3].contains("+"), let agent = agent(running: name) { found.append((pid, f[2], agent)) }
        }
        let agents = Set(found.map(\.pid))
        var out: [String: TerminalAgent] = [:]
        for (pid, tty, agent) in found {
            var above = parents[pid]
            var steps = 0
            while let next = above, next > 1, !agents.contains(next), steps < 64 {
                above = parents[next]
                steps += 1
            }
            if above.map(agents.contains) != true { out[tty] = agent }
        }
        return out
    }

    private nonisolated static func isVersion(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    /// The panes `readPaneFacts` has looked behind the shell of.
    private static var lookedBehind: Set<UUID> = []

    func readPaneFacts() {
        let pid = ProcessInfo.processInfo.processIdentifier
        Task { @MainActor [weak self] in
            let listed = await Task.detached(priority: .utility) {
                TmuxClient().run(["list-panes", "-a", "-F", Self.paneFactsFormat])
            }.value
            guard let self, let listed else { return }
            let facts = Self.paneFacts(listed, ownedBy: pid)
            // A shell in front may have an agent behind it, started with the
            // pane: looked for once a pane, as one typed later shows itself.
            let known = PaneAgentModels.shared.agents
            let unsure = facts.map(\.surface).filter { !Self.lookedBehind.contains($0) }
            Self.lookedBehind.formUnion(unsure)
            let behind = facts.contains(where: {
                unsure.contains($0.surface) && known[$0.surface] == nil && Self.agent(running: $0.command) == nil
            }) ? await Task.detached(priority: .utility) {
                Self.agents(in: ProcessRunner.run("/bin/ps", Self.processesArguments, timeout: 5)?.stdout ?? "")
            }.value : [:]
            let mine = Set(cards.flatMap { $0.surfaceTree.map(\.id) })
            let skins = SkinsRuntime.shared.manager
            var named = false
            for facts in facts where mine.contains(facts.surface) {
                if skins.panes[facts.surface]?.pwd == nil { skins.pwdChanged(facts.surface, pwd: facts.folder) }
                if PaneAgentModels.shared.agents[facts.surface] == nil, !PaneAgentModels.shared.justQuit(facts.surface),
                   let agent = Self.agent(running: facts.command) ?? behind[facts.tty] {
                    PaneAgentModels.shared.saw(facts.surface, agent)
                    named = true
                }
            }
            // Its name, from its tmux session, shows once its agent is known.
            if named { for card in cards { card.applyTitleToWindow() } }
        }
    }
}
#endif
