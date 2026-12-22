#if os(macOS)
import LosttyRemote
import Testing
@testable import Lostty

struct RecapTitlesTests {
    @MainActor @Test func aNamedTopicStandsInForClaudesOwnAndForAnOlderClaim() {
        #expect(CardController.topic(title: "✳ Handoff open question", claim: nil, recap: "Canvas dock glass restyle")
            == "✳ Canvas dock glass restyle")
        #expect(CardController.topic(title: "◐ Handoff open question", claim: nil, recap: "Canvas dock glass restyle")
            == "◐ Canvas dock glass restyle")
        #expect(CardController.topic(title: "✳ Handoff open question", claim: "recap titles", recap: "Canvas dock")
            == "✳ Canvas dock")
        #expect(CardController.topic(title: "✳ Handoff open question", claim: "recap titles", recap: nil)
            == "✳ recap titles")
        // Claude quit: its recap no longer says what the pane does.
        #expect(CardController.topic(title: "zsh", claim: nil, recap: "Canvas dock glass restyle") == "zsh")
    }

    @MainActor @Test func aTerminalsFirstTopicIsWhatItSaidItWorksOnElseItsRecapElseClaudesTitle() {
        #expect(PaneName.firstTopic(title: "✳ Wake fix", claim: "Sleep cover B", recap: "Tab titles") == "Sleep cover B")
        #expect(PaneName.firstTopic(title: "✳ Wake fix", claim: nil, recap: "Tab titles") == "Tab titles")
        #expect(PaneName.firstTopic(title: "⠂ Wake fix", claim: "  ", recap: nil) == "Wake fix")
        // Claude's default, a bare mark, a shell's command line or a folder name nothing.
        #expect(PaneName.firstTopic(title: "✳ Claude Code", claim: nil, recap: nil) == nil)
        #expect(PaneName.firstTopic(title: "✳", claim: nil, recap: nil) == nil)
        #expect(PaneName.firstTopic(title: "npm test -- --token=abc", claim: nil, recap: nil) == nil)
        #expect(PaneName.firstTopic(title: "cd '/repo' && claude --resume x", claim: nil, recap: nil) == nil)
        #expect(PaneName.firstTopic(title: "~/repo", claim: nil, recap: nil) == nil)
        // After /clear, Claude's title still names the old work until it titles the new one.
        #expect(PaneName.firstTopic(title: "✳ Wake fix", claim: nil, recap: nil, ended: "Wake fix") == nil)
        #expect(PaneName.firstTopic(title: "✳ Tab names", claim: nil, recap: nil, ended: "Wake fix") == "Tab names")
    }

    @MainActor @Test func theFeatureItSaysItWorksOnNamesItUnderYourNameOrItsOpenersAndOverAnyTopic() {
        let settled = OrcaRowTitles.Row(title: "Wex multiplayer research", named: true)
        let yours = OrcaRowTitles.Row(title: "Mine", named: nil)
        #expect(PaneName.given(row: settled, feature: "Work ends with its feature") == "Work ends with its feature")
        #expect(PaneName.given(row: yours, feature: "Work ends with its feature") == "Mine")
        #expect(PaneName.given(row: settled, feature: " ") == "Wex multiplayer research")
        #expect(PaneName.given(row: nil, feature: nil) == nil)
    }

    @MainActor @Test func aNameLeavesOutTheAgentItsIconShows() {
        let names = [
            "Settings redesign: Claude": "Settings redesign",
            "Settings redesign: Codex 6.3 Astra": "Settings redesign",
            "Settings redesign: Gemini Neon": "Settings redesign",
            "Astra 6.3: Wex View review + refactor": "Wex View review + refactor",
            "Gemini: photo with words design": "Photo with words design",
            "Gemini Neon: icon exits": "Icon exits",
            "Design + build: Wex view v2 (Astra)": "Design + build: Wex view v2",
            "UI design page: Gemini's own take": "UI design page",
            "Review: helper terminals system (Gemini)": "Review: helper terminals system",
            "Steady names with Claude Opus 5.5": "Steady names",
            // Nothing but the work: unchanged.
            "Review: when helpers close": "Review: when helpers close",
            "Wex View v2: the code pane": "Wex View v2: the code pane",
            "Neon sign animation": "Neon sign animation",
            // All agent: left as it is.
            "Claude": "Claude",
        ]
        for (title, name) in names { #expect(PaneName.withoutAgent(title) == name, "\(title)") }
        #expect(PaneName.given(row: OrcaRowTitles.Row(title: "Settings redesign: Claude"), feature: nil) == "Settings redesign")
    }

    @MainActor @Test func aSettledNameHoldsUntilYouRenameItOrItsConversationEnds() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rows-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let rows = OrcaRowTitles(url: url)
        let pane = UUID(), opened = UUID()
        rows.settle("Sleep cover B", for: pane)
        rows.settle("Tab titles", for: pane)
        #expect(rows.rows[pane.uuidString]?.title == "Sleep cover B")
        #expect(OrcaRowTitles(url: url).rows[pane.uuidString]?.title == "Sleep cover B")
        // A new conversation names it again; your name stays through one.
        rows.conversationEnded(pane)
        #expect(rows.rows[pane.uuidString]?.title == nil)
        rows.rename("Mine", for: pane)
        rows.conversationEnded(pane)
        #expect(rows.rows[pane.uuidString]?.title == "Mine")
        // So does the title its opener gave it.
        rows.set("Review: titles", for: opened, open: [pane.uuidString, opened.uuidString])
        rows.settle("Something else", for: opened)
        rows.conversationEnded(opened)
        #expect(rows.rows[opened.uuidString]?.title == "Review: titles")
    }

    @Test func theLastTurnIsYourLatestMessageThatWorkedAndTheAgentsWordsAfterIt() {
        let file = """
        {"type":"user","origin":{"kind":"human"},"message":{"content":"Fix the pan flash"}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/repo/a.swift"}}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Fixed."}]}}
        {"type":"user","origin":{"kind":"human"},"message":{"content":"Pass this to the side menu terminal"}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"SendMessage","input":{"to":"x"}}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Sent."}]}}
        {"type":"user","origin":{"kind":"human"},"message":{"content":"Now look at terminal names"}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git commit -m x"}}]}}
        {"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Names come from 7 places."}]}}
        {"type":"user","isMeta":true,"origin":{"kind":"peer"},"message":{"content":"Another Claude session sent a message"}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Replied to the peer."}]}}
        """
        #expect(RecapTitles.lastTurn(in: file) == LastTurn(
            asked: "Now look at terminal names", reply: "Names come from 7 places.\nReplied to the peer.", worked: true))
        let asked = file.components(separatedBy: "\n").prefix(6).joined(separator: "\n")
        #expect(RecapTitles.lastTurn(in: asked) == LastTurn(asked: "Fix the pan flash", reply: "Fixed.", worked: true))
    }

    @Test func aMessageWithoutAMarkIsYoursUnlessItsAHookNoteOrTagged() {
        #expect(RecapTitles.isYours(["type": "user", "message": ["content": "Make the menu wider"]]))
        #expect(!RecapTitles.isYours(["type": "user", "isMeta": true, "message": ["content": "Make the menu wider"]]))
        #expect(!RecapTitles.isYours(["type": "user", "message": ["content": "<cross-session-message from=x>hi"]]))
        #expect(!RecapTitles.isYours(["type": "user", "origin": ["kind": "peer"], "message": ["content": "hi"]]))
    }

    @Test func yourMessageBuriedUnderALongTurnsOutputIsStillFound() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let filler = "{\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"content\":\"\(String(repeating: "x", count: 1000))\"}]}}\n"
        let text = "{\"type\":\"user\",\"origin\":{\"kind\":\"human\"},\"message\":{\"content\":\"Rename the zones\"}}\n"
            + String(repeating: filler, count: 1200)
            + "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Edit\",\"input\":{}}]}}\n"
            + "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"Renamed.\"}]}}\n"
        try Data(text.utf8).write(to: file)
        #expect(RecapTitles.lastTurn(atPath: file.path) == LastTurn(asked: "Rename the zones", reply: "Renamed.", worked: true))
    }

    @Test func aTurnsPromptKeepsTheCurrentTitleInView() {
        let prompt = RecapTitles.prompt(LastTurn(asked: "Add a usage split", reply: "Drawn."), now: "Terminal names")
        #expect(prompt.contains("Its title now is \"Terminal names\""))
        #expect(prompt.contains("Developer: Add a usage split"))
        #expect(!RecapTitles.prompt(LastTurn(asked: "a", reply: "b"), now: nil).contains("Its title now"))
    }

    @Test func theLatestRecapIsReadWithoutItsConfigHint() {
        let file = """
        {"type":"system","subtype":"away_summary","content":"We're polishing the dock. (disable recaps in /config)"}
        {"type":"user","message":{"content":"say \\"away_summary\\" here"}}
        {"type":"system","subtype":"away_summary","content":"You're adding recap titles. Next: try it. (disable recaps in /config)"}
        {"type":"system","subtype":"turn_duration"}
        {"type":"user","message":{"content":"the word \\"away_summary\\" in a prompt"}}
        """
        #expect(RecapTitles.latestRecap(in: file) == "You're adding recap titles. Next: try it.")
        #expect(RecapTitles.latestRecap(in: #"{"type":"system","subtype":"turn_duration"}"#) == nil)
    }

    @Test func aLongFileIsReadFromItsEndEvenWhenTheCutSplitsACharacter() throws {
        let recap = #"{"type":"system","subtype":"away_summary","content":"We're adding recap titles."}"#
        let filler = String(repeating: "✳", count: RecapTitles.tailBytes / 3 + 1) + "\n"
        let url = try conversation(filler + recap + "\n\n")
        defer { try? FileManager.default.removeItem(at: url) }
        // The extra newline moves the cut one byte into a ✳.
        #expect(RecapTitles.readRecap(atPath: url.path, from: nil)?.recap == "We're adding recap titles.")
    }

    @Test func laterReadsSeeOnlyWhatWasAddedAndWaitForAHalfWrittenLine() throws {
        let first = #"{"type":"system","subtype":"away_summary","content":"We're planning pantry."}"# + "\n"
        let url = try conversation(first)
        defer { try? FileManager.default.removeItem(at: url) }
        let start = try #require(RecapTitles.readRecap(atPath: url.path, from: nil))
        #expect(start == RecapRead(recap: "We're planning pantry.", end: UInt64(first.utf8.count)))

        let file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
        try file.write(contentsOf: Data(#"{"type":"user"}"#.utf8) + Data("\n".utf8))
        let quiet = try #require(RecapTitles.readRecap(atPath: url.path, from: start.end))
        #expect(quiet.recap == nil)

        let next = #"{"type":"system","subtype":"away_summary","content":"We're adding --days."}"#
        try file.write(contentsOf: Data(next.prefix(30).utf8))
        let half = try #require(RecapTitles.readRecap(atPath: url.path, from: quiet.end))
        #expect(half == RecapRead(recap: nil, end: quiet.end))

        try file.write(contentsOf: Data((next.dropFirst(30) + "\n").utf8))
        try file.close()
        #expect(RecapTitles.readRecap(atPath: url.path, from: half.end)?.recap == "We're adding --days.")
    }

    @Test func aFileShorterThanWhereReadingGotToIsReadAfresh() throws {
        let url = try conversation(#"{"type":"system","subtype":"away_summary","content":"We're starting over."}"# + "\n")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(RecapTitles.readRecap(atPath: url.path, from: 1_000_000)?.recap == "We're starting over.")
    }

    private func conversation(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recap-\(UUID().uuidString).jsonl")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func anAnswerBecomesItsFirstLineWithoutQuotesOrAPeriod() {
        #expect(RecapTitles.clean("Canvas dock glass restyle") == "Canvas dock glass restyle")
        #expect(RecapTitles.clean("\"Zone ticket board.\"\n") == "Zone ticket board")
        #expect(RecapTitles.clean("**Window Light subagent mode**\nThis names the work.") == "Window Light subagent mode")
        #expect(RecapTitles.clean("  \n") == nil)
        #expect(RecapTitles.clean("Sure, here is a title for the work that this session has been doing") == nil)
    }

    @MainActor @Test func theTitleBarDropsClaudesWorkingMarkAndKnowsClaudeByIt() {
        #expect(CardController.bareTopic(title: "✳ Handoff", claim: "recap titles") == "recap titles")
        #expect(CardController.bareTopic(title: "⠐ Handoff", claim: nil) == "Handoff")
        #expect(CardController.bareTopic(title: "~/projects/app", claim: nil) == "~/projects/app")
        #expect(CardController.titleIsClaude("✳ Handoff"))
        #expect(CardController.titleIsClaude("◐ Handoff"))
        #expect(!CardController.titleIsClaude("zsh"))
    }

    @MainActor @Test func aRestartKeepsEachCardsRecapTitle() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let pane = UUID(), gone = UUID()
        try JSONEncoder().encode([pane.uuidString: "Photos in chats", gone.uuidString: "Old work"]).write(to: url)
        let titles = RecapTitles(store: url)
        #expect(titles.titles[pane] == "Photos in chats")
        // A conversation that ended loses its title, for good.
        titles.forget(gone)
        #expect(RecapTitles(store: url).titles[gone] == nil)
        // Quitting closes every pane, but their titles stay for the next launch.
        titles.quit()
        titles.forget(pane)
        #expect(RecapTitles(store: url).titles[pane] == "Photos in chats")
        // The first turn after the restart watches its conversation again
        // and keeps the title until a newer one is made.
        let again = RecapTitles(store: url)
        let file = try conversation("")
        defer { try? FileManager.default.removeItem(at: file) }
        again.watch(pane, path: file.path)
        #expect(again.titles[pane] == "Photos in chats")
    }

    @MainActor @Test func anAgentsStartLineTitlesTheCardWithItsName() {
        let line = #"agy --mode auto -i "$(cat /x/directive.md)""#
        #expect(CardController.launchedAgent(line) == .agy)
        #expect(CardController.bareTopic(title: line, claim: nil) == "Gemini")
        #expect(CardController.bareTopic(title: "codex -m gpt-6", claim: nil) == "Codex")
        #expect(CardController.bareTopic(title: line, claim: "Photo upload") == "Photo upload")
        #expect(CardController.launchedAgent("agyle") == nil)
        #expect(CardController.launchedAgent("claude --resume x") == nil)
    }

    @MainActor @Test func wakingKeepsTheTopicTheCardSleptWith() {
        let line = "cd '/repo/wt-7' && claude --resume 'b1f5' --name 'Gemini: sleeping look' --model 'opus'"
        #expect(CardController.bareTopic(title: line, claim: nil, recap: "Sleeping terminal cover") == "Sleeping terminal cover")
        #expect(CardController.bareTopic(title: line, claim: "Sleep cover B", recap: nil) == "Sleep cover B")
        #expect(CardController.bareTopic(title: line, claim: nil) == "Claude")
        #expect(CardController.bareTopic(title: "claude --resume x", claim: nil) == "Claude")
        #expect(CardController.bareTopic(title: "cd /repo && make", claim: nil) == "cd /repo && make")
        #expect(CardController.bareTopic(title: "claudette", claim: nil) == "claudette")
    }

    @Test func aPanesFolderAndAgentComeFromTmux() {
        let pane = UUID()
        let out = "\(pane.uuidString)\t42\tantigravity\t/repo/.claude/worktrees/wt-37\t/dev/ttys060\n"
            + "\(UUID().uuidString)\t7\tzsh\t/elsewhere\t/dev/ttys1\n\t42\tzsh\t/x\t/dev/ttys2\n"
        #expect(CanvasController.paneFacts(out, ownedBy: 42)
            == [.init(surface: pane, command: "antigravity", folder: "/repo/.claude/worktrees/wt-37", tty: "ttys060")])
        #expect(CanvasController.agent(running: "antigravity") == .agy)
        #expect(CanvasController.agent(running: "codex") == .codex)
        #expect(CanvasController.agent(running: "2.1.340") == .claude)
        #expect(CanvasController.agent(running: "claude") == .claude)
        #expect(CanvasController.agent(running: "python3.11") == nil)
        #expect(CanvasController.agent(running: "zsh") == nil)
    }

    @Test func anAgentBehindItsPanesShellIsFound() {
        // Started with its pane, a shell stays in front of it; typed, none does.
        let processes = """
         8012  7445 ttys060  Ss   /bin/zsh
        20519  8012 ttys060  S+   /opt/homebrew/Caskroom/antigravity-cli/1.5.20,672/antigravity
        39859  7445 ttys063  Ss   /bin/zsh
        39874 39859 ttys063  S+   /bin/zsh
        39876 39874 ttys063  S+   /opt/homebrew/Caskroom/antigravity-cli/1.5.20,672/antigravity
          500  7445 ttys001  Ss+  -zsh
          600  7445 ttys002  Ss   /bin/zsh
          601   600 ttys002  S    /opt/homebrew/bin/codex
          700  7445 ttys003  Ss   /bin/zsh
          701   700 ttys003  S+   claude
          702   701 ttys003  S+   /bin/sh
          703   702 ttys003  S+   /opt/homebrew/bin/codex

        """
        // Not one in the background, nor one Claude started itself.
        #expect(CanvasController.agents(in: processes) == ["ttys060": .agy, "ttys063": .agy, "ttys003": .claude])
        #expect(CanvasController.agents(in: "").isEmpty)
    }

    @MainActor @Test func aPaneKeepsTheAgentItsHooksNameUntilItsCommandEnds() {
        let pane = UUID()
        PaneAgentModels.shared.saw(pane, .codex)
        #expect(PaneAgentModels.shared.agents[pane] == .codex)
        PaneAgentModels.shared.forget(pane)
        #expect(PaneAgentModels.shared.agents[pane] == nil)
    }

    @Test func aTurnWorksWhenItChangesFilesOrBuildsNotWhenItOnlyLooks() {
        func turn(_ parts: String) -> Bool {
            let text = """
            {"type":"user","origin":{"kind":"human"},"message":{"content":"Where did the audit terminal go?"}}
            {"type":"assistant","message":{"content":[\(parts)]}}
            {"type":"assistant","message":{"content":[{"type":"text","text":"It's right of the installer."}]}}
            """
            return RecapTitles.lastTurn(in: text)?.worked ?? false
        }
        #expect(!turn(#"{"type":"tool_use","name":"Bash","input":{"command":"ps -p 45221; tmux ls"}}"#))
        #expect(!turn(#"{"type":"tool_use","name":"Read","input":{"file_path":"/a"}}"#))
        #expect(turn(#"{"type":"tool_use","name":"Edit","input":{"file_path":"/a"}}"#))
        #expect(!turn(#"{"type":"tool_use","name":"Write","input":{"file_path":"/private/tmp/claude-501/s/1/scratchpad/page.html"}}"#))
        #expect(!turn(#"{"type":"tool_use","name":"SendMessage","input":{"to":"x","message":"Owner request for you"}}"#))
        #expect(turn(#"{"type":"tool_use","name":"Bash","input":{"command":"git add a && git commit -m x"}}"#))
        #expect(turn(#"{"type":"tool_use","name":"Bash","input":{"command":"cd macos && xcodebuild build"}}"#))
    }
}
#endif
