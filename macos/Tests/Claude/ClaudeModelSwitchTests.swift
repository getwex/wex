#if os(macOS)
import Foundation
import LosttyRemote
import Testing
@testable import Lostty

struct ClaudeModelSwitchTests {
    @Test func readsTheCatalogInOrder() {
        let json = #"""
        {"catalog": {"config": {"models": [
            {"id": "claude-opus-5-5", "name": "Opus 5.5"},
            {"id": "claude-fable-5-2", "name": "Fable 5.2"},
            {"id": "claude-opus-5-5", "name": "Again"},
            {"id": "bad id; rm", "name": "Bad"},
            {"id": "claude-x"}
        ]}}}
        """#
        #expect(ClaudeModelSwitch.models(fromCatalog: Data(json.utf8)) == [
            AgentModel(id: "claude-opus-5-5", name: "Opus 5.5"),
            AgentModel(id: "claude-fable-5-2", name: "Fable 5.2"),
            AgentModel(id: "claude-x", name: "claude-x"),
        ])
    }

    @Test func noCatalogFallsBackToTheAliases() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(ClaudeModelSwitch.models(in: folder) == TerminalAgent.claude.fallbackModels + [AgentModel(id: "haiku", name: "Haiku")])
    }

    @Test func aModelIdReadsAsItsName() {
        #expect(ClaudeModelSwitch.readable("claude-haiku-5-5") == "Haiku 5.5")
        #expect(ClaudeModelSwitch.readable("claude-opus-5-5[1m]") == "Opus 5.5")
        #expect(ClaudeModelSwitch.readable("claude-haiku-4-5-20251001") == "Haiku 4.5")
        #expect(ClaudeModelSwitch.readable("sonnet") == "sonnet")
    }

    static let picker = """
    ───────────────────────────────────
      Select model
      Your pick is the default for new sessions. For other models, use --model.

        1.  Default (recommended)  Opus 5.5 · For complex work and everyday tasks
        2.  Opus 5.5               For complex work and everyday tasks
        3.  Fable 5.2              For your toughest challenges
        4.  Sonnet 5.5             Most efficient for simpler tasks
      ❯ 5.  Haiku 5.5 ✔            Fastest for quick answers
        ▸   More models

      ↑/↓ to navigate · s to use this session only · enter to save · esc to cancel
    """

    @Test func readsClaudesModelPicker() {
        let picker = ClaudeModelQueue.picker(in: Self.picker)
        #expect(picker == .init(rows: ["Default (recommended)", "Opus 5.5", "Fable 5.2", "Sonnet 5.5", "Haiku 5.5", "More models"],
                                pointed: 4, more: 5, moreOpen: false))
        #expect(ClaudeModelQueue.picker(in: "❯ /model") == nil)
        let rows = picker?.rows ?? []
        #expect(ClaudeModelQueue.row(of: AgentModel(id: "sonnet", name: "Sonnet"), in: rows) == 3)
        #expect(ClaudeModelQueue.row(of: AgentModel(id: "claude-fable-5-2", name: "Fable 5.2"), in: rows) == 2)
        #expect(ClaudeModelQueue.row(of: AgentModel(id: "claude-haiku-4-5", name: "Haiku 4.5"), in: rows) == nil)
    }
}

@MainActor
struct ClaudeModelQueueTests {
    let pane = UUID()
    let sonnet = AgentModel(id: "claude-sonnet-5-5", name: "Sonnet 5.5")

    /// A pane the test runs by hand: what Claude is doing, what's in its
    /// box, and every key Lostty sent it, in order.
    final class Pane {
        var idle: Bool? = true
        var input = TicketDelivery.Input.empty
        var draft = TicketDelivery.Draft.empty
        var asks = false
        /// What the screen shows; a picker's ❯ moves with the arrows sent.
        var screen = ""
        var sent: [String] = []
        var switched: [UUID: ClaudeModelQueue.Switch] = [:]
        var later: [@MainActor () -> Void] = []

        @MainActor
        func runLater() {
            let work = later
            later = []
            work.forEach { $0() }
        }
    }

    func queue(_ fake: Pane) -> ClaudeModelQueue {
        ClaudeModelQueue(hands: .init(
            idle: { _ in fake.idle },
            input: { _ in fake.input },
            draft: { _, _ in fake.draft },
            keys: { _, keys in
                let name = [ClaudeModelQueue.stashKey: "ctrl-s", ClaudeModelQueue.cutKeys: "cut",
                            ClaudeModelQueue.pasteKey: "paste", ClaudeModelQueue.returnKey: "return",
                            ClaudeModelQueue.upKey: "up", ClaudeModelQueue.downKey: "down", ClaudeModelQueue.escapeKey: "esc"][keys] ?? keys
                fake.sent.append(name)
                if name == "up" || name == "down" { fake.screen = Self.move(fake.screen, name == "up" ? -1 : 1) }
                return true
            },
            type: { _, text in fake.sent.append(text); return true },
            asksToSwitch: { _ in fake.asks },
            screen: { _ in fake.screen },
            switched: { pane, next in fake.switched[pane] = next },
            schedule: { _, work in fake.later.append(work) }))
    }

    /// The picker's ❯ moved `by` rows.
    static func move(_ screen: String, _ by: Int) -> String {
        var lines = screen.components(separatedBy: "\n")
        let rows = lines.indices.filter { lines[$0].contains(".  ") || lines[$0].contains("More models") }
        guard let at = rows.firstIndex(where: { lines[$0].contains("❯") }),
              rows.indices.contains(at + by) else { return screen }
        lines[rows[at]] = lines[rows[at]].replacingOccurrences(of: "❯", with: " ")
        let next = rows[at + by]
        lines[next] = "  ❯" + lines[next].dropFirst(3)
        return lines.joined(separator: "\n")
    }

    func runAll(_ fake: Pane) {
        for _ in 0..<80 where !fake.later.isEmpty { fake.runLater() }
    }

    /// `/model <id>` would make it the default for every new session: the picker's `s` is for this one.
    @Test func anIdleClaudeSwitchesThisSessionOnlyInThePicker() {
        let fake = Pane()
        let switches = queue(fake)
        switches.pick(sonnet, in: pane, current: "Haiku 5.5")
        #expect(fake.sent == ["/model"])
        #expect(switches.queued.isEmpty)
        fake.runLater()
        #expect(fake.sent == ["/model"])
        fake.screen = ClaudeModelSwitchTests.picker
        runAll(fake)
        #expect(fake.sent == ["/model", "up", "s"])
        #expect(!fake.sent.contains { $0.hasPrefix("/model ") })
    }

    @Test func aModelUnderMoreModelsOpensItAndOneNotThereIsLeftWithEscape() {
        let fake = Pane()
        fake.screen = ClaudeModelSwitchTests.picker
        let switches = queue(fake)
        switches.pick(AgentModel(id: "claude-haiku-4-5", name: "Haiku 4.5"), in: pane, current: "Haiku 5.5")
        fake.runLater()
        fake.runLater()
        #expect(fake.sent == ["/model", "down", "return"])
        runAll(fake)
        #expect(fake.sent.last == "esc")
        #expect(!fake.sent.contains("s"))
    }

    @Test func aWorkingClaudeSwitchesOnceItsTurnEnds() {
        let fake = Pane()
        fake.idle = false
        let switches = queue(fake)
        switches.pick(sonnet, in: pane, current: "Opus 5.5")
        #expect(fake.sent.isEmpty)
        #expect(switches.queued[pane]?.model == sonnet)
        fake.runLater()
        #expect(fake.sent.isEmpty)
        fake.idle = true
        fake.runLater()
        #expect(fake.sent == ["/model"])
        #expect(switches.queued.isEmpty)
    }

    @Test func typedTextIsStashedAndTheSwitchTypedAfter() {
        let fake = Pane()
        fake.input = .typed
        let switches = queue(fake)
        switches.pick(sonnet, in: pane, current: "Opus 5.5")
        #expect(fake.sent == ["ctrl-s"])
        fake.runLater()
        #expect(fake.sent == ["ctrl-s", "/model"])
        #expect(switches.queued.isEmpty)
    }

    @Test func noInputBoxWaitsAndAGonePaneDropsTheSwitch() {
        let fake = Pane()
        fake.input = .none
        let switches = queue(fake)
        switches.pick(sonnet, in: pane, current: "Opus 5.5")
        fake.runLater()
        #expect(fake.sent.isEmpty)
        #expect(switches.queued[pane]?.model == sonnet)
        fake.idle = nil
        fake.runLater()
        #expect(switches.queued.isEmpty)
    }

    @Test func claudesSwitchQuestionIsAnsweredYes() {
        let fake = Pane()
        fake.screen = ClaudeModelSwitchTests.picker
        let switches = queue(fake)
        switches.pick(sonnet, in: pane, current: "Haiku 5.5")
        fake.runLater()
        fake.runLater()
        #expect(fake.sent == ["/model", "up", "s"])
        fake.screen = ""
        fake.asks = true
        fake.runLater()
        #expect(fake.sent == ["/model", "up", "s", "return"])
        fake.runLater()
        #expect(fake.sent == ["/model", "up", "s", "return"])
    }

    @Test func noQuestionMeansNoReturnAfterAFewLooks() {
        let fake = Pane()
        fake.screen = ClaudeModelSwitchTests.picker
        let switches = queue(fake)
        switches.pick(sonnet, in: pane, current: "Haiku 5.5")
        fake.runLater()
        fake.runLater()
        fake.screen = ""
        for _ in 0...ClaudeModelQueue.confirmTries { fake.runLater() }
        #expect(fake.sent == ["/model", "up", "s"])
        fake.asks = true
        fake.runLater()
        #expect(fake.sent == ["/model", "up", "s"])
    }

    @Test func theQuestionIsReadOffTheScreen() {
        let dialog = "Switch model?\nYour next response will be slower and use more tokens\n❯ 1. Yes, switch to Sonnet 5.5\n  2. No, go back"
        #expect(ClaudeModelQueue.asksToSwitch(in: dialog))
        #expect(!ClaudeModelQueue.asksToSwitch(in: "❯ /model claude-sonnet-5-5"))
    }

    let luna = AgentModel(id: "gpt-6-luna", name: "GPT-6-Luna")

    @Test func anIdleCodexSwitchesAtOnceAndTheBarLearnsItsModel() {
        let fake = Pane()
        fake.input = .none
        let switches = queue(fake)
        switches.pick(luna, in: pane, agent: .codex, current: "GPT-6.1-Sol")
        #expect(fake.sent == ["/model gpt-6-luna"])
        #expect(fake.switched[pane] == .init(model: luna, agent: .codex))
    }

    @Test func oneTypedLineIsCutAndPastedBackAroundTheSwitch() {
        let fake = Pane()
        fake.draft = .line
        let switches = queue(fake)
        switches.pick(luna, in: pane, agent: .agy, current: "Gemini 4 Neon (High)")
        #expect(fake.sent == ["cut"])
        fake.runLater()
        #expect(fake.sent == ["cut", "/model gpt-6-luna"])
        fake.runLater()
        #expect(fake.sent == ["cut", "/model gpt-6-luna", "paste"])
    }

    @Test func severalTypedLinesWaitForAnEmptyBox() {
        let fake = Pane()
        fake.draft = .lines
        let switches = queue(fake)
        switches.pick(luna, in: pane, agent: .codex, current: "GPT-6.1-Sol")
        fake.runLater()
        #expect(fake.sent.isEmpty)
        #expect(switches.queued[pane]?.model == luna)
        fake.draft = .empty
        fake.runLater()
        #expect(fake.sent == ["/model gpt-6-luna"])
        #expect(switches.queued.isEmpty)
    }

    @Test func pickingTheCurrentModelOrCancellingDropsAWaitingSwitch() {
        let fake = Pane()
        fake.idle = false
        let switches = queue(fake)
        switches.pick(sonnet, in: pane, current: "Opus 5.5")
        switches.pick(AgentModel(id: "claude-opus-5-5", name: "Opus 5.5"), in: pane, current: "Opus 5.5")
        #expect(switches.queued.isEmpty)
        switches.pick(sonnet, in: pane, current: "Opus 5.5")
        switches.cancel(pane)
        fake.idle = true
        fake.runLater()
        #expect(fake.sent.isEmpty)
    }
}

struct AgentDraftTests {
    @Test func codexAndGeminiHooksNameTheirModel() {
        #expect(ClaudeMessage.model(#"{"v":1,"state":"idle","kind":"codex","model":"gpt-6.1-sol"}"#) == "gpt-6.1-sol")
        #expect(ClaudeMessage.model(#"{"v":1,"state":"busy","kind":"agy","model":"a b"}"#) == nil)
        #expect(ClaudeMessage.model(#"{"v":1,"state":"busy"}"#) == nil)
    }

    let rule = String(repeating: "─", count: 40)

    @Test func codexBoxEmptyOneLineOrMore() {
        let footer = "  GPT-6.1-Sol low · ~/agent-test"
        let empty = "› earlier prompt\n\n• reply\n\n› Ask Codex to do anything\n\n\(footer)"
        #expect(TicketDelivery.draft(in: empty, of: .codex) == .empty)
        let faint = "\u{1B}[1m›\u{1B}[0m \u{1B}[2mAsk a follow-up question\u{1B}[0m\n\n\(footer)"
        #expect(TicketDelivery.draft(in: faint, of: .codex) == .empty)
        #expect(TicketDelivery.draft(in: "› one line draft\n\n\(footer)", of: .codex) == .line)
        #expect(TicketDelivery.draft(in: "› one line draft\n  second line\n\n\(footer)", of: .codex) == .lines)
    }

    @Test func codexPickerAndAShellAreNoBox() {
        let picker = "  Select Model and Effort\n› 2. GPT-6.1-Sol (current)  Previous generation\n\n  enter select · esc back"
        #expect(TicketDelivery.draft(in: picker, of: .codex) == .none)
        #expect(TicketDelivery.draft(in: "~/agent-test $ ls\n~/agent-test $", of: .codex) == .none)
    }

    @Test func geminiBoxEmptyOneLineOrMore() {
        let footer = "? for shortcuts                auto · Gemini 4 Neon · high"
        let empty = "\(rule)\n> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)\n\(rule)\n\(footer)"
        #expect(TicketDelivery.draft(in: empty, of: .agy) == .empty)
        #expect(TicketDelivery.draft(in: "\(rule)\n>\n\(rule)\n\(footer)", of: .agy) == .empty)
        // A narrow tab cuts the hint short.
        #expect(TicketDelivery.draft(in: "\(rule)\n> Auto mode: edits & safe commands auto-ap...\n\(rule)\n\(footer)", of: .agy) == .empty)
        #expect(TicketDelivery.draft(in: "\(rule)\n> fix the login bug...\n\(rule)\n\(footer)", of: .agy) == .line)
        #expect(TicketDelivery.draft(in: "\(rule)\n> one line draft\n\(rule)\n\(footer)", of: .agy) == .line)
        #expect(TicketDelivery.draft(in: "\(rule)\n> one\n  two\n\(rule)\n\(footer)", of: .agy) == .lines)
        #expect(TicketDelivery.draft(in: "> Yes, I trust this folder\n  No, exit", of: .agy) == .none)
    }
}
#endif
