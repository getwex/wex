#if os(macOS)
import Foundation
import LosttyRemote

/// How the Queue panel gets a terminal's card without typing into it. A
/// Claude terminal's conversation is copied in the background (`--resume
/// --fork-session`), asked for its queue once, and thrown away: the copy
/// reads the conversation from the cache, so it costs about what asking in
/// the terminal would, and the terminal never sees it. It can't run
/// anything (`dontAsk`, hooks off). Any other agent, or a Claude whose
/// conversation Wex doesn't know yet, gets the small model reading the end
/// of the terminal's text instead.
enum QueueAsk {
    static let timeout: TimeInterval = 120
    /// How much of the terminal's text the small model reads.
    static let screenLines = 600

    static let format = """
        Answer with only one JSON object, no tools, no prose, no code fence:
        {"title":"Queue","head":["TASK","FROM"],"rows":[{"cells":["<task in a few plain words>","you"],"state":"working","note":"<a few words>"}],"next":"<one sentence>"}
        Rows, in this order: "working", the task on now; "next", queued, in order, each task starting with its number ("1 ", "2 "); "you", waiting on the owner, its note the question in a few words; "done", finished today, its note "installed" or "waiting to install". FROM is "you", or "you, via <terminal>" for a request another terminal passed on. At most 10 rows. No commit hashes, paths or flags. Only this session's own tasks: one passed to another terminal is no longer here. "next" says what comes next and how to change the order.
        """

    /// What the copy of a Claude conversation is asked.
    static let forkPrompt = "Wex's Queue panel asks, in the background, for this session's queue of tasks. " + format

    /// What the small model is asked, about `screen`.
    static func screenPrompt(_ screen: String) -> String {
        "Below is the end of a terminal where a coding agent works for its owner. List the agent's queue of tasks from it. "
            + format + "\n\nThe terminal's text:\n" + screen
    }

    static func forkArguments(conversation: String, model: String?) -> [String] {
        ["-p", "--resume", conversation, "--fork-session", "--no-session-persistence",
         "--permission-mode", "dontAsk", "--max-turns", "1", "--output-format", "json"]
            + (model.map { ["--model", $0] } ?? []) + OrcaModelCalls.hooksOff
    }

    /// The JSON object in a reply, fence or words around it or not.
    static func json(in reply: String) -> String? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end else { return nil }
        let text = String(reply[start...end])
        guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) is [String: Any] else { return nil }
        return text
    }

    /// The tokens of the run itself: `modelUsage` counts the whole
    /// conversation it was copied from.
    static func ownTokens(_ stdout: String) -> TokenCounts? {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(stdout.utf8))) as? [String: Any],
              let usage = object["usage"] as? [String: Any] else { return nil }
        func int(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        return TokenCounts(
            input: int("input_tokens"), output: int("output_tokens"),
            cacheWrite: int("cache_creation_input_tokens"), cacheRead: int("cache_read_input_tokens"))
    }

    /// The card for `pane`, or why there's none.
    @MainActor
    static func card(for pane: UUID, agent: TerminalAgent?) async -> Result<String, SummaryError> {
        let view = PaneTyping.surface(pane)
        let folder = view?.pwd
        let conversation = LastSessionStore.shared.conversation(in: pane)
        if agent == .claude, let folder, let conversation, conversation.agent == HookAgent.claude.rawValue,
           case .success(let card) = await fork(conversation, folder: folder) {
            return .success(card)
        }
        let screen = await Task.detached { Self.screen(of: pane) }.value
            ?? view.map { TicketDelivery.screen(of: $0) } ?? ""
        guard !screen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.failed("The terminal shows nothing to read yet."))
        }
        let kind = await Task.detached(priority: .userInitiated) { Summarizer.detect() }.value
        let reply = await Summarizer.run(
            kind, prompt: screenPrompt(screen), handle: RunHandle(), ledger: OrcaUsage.ledger, source: .queue)
        return await Task.detached { reply.flatMap(render) }.value
    }

    static func fork(_ conversation: PaneConversation, folder: String) async -> Result<String, SummaryError> {
        await Task.detached(priority: .userInitiated) {
            guard let claude = ClaudeCLI.locate() else { return .failure(.failed("Claude isn't on this Mac.")) }
            let result = ProcessRunner.run(
                claude, forkArguments(conversation: conversation.id, model: conversation.model), cwd: folder,
                environment: Summarizer.environment(for: claude), inheritEnvironment: false,
                stdin: forkPrompt, timeout: timeout)
            if let tokens = result.flatMap({ ownTokens($0.stdout) }) {
                OrcaUsage.ledger.record([conversation.model ?? "claude": tokens], source: .queue)
            }
            return ClaudeCLI.interpret(result, cancelled: false).flatMap(render)
        }.value
    }

    /// The card `wex +card` draws from the reply's JSON.
    static func render(_ reply: String) -> Result<String, SummaryError> {
        guard let json = json(in: reply) else { return .failure(.failed("The answer had no card in it.")) }
        guard let wex = Bundle.main.executableURL?.path,
              let result = ProcessRunner.run(wex, ["+card"], stdin: json, timeout: 10), result.status == 0 else {
            return .failure(.failed("Wex couldn't draw the card."))
        }
        return .success(result.stdout.trimmingCharacters(in: .newlines))
    }

    /// The end of the tmux pane showing `pane`, joined lines and all.
    private static func screen(of pane: UUID) -> String? {
        let client = TmuxClient(timeout: 1)
        guard let panes = client.run(["list-panes", "-a", "-F", "#{@lostty_surface}\t#{pane_id}"]),
              let target = panes.split(separator: "\n").map({ $0.split(separator: "\t", maxSplits: 1) })
              .first(where: { $0.count == 2 && $0[0] == pane.uuidString })?[1] else { return nil }
        return client.run(["capture-pane", "-p", "-J", "-S", "-\(screenLines)", "-t", String(target)])
    }
}
#endif
