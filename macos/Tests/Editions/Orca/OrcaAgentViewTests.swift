#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct OrcaAgentViewTests {
    private func line(_ object: [String: Any]) -> String {
        ((try? JSONSerialization.data(withJSONObject: object)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "") + "\n"
    }

    private func you(_ text: Any, meta: Bool = false) -> String {
        line(["type": "user", "isMeta": meta, "message": ["role": "user", "content": text]])
    }

    private func claude(_ content: [[String: Any]], sidechain: Bool = false) -> String {
        line(["type": "assistant", "isSidechain": sidechain, "message": ["role": "assistant", "content": content]])
    }

    @Test func theButtonsOfAHeaderTakeTheirClicks() {
        func card(_ x: CGFloat, _ y: CGFloat, row: CGFloat) -> Bool {
            OrcaAgentViewPanel.passesThrough(x: x, y: y, width: 700, top: 54, right: 140, row: row)
        }
        // A Captain's one header: its button, its empty part, its chat.
        #expect(!card(640, 27, row: 0))
        #expect(card(300, 27, row: 0))
        #expect(!card(300, 80, row: 0))
        // A Wex view's: only its first row's right end, so stack tabs under it stay the card's.
        #expect(!card(640, 20, row: 30))
        #expect(card(640, 40, row: 30))
    }

    @Test func aConversationReadsAsPromptsRepliesAndSteps() {
        let text = you("Fix the bar<system-reminder>notes</system-reminder>")
            + claude([["type": "thinking", "thinking": "hmm"], ["type": "text", "text": "Looking."]])
            + claude([["type": "tool_use", "name": "Edit", "input": ["file_path": "/a/Bar.swift"]]])
            + you([["type": "tool_result", "content": "ok"]])
            + claude([["type": "tool_use", "name": "Bash", "input": ["command": "swift test\nmore", "description": "Run the tests"]]])
            + claude([["type": "text", "text": "Done."]], sidechain: true)
            + claude([["type": "text", "text": "Done."]])
            + claude([["type": "text", "text": "It's fixed."]])
            + you("<command-name>/clear</command-name>") + you("hidden", meta: true)
            + "{\"type\":\"user\",\"message\":{\"content\":\"half wri"
        let parsed = OrcaAgentTranscript.parse(Data(text.utf8))
        #expect(parsed.items.map(\.kind) == [
            .you("Fix the bar"), .reply("Looking."), .step("Edit Bar.swift"), .step("Run the tests"), .reply("Done.\n\nIt's fixed."),
        ])
        #expect(parsed.items.map(\.id) == [0, 1, 2, 3, 4])
        #expect(parsed.consumed == text.utf8.count - "{\"type\":\"user\",\"message\":{\"content\":\"half wri".utf8.count)
    }

    @Test func turnsKeepFractionalTimesAndTheirLastEntry() throws {
        let log = """
        {"type":"user","timestamp":"2026-12-18T09:00:00.125Z","message":{"content":"Test this"}}
        {"type":"assistant","timestamp":"2026-12-18T09:00:01.125Z","message":{"content":[{"type":"text","text":"First"}]}}
        {"type":"assistant","timestamp":"2026-12-18T09:01:04.875Z","message":{"content":[{"type":"text","text":"Last"}]}}
        {"type":"user","timestamp":"2026-12-18T09:02:00Z","message":{"content":"Another turn"}}
        {"type":"assistant","timestamp":"2026-12-18T09:02:11Z","message":{"content":[{"type":"text","text":"Done"}]}}
        {"type":"system","subtype":"turn_duration","timestamp":"2026-12-18T09:02:12Z"}
        {"type":"assistant","isSidechain":true,"timestamp":"2026-12-18T09:07:01Z","message":{"content":[]}}
        """
        let batch = OrcaAgentTranscript.parse(Data((log + "\n").utf8))
        #expect(batch.items.map(\.kind) == [.you("Test this"), .reply("First\n\nLast"), .you("Another turn"), .reply("Done")])
        let first = try #require(batch.items[0].at)
        let last = try #require(batch.items[0].turnEnd)
        #expect(last.timeIntervalSince(first) == 64.75)
        #expect(batch.items[1].at == last)
        #expect(OrcaAgentElapsed.turn(from: first, to: last) == "1m 04s")
        let next = try #require(batch.items[2].at)
        let end = try #require(batch.items[2].turnEnd)
        #expect(OrcaAgentElapsed.turn(from: next, to: end) == "12s")
    }

    @Test @MainActor func laterResultsFillTheMatchingCallsWithoutAddingRows() throws {
        let calls = """
        {"type":"user","timestamp":"2026-12-18T09:00:00Z","message":{"content":"Check both files"}}
        {"type":"assistant","timestamp":"2026-12-18T09:00:01.250Z","message":{"content":[{"type":"tool_use","name":"Read","id":"a"},{"type":"tool_use","name":"Bash","id":"b"}]}}
        """
        let results = """
        {"type":"user","timestamp":"2026-12-18T09:00:02.750Z","message":{"content":[{"type":"tool_result","tool_use_id":"b"}]}}
        {"type":"user","timestamp":"2026-12-18T09:00:05Z","message":{"content":[{"type":"tool_result","tool_use_id":"a"}]}}
        """
        let feed = OrcaAgentFeed(card: UUID())
        let start = OrcaAgentTranscript.parse(Data((calls + "\n").utf8))
        feed.received(.init(batch: start, offset: UInt64(start.consumed), restarted: false), from: "a.jsonl")
        #expect(feed.items.compactMap(\.toolID) == ["a", "b"])
        #expect(feed.toolResults.isEmpty)
        let finish = OrcaAgentTranscript.parse(Data((results + "\n").utf8))
        #expect(finish.items.isEmpty)
        feed.received(.init(batch: finish, offset: UInt64(start.consumed + finish.consumed), restarted: false), from: "a.jsonl")
        #expect(feed.items.count == 3)
        #expect(feed.latestPromptID == feed.items.first?.id)
        let began = try #require(feed.items[2].at)
        let ended = try #require(feed.toolResults["b"]?.at)
        #expect(OrcaAgentElapsed.step(from: began, to: ended) == "1.5s")
        #expect(feed.toolResults["a"]?.at.timeIntervalSince(began) == 3.75)
        #expect(feed.items.first?.turnEnd == feed.toolResults["a"]?.at)
        feed.received(.init(batch: .init(), offset: 0, restarted: true), from: "a.jsonl")
        #expect(feed.items.isEmpty && feed.toolResults.isEmpty && feed.latestPromptID == nil)
    }

    @Test func resultsNeedAWholeLineAndIgnoreSidechains() {
        let row = #"{"type":"user","timestamp":"2026-12-18T09:00:01.500Z","message":{"content":[{"type":"tool_result","tool_use_id":"a"},{"type":"tool_result","tool_use_id":"b"}]}}"#
        #expect(OrcaAgentTranscript.parse(Data(row.utf8)).toolResults.isEmpty)
        let complete = OrcaAgentTranscript.parse(Data((row + "\n").utf8))
        #expect(complete.items.isEmpty && complete.toolResults.count == 2)
        #expect(complete.toolResults["a"] == complete.toolResults["b"])
        let side = row.replacingOccurrences(of: "\"type\":\"user\"", with: "\"type\":\"user\",\"isSidechain\":true")
        #expect(OrcaAgentTranscript.parse(Data((side + "\n").utf8)).toolResults.isEmpty)
    }

    @Test func anEditCarriesItsLinesAndACommandItsText() {
        let text = claude([["type": "tool_use", "name": "Edit", "input": ["file_path": "/a/Bar.swift", "old_string": "a\nb", "new_string": "c"]]])
            + claude([["type": "tool_use", "name": "Bash", "input": ["command": "swift test", "description": "Run the tests"]]])
        let items = OrcaAgentTranscript.parse(Data(text.utf8)).items
        #expect(items[0].diff == OrcaAgentDiff(file: "Bar.swift", lines: [.removed("a"), .removed("b"), .added("c")]))
        #expect(items[0].command == "/a/Bar.swift")
        #expect(items[1].tool == "Bash")
        #expect(items[1].command == "swift test")
        #expect(items[1].why == "Run the tests")
        #expect(items[1].diff == nil)
    }

    @Test func claudesScreenNamesItsMenu() {
        let screen = """
            │ Bash command                                   │
            │   swift test                                   │
            │ Do you want to proceed?                        │
            │ ❯ 1. Yes                                       │
            │   2. Yes, and don't ask again for swift test   │
            │   3. No, and tell Claude what to do differently│
            """
        let options = OrcaAgentScreen.options(screen)
        #expect(options.map(\.number) == [1, 2, 3])
        #expect(OrcaAgentScreen.always(options)?.number == 2)
        #expect(OrcaAgentScreen.question(screen) == "Do you want to proceed?")
        #expect(OrcaAgentScreen.options("1. Only one").isEmpty)
        #expect(OrcaAgentScreen.options("Version 2.1 is out\nnothing else").isEmpty)
    }

    @Test func aQuestionCarriesItsAsksAndItsAnswers() {
        let input: [String: Any] = ["questions": [
            ["question": "Which color?", "header": "Color", "multiSelect": false,
             "options": [["label": "Blue", "description": "Calm"], ["label": "Green", "description": ""]]],
            ["question": "Which size?", "header": "Size", "options": [["label": "Small"], ["label": "Large"]]],
        ]]
        let used: [String: Any] = ["questions": input["questions"] as Any,
                                   "answers": ["Which size?": "Medium", "Which color?": "Blue"]]
        let text = claude([["type": "tool_use", "name": "AskUserQuestion", "id": "q", "input": input]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:01Z", "toolUseResult": used,
                    "message": ["content": [["type": "tool_result", "tool_use_id": "q", "content": "The user answered"]]]])
        let batch = OrcaAgentTranscript.parse(Data(text.utf8))
        #expect(batch.items.map(\.kind) == [.step("Ask you 2 questions")])
        let ask = batch.items[0].ask
        #expect(ask?.questions.map(\.header) == ["Color", "Size"])
        #expect(ask?.questions[0].options == [.init(label: "Blue", hint: "Calm"), .init(label: "Green", hint: nil)])
        #expect(batch.toolResults["q"]?.answers == ["Blue", "Medium"])
        #expect(batch.toolResults["q"]?.failed == false)
    }

    @Test func aRefusalAStopAndYourNoteReadAsSuch() {
        let refused = "The user doesn't want to proceed with this tool use. The tool use was rejected. To tell you how to proceed, the user said:\nMake it one step\n\nNote: The user's next message may contain a correction."
        let stopped = "The user doesn't want to proceed with this tool use. STOP. Correction to the text above: this call was stopped while running, not refused before it ran."
        let text = claude([["type": "tool_use", "name": "ExitPlanMode", "id": "p", "input": ["plan": "# Plan: Fix it\n1. One\n2. Two", "planFilePath": "/p.md"]]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:01Z",
                    "message": ["content": [["type": "tool_result", "tool_use_id": "p", "is_error": true, "content": refused]]]])
            + claude([["type": "tool_use", "name": "Bash", "id": "b", "input": ["command": "sleep 30"]]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:09Z",
                    "message": ["content": [["type": "tool_result", "tool_use_id": "b", "is_error": true, "content": stopped],
                                            ["type": "text", "text": "and then say ok"]]]])
            + you([["type": "text", "text": "[Request interrupted by user for tool use]"]])
        let batch = OrcaAgentTranscript.parse(Data(text.utf8))
        #expect(batch.items.map(\.kind) == [
            .plan("# Plan: Fix it\n1. One\n2. Two"), .you("Make it one step"), .step("Run sleep 30"), .you("and then say ok"), .stopped,
        ])
        #expect(batch.items[0].planFile == "/p.md")
        #expect(batch.toolResults["p"].map { $0.declined && !$0.failed && !$0.stopped } == true)
        #expect(batch.toolResults["b"].map { $0.stopped && !$0.failed && $0.output == nil } == true)
        let plan = OrcaAgentPlan("# Plan: Fix it\n\n## Steps\n1. One\n2. Two\n")
        #expect(plan.title == "Fix it" && plan.steps == 2 && plan.body.hasPrefix("## Steps"))
    }

    @Test func aRevisedPlanReadsFromItsFileNotTheCallsStaleCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = folder.appendingPathComponent("plan.md").path
        try "# Plan: Fix it\n\n## Step\n1. One\n".write(toFile: plan, atomically: true, encoding: .utf8)
        let stale = "# Plan: Fix it\n\n## Steps\n1. One\n2. Two\n"
        let log = folder.appendingPathComponent("log.jsonl").path
        let text = claude([["type": "tool_use", "name": "ExitPlanMode", "id": "p1", "input": ["plan": stale, "planFilePath": plan]]])
            + claude([["type": "tool_use", "name": "ExitPlanMode", "id": "p2", "input": ["plan": stale, "planFilePath": plan]]])
        try text.write(toFile: log, atomically: true, encoding: .utf8)
        let read = try #require(OrcaAgentFeed.read(log, from: 0, first: 0))
        #expect(read.items.map(\.kind) == [.plan(stale), .plan("# Plan: Fix it\n\n## Step\n1. One\n")])
        #expect(OrcaAgentPlan("# Plan: Fix it\n\n## Step\n1. One\n").steps == 1)
    }

    @Test func aPlanCalledWithNoInputIsTheFileClaudeWroteBeforeIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let plans = folder.appendingPathComponent(".claude/plans")
        try FileManager.default.createDirectory(at: plans, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = plans.appendingPathComponent("plan.md").path
        try "# Plan: Fix it\n1. One\n".write(toFile: plan, atomically: true, encoding: .utf8)
        let log = folder.appendingPathComponent("log.jsonl").path
        let text = claude([["type": "tool_use", "name": "Write", "id": "w", "input": ["file_path": plan, "content": "# Plan: Fix it\n1. One\n"]]])
            + claude([["type": "tool_use", "name": "ExitPlanMode", "id": "p", "input": [String: String]()]])
        try text.write(toFile: log, atomically: true, encoding: .utf8)
        let read = try #require(OrcaAgentFeed.read(log, from: 0, first: 0))
        #expect(read.items.last?.kind == .plan("# Plan: Fix it\n1. One\n"))
        #expect(read.items.last?.planFile == plan)
    }

    @Test func menuOptionsKeepTheirOwnLinesAndReadInTheCardsWords() {
        let screen = """
             Do you want to proceed?
             ❯ 1. Yes
               2. Yes, and always allow access to /tmp/scratch/ideal-view
                  from this project
               3. Yes, and switch to auto mode · auto mode handles these prompts for you
               4. No
             tab to amend · ctrl+x r to report unwanted prompt · esc to cancel
            """
        let options = OrcaAgentScreen.options(screen)
        #expect(options.map(\.number) == [1, 2, 3, 4])
        #expect(options[1].more == "from this project" && options[3].more == nil)
        let words = options.map { OrcaAgentScreen.choice($0) }
        #expect(words.map(\.label) == ["Yes", "Yes, and don't ask again", "Yes, and switch to auto mode", "No"])
        #expect(words.map(\.hint) == ["This once", "For ideal-view/", "Claude stops asking", "Tell Claude what to do instead"])
        let edit = OrcaAgentScreen.Option(number: 2, label: "Yes, and switch to accept edits (auto-approve file edits) for this",
                                          more: "session (shift+tab)")
        #expect(OrcaAgentScreen.choice(edit).label == "Yes, and accept edits from now on")
        let command = OrcaAgentScreen.Option(number: 2, label: "Yes, and don't ask again for swift test commands in /a/b")
        #expect(OrcaAgentScreen.choice(command).hint == "For swift test")
        let many = OrcaAgentScreen.options("  ❯ 1. [✔] Option A\n         The first.\n    2. [ ] Option B\n       Submit\n")
        #expect(many.map(\.label) == ["Option A", "Option B"] && many[0].more == "The first.")
        #expect(OrcaAgentDock.short("Do you want to create bye.py?") == "Create bye.py?")
    }

    @Test func theSuggestionIsFaintTextAloneInTheBox() {
        let rule = String(repeating: "─", count: 30)
        let faint = "\(rule)\n❯ \u{1B}[2mrun r5b-bye.py\u{1B}[22m\n\(rule)\n  ⏸ manual mode on"
        #expect(OrcaAgentScreen.suggestion(faint) == "run r5b-bye.py")
        #expect(OrcaAgentScreen.suggestion("\(rule)\n❯ typed by you\n\(rule)") == nil)
        #expect(OrcaAgentScreen.suggestion("\(rule)\n❯ \u{1B}[2mTry \"fix lint\"\u{1B}[22m\n\(rule)") == nil)
    }

    @Test func onlyNumberColumnsAlignRight() {
        let rows = [["Counter", "5", "ls failed", "0.6s"], ["UUID", "17", "ok", "41k"]]
        #expect((0..<4).map { OrcaAgentTable.numeric($0, of: rows) } == [false, true, false, true])
    }

    /// A blank line between items keeps one list, so its numbers go on; words after it end the list.
    @Test func aBlankLineBetweenItemsKeepsOneList() {
        #expect(OrcaAgentBlocks.split("1. one\n\n2. two\n\nAfter") == [.list(["one", "two"], ordered: true), .words("After")])
        #expect(OrcaAgentBlocks.split("- one\n\n1. two") == [.list(["one"], ordered: false), .list(["two"], ordered: true)])
    }

    @Test func aReplySplitsIntoWordsAndCode() {
        let blocks = OrcaAgentBlocks.split("Here:\n```swift\nlet a = 1\n```\nDone.")
        #expect(blocks == [.words("Here:"), .code(language: "swift", body: "let a = 1"), .words("Done.")])
        #expect(OrcaAgentBlocks.split("```\nopen") == [.code(language: "", body: "open")])
        #expect(OrcaAgentBlocks.split("## Next\nTwo:\n- one\n  more\n* two\n1. first") == [
            .heading("Next"), .words("Two:"), .list(["one more", "two"], ordered: false), .list(["first"], ordered: true),
        ])
        #expect(OrcaAgentBlocks.split("| Way | Lines |\n|---|--:|\n| Counter | 5 |\n| UUID |\nAfter") == [
            .table(header: ["Way", "Lines"], rows: [["Counter", "5"], ["UUID", ""]]), .words("After"),
        ])
        #expect(OrcaAgentBlocks.split("| a | b |\nno rule") == [.words("| a | b |"), .words("no rule")])
    }

    @Test func aFailedCallKeepsItsOutputAndExitCode() {
        let row = #"{"type":"user","timestamp":"2026-12-18T09:00:01Z","message":{"content":[{"type":"tool_result","tool_use_id":"a","is_error":true,"content":"Exit code 1\nboom"},{"type":"tool_result","tool_use_id":"b","content":[{"type":"text","text":"fine"}]}]}}"#
        let results = OrcaAgentTranscript.parse(Data((row + "\n").utf8)).toolResults
        #expect(results["a"]?.failed == true && results["a"]?.exit == 1 && results["a"]?.output == "Exit code 1\nboom")
        #expect(results["b"]?.failed == false && results["b"]?.output == nil && results["b"]?.exit == nil)
    }

    @Test func slashCommandsShowWhatTheyPrinted() {
        let log = [
            #"{"type":"system","subtype":"local_command","timestamp":"2026-12-18T09:00:00Z","content":"<command-name>/context</command-name>\n <command-message>context</command-message>\n <command-args></command-args>"}"#,
            #"{"type":"system","subtype":"local_command","timestamp":"2026-12-18T09:00:01Z","content":"<local-command-stdout> \u001b[1mContext Usage\u001b[22m</local-command-stdout>"}"#,
            #"{"type":"user","message":{"content":"<command-message>unslop-ui</command-message>\n<command-name>/unslop-ui</command-name>\n<command-args>the box</command-args>"}}"#,
            #"{"type":"user","message":{"content":"<local-command-stdout>(no content)</local-command-stdout>"}}"#,
            #"{"type":"user","message":{"content":"<command-name>/clear</command-name>"}}"#,
            #"{"type":"user","message":{"content":"Tell me about <command-name>/x</command-name>"}}"#,
        ].joined(separator: "\n") + "\n"
        let items = OrcaAgentTranscript.parse(Data(log.utf8)).items
        #expect(items.map(\.kind) == [
            .you("/context"), .output("\u{1B}[1mContext Usage\u{1B}[22m"), .you("/unslop-ui the box"),
            .you("Tell me about <command-name>/x</command-name>"),
        ])
    }

    @Test func compactShowsItsWordsNotTheHooksItRan() {
        let printed = "<local-command-stdout>\u{1B}[2mCompacted (ctrl+o to see full summary)\u{1B}[22m\n"
            + "\u{1B}[2mPostCompact [if [ -z \"${HOME-}\" ]; then exit 0; fi] completed successfully: {}\u{1B}[22m\n"
            + "\u{1B}[2mPostCompact [wex +claude-state compacted; exit 0] completed successfully\u{1B}[22m</local-command-stdout>"
        #expect(OrcaAgentTranscript.command(printed)?.kind == .output("\u{1B}[2mCompacted (ctrl+o to see full summary)\u{1B}[22m"))
        let only = "<local-command-stdout>Stop [say done] failed with exit code 1</local-command-stdout>"
        #expect(OrcaAgentTranscript.command(only) == nil)
    }

    @Test func aTurnErrorsHintIsNoSuggestion() {
        let rule = String(repeating: "─", count: 30)
        #expect(OrcaAgentScreen.suggestion("\(rule)\n❯ \u{1B}[2mSend a message to try again\u{1B}[22m\n\(rule)") == nil)
    }

    @Test func aTableKeepsEscapedPipesAndAHugeOneStaysText() {
        #expect(OrcaAgentBlocks.split("| a | b |\n|---|---|\n|left\\|right|saved|") == [
            .table(header: ["a", "b"], rows: [["left|right", "saved"]]),
        ])
        let wide = "|" + Array(repeating: "h", count: 5_000).joined(separator: "|") + "|\n|-|\n" + Array(repeating: "|x|", count: 2_000).joined(separator: "\n")
        let blocks = OrcaAgentBlocks.split(wide)
        #expect(blocks.count == 1)
        if case .words = blocks.first {} else { Issue.record("a huge table should stay text") }
        let table = OrcaAgentTable(header: ["Way", "Lines"], rows: [["Counter", "5"], ["UUID", "17"]])
        #expect(table.right == [false, true])
    }

    @Test func anEditKeepsEveryLineEndingAndExactCharacters() {
        #expect(OrcaAgentDiff.of("Write", ["file_path": "/x/a.txt", "content": "one\r\ntwo\r\n"])?.lines == [.added("one"), .added("two")])
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        #expect(OrcaAgentDiff.of("Edit", ["file_path": "/x/a.txt", "old_string": composed, "new_string": decomposed])?.lines.count == 2)
    }

    @Test func plainContextOutputKeepsItsParts() throws {
        let printed = "Context Usage\n41k/200k tokens (20%)\n  System prompt: 2.4k tokens (1.2%)\n  Free space: 150k (75%)"
        let context = try #require(OrcaAgentContext.parse(printed))
        #expect(context.parts.map(\.name) == ["System prompt", "Free space"])
        #expect(context.parts.map(\.tokens) == ["2.4k", "150k"])
    }

    @Test func aHelperKeepsAShortTailAndMovesPastHiddenRecords() throws {
        var helper = OrcaAgentHelper()
        var batch = OrcaAgentTranscript.Batch()
        batch.items = (0..<(OrcaAgentHelper.kept + 30)).map { OrcaAgentItem(id: $0, kind: .step("Read \($0)")) }
        helper.take(.init(call: "h", batch: batch, offset: 10, restarted: false, background: false))
        #expect(helper.steps.count == OrcaAgentHelper.kept && helper.total == OrcaAgentHelper.kept + 30)
        #expect(helper.steps.last?.kind == .step("Read \(OrcaAgentHelper.kept + 29)"))
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("subagents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try #"{"toolUseId":"h"}"#.write(to: folder.appendingPathComponent("agent-a.meta.json"), atomically: true, encoding: .utf8)
        try (you("hidden", meta: true)).write(to: folder.appendingPathComponent("agent-a.jsonl"), atomically: true, encoding: .utf8)
        let known = ["h": OrcaAgentHelper()]
        let reads = OrcaAgentHelper.read(beside: base.path + ".jsonl", calls: ["h"], from: known)
        #expect(reads.first?.offset ?? 0 > 0)
    }

    @Test func aStepYouStoppedIsNotDeclined() {
        var refused = OrcaAgentResult(at: .now)
        refused.declined = true
        let settled = OrcaAgentFeed.settled(["a": refused, "b": refused], stopped: ["a", "gone"])
        #expect(settled["a"].map { $0.stopped && !$0.declined } == true)
        #expect(settled["b"].map { $0.declined && !$0.stopped } == true && settled.count == 2)
    }

    @Test func codeIsColoredByKind() {
        let runs = OrcaAgentSyntax.runs("let id = line.uuid ?? fallbackID(\"x\", 42) // why", language: "swift")
        let kinds = Dictionary(runs.filter { $0.kind != nil }.map { ($0.text, $0.kind!) }, uniquingKeysWith: { first, _ in first })
        #expect(kinds["let"] == .keyword && kinds["fallbackID"] == .call && kinds["\"x\""] == .string)
        #expect(kinds["42"] == .number && kinds["// why"] == .comment && kinds["line"] == nil)
        #expect(OrcaAgentSyntax.runs("Item(id: 1)", language: "swift").first { $0.text == "Item" }?.kind == .type)
        #expect(runs.map(\.text).joined() == "let id = line.uuid ?? fallbackID(\"x\", 42) // why")
    }

    @Test func aHelperCallNamesItsModelAndBackground() {
        let text = claude([["type": "tool_use", "name": "Agent", "id": "h",
                            "input": ["description": "Look in the phone package", "model": "haiku", "run_in_background": true]]])
        let item = OrcaAgentTranscript.parse(Data(text.utf8)).items[0]
        #expect(item.kind == .step("Helper · Look in the phone package"))
        #expect(item.tags == ["background", "haiku"])
    }

    @Test func aHelpersStepsAreReadFromItsOwnFile() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)")
        let folder = base.appendingPathComponent("subagents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let meta = #"{"toolUseId":"h","model":"claude-haiku-4-5","requestShape":"background","finished":false}"#
        try meta.write(to: folder.appendingPathComponent("agent-a1.meta.json"), atomically: true, encoding: .utf8)
        let steps = """
        {"type":"user","isSidechain":true,"timestamp":"2026-12-18T09:00:00Z","message":{"content":"Look around"}}
        {"type":"assistant","isSidechain":true,"timestamp":"2026-12-18T09:00:01Z","message":{"content":[{"type":"tool_use","name":"Grep","id":"s1","input":{"pattern":"nextID"}}]}}
        {"type":"user","isSidechain":true,"timestamp":"2026-12-18T09:00:02Z","message":{"content":[{"type":"tool_result","tool_use_id":"s1"}]}}

        """
        try steps.write(to: folder.appendingPathComponent("agent-a1.jsonl"), atomically: true, encoding: .utf8)
        let conversation = base.path + ".jsonl"
        let reads = OrcaAgentHelper.read(beside: conversation, calls: ["h", "other"], from: [:])
        #expect(reads.count == 1)
        var helper = OrcaAgentHelper()
        for read in reads { helper.take(read) }
        #expect(helper.steps.map(\.kind) == [.step("Search for nextID")])
        #expect(helper.results["s1"] != nil && helper.model == "haiku" && helper.background && helper.finished == false)
        #expect(OrcaAgentHelper.read(beside: conversation, calls: ["h"], from: ["h": helper]).isEmpty)
        #expect(OrcaAgentHelper.read(beside: conversation, calls: ["other"], from: [:]).isEmpty)
    }

    @Test func contextOutputReadsAsTotalAndParts() throws {
        let e = "\u{1B}"
        let printed = """
         \(e)[1mContext Usage\(e)[22m
        \(e)[38;2;136;136;136m⛀ \(e)[38;2;153;153;153m⛁ ⛁ \(e)[39m  \(e)[38;2;153;153;153m888.1k/1m tokens (89%)\(e)[39m
        \(e)[38;2;130;125;189m⛁ ⛁ \(e)[39m  \(e)[38;2;136;136;136m⛁\(e)[39m System prompt: \(e)[38;2;153;153;153m2.4k tokens (0.2%)\(e)[39m
                   \(e)[38;2;130;125;189m⛁\(e)[39m Messages: \(e)[38;2;153;153;153m856.1k tokens (85.6%)\(e)[39m
                   \(e)[38;2;153;153;153m⛶\(e)[39m Free space: \(e)[38;2;153;153;153m78.9k (7.9%)\(e)[39m
                   \(e)[38;2;153;153;153m⛝ Autocompact buffer: 33k tokens (3.3%)\(e)[39m
        """
        let context = try #require(OrcaAgentContext.parse(printed))
        #expect(context.used == "888.1k" && context.limit == "1m" && context.percent == 89)
        #expect(context.parts.map(\.name) == ["System prompt", "Messages", "Free space", "Autocompact buffer"])
        #expect(context.parts.map(\.tokens) == ["2.4k", "856.1k", "78.9k", "33k"])
        #expect(context.parts[1].percent == 85.6 && context.parts[1].color == 0x827DBD)
        #expect(OrcaAgentContext.parse("Set model to Haiku") == nil)
    }

    @Test func anEditShowsOnlyTheLinesThatChanged() {
        let lines = OrcaAgentDiff.changes(from: ["a", "b", "c", "d"], to: ["a", "B", "c", "d", "e"])
        #expect(lines == [.removed("b"), .added("B"), .added("e")])
        let diff = OrcaAgentDiff(file: nil, lines: lines)
        #expect(diff.added == 2 && diff.removed == 1)
        #expect(OrcaAgentDiff.of("Write", ["file_path": "/x/bye.py", "content": "a\nb"]) == OrcaAgentDiff(file: "bye.py", lines: [.added("a"), .added("b")]))
    }

    @Test func aStepIsAFewPlainWords() {
        #expect(OrcaAgentTranscript.step("Bash", ["command": "git status\n--short"]) == "Run git status")
        #expect(OrcaAgentTranscript.step("Read", ["file_path": "/x/y/README.md"]) == "Read README.md")
        #expect(OrcaAgentTranscript.step("Grep", ["pattern": "TODO"]) == "Search for TODO")
        #expect(OrcaAgentTranscript.step("WebFetch", ["url": "https://example.com/a"]) == "Read example.com")
        #expect(OrcaAgentTranscript.step("mcp__easel__chart", [:]) == "chart")
        #expect(OrcaAgentTranscript.step("Unknown", [:]) == "Unknown")
        #expect(OrcaAgentTranscript.step("ToolSearch", ["query": "select:Edit"]) == "Look up a tool")
        #expect(OrcaAgentTranscript.step("Write", ["file_path": "/Users/a/.claude/plans/wise-meadow.md"]) == "Write the plan")
    }

    @Test func aLongFileIsReadFromNearItsEndAtAWholeLine() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("agent-\(UUID().uuidString).jsonl").path
        var text = ""
        while text.utf8.count < Int(OrcaAgentFeed.firstRead) + 50_000 { text += you("filler " + String(repeating: "x", count: 500)) }
        text += you("the last prompt")
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        let read = try #require(OrcaAgentFeed.read(path, from: 0, first: 0))
        #expect(read.items.last?.kind == .you("the last prompt"))
        #expect(read.offset == UInt64(text.utf8.count))
        #expect(read.items.count < 4_300)
        let again = try #require(OrcaAgentFeed.read(path, from: read.offset, first: 0))
        #expect(again.items.isEmpty)
        let restarted = try #require(OrcaAgentFeed.read(path, from: read.offset + 10, first: 0))
        #expect(restarted.restarted)
        try FileManager.default.removeItem(atPath: path)
    }

    @Test func aClaudeNoHookNamedIsFoundFromItsSessionFile() throws {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString)").path
        let root = config + "/projects", other = config + "-other/projects"
        let id = UUID().uuidString.lowercased(), unwritten = UUID().uuidString.lowercased()
        try FileManager.default.createDirectory(atPath: root + "/-Users-a-wex", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: config + "/sessions", withIntermediateDirectories: true)
        try "{}\n".write(toFile: "\(root)/-Users-a-wex/\(id).jsonl", atomically: true, encoding: .utf8)
        try #"{"pid":41,"sessionId":"\#(id)","cwd":"/Users/a/wex"}"#.write(toFile: config + "/sessions/41.json", atomically: true, encoding: .utf8)
        try #"{"pid":42,"sessionId":"\#(unwritten)","cwd":"/Users/a/my.app"}"#.write(toFile: config + "/sessions/42.json", atomically: true, encoding: .utf8)
        #expect(OrcaAgentConversationFile.running(41, roots: [other, root]) == "\(root)/-Users-a-wex/\(id).jsonl")
        #expect(OrcaAgentConversationFile.running(42, roots: [other, root]) == "\(root)/-Users-a-my-app/\(unwritten).jsonl")
        #expect(OrcaAgentConversationFile.running(43, roots: [root]) == nil)
        #expect(OrcaAgentConversationFile.path(of: id, cwd: nil, roots: [other, root]) == "\(root)/-Users-a-wex/\(id).jsonl")
        #expect(OrcaAgentConversationFile.path(of: unwritten, cwd: nil, roots: [root]) == nil)
        #expect(OrcaAgentConversationFile.path(of: "../x", cwd: "/a", roots: [root]) == nil)
        try FileManager.default.removeItem(atPath: config)
    }

    @Test @MainActor func aFeedIsNotNewUntilItsConversationIsKnown() {
        let feed = OrcaAgentFeed(card: UUID())
        #expect(!feed.fresh)
    }

    private let rule = String(repeating: "─", count: 40)

    @Test func aNumberedListInAReplyIsNotAQuestion() {
        let reply = ["⏺ Two ways:", "  1. Read", "  2. Write", "", "⏺ Done.", "", rule, "❯ ", rule, "  ? for shortcuts"].joined(separator: "\n")
        #expect(OrcaAgentScreen.options(reply).isEmpty)
        #expect(OrcaAgentScreen.question(reply) == nil)
        let unpointed = ["Do you want to proceed?", "  1. Yes", "  2. No"].joined(separator: "\n")
        #expect(OrcaAgentScreen.options(unpointed).isEmpty)
        let live = [rule, " Bash command", "   ls", " Do you want to proceed?", " ❯ 1. Yes", "   2. No", "", " Esc to cancel"].joined(separator: "\n")
        #expect(OrcaAgentScreen.options(live).map(\.number) == [1, 2])
        #expect(OrcaAgentScreen.options(live).first?.pointed == true)
    }

    @Test func theModeComesOnlyFromTheFooterUnderTheBox() {
        let footer = { (lines: [String]) in ([rule, "❯ ", rule] + lines).joined(separator: "\n") }
        #expect(OrcaAgentScreen.mode(footer(["  ⏸ plan mode on (shift+tab to cycle)"])) == .plan)
        #expect(OrcaAgentScreen.mode(footer(["  ⏵⏵ accept edits on (shift+tab to cycle)"])) == .acceptEdits)
        #expect(OrcaAgentScreen.mode(footer(["  ⏵⏵ bypass permissions on"])) == .bypass)
        #expect(OrcaAgentScreen.mode(footer(["  ? for shortcuts"])) == .normal)
        let above = ["⏺ There is no plan mode on this machine.", rule, "❯ ", rule, "  ? for shortcuts"].joined(separator: "\n")
        #expect(OrcaAgentScreen.mode(above) == .normal)
        let menu = [rule, " Would you like to proceed?", " ❯ 1. Yes, and bypass permissions", "   2. No, keep planning"].joined(separator: "\n")
        #expect(OrcaAgentScreen.mode(menu) == nil)
    }

    @Test func aMenuSaysWhatItAsksAbout() {
        let plan = [OrcaAgentScreen.Option(number: 1, label: "Yes, and bypass permissions"),
                    OrcaAgentScreen.Option(number: 2, label: "Yes, manually approve edits"),
                    OrcaAgentScreen.Option(number: 3, label: "No, keep planning")]
        #expect(OrcaAgentScreen.asks("Would you like to proceed?", plan) == .plan)
        let yesNo = [OrcaAgentScreen.Option(number: 1, label: "Yes"), OrcaAgentScreen.Option(number: 2, label: "No")]
        #expect(OrcaAgentScreen.asks("Do you want to make this edit to bye.py?", yesNo) == .edit("bye.py"))
        #expect(OrcaAgentScreen.asks("Do you want to create src/new.py?", yesNo) == .edit("new.py"))
        #expect(OrcaAgentScreen.asks("Do you want to proceed?", yesNo) == .command)
        #expect(OrcaAgentScreen.asks(nil, []) == nil)
    }

    @Test func anAskIsMatchedOnlyToTheOneOpenCallItNames() {
        let text = claude([["type": "tool_use", "name": "Edit", "id": "e", "input": ["file_path": "/a/bye.py", "old_string": "a", "new_string": "b"]],
                           ["type": "tool_use", "name": "Read", "id": "r", "input": ["file_path": "/a/y.txt"]]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:01Z", "message": ["content": [["type": "tool_result", "tool_use_id": "r", "content": "y"]]]])
        let batch = OrcaAgentTranscript.parse(Data(text.utf8))
        let open = { (asks: OrcaAgentScreen.Asks) in OrcaAgentAskKind.call(asks, in: batch.items, results: batch.toolResults)?.toolID }
        #expect(open(.edit("bye.py")) == "e")
        #expect(open(.edit("other.py")) == nil)
        #expect(open(.command) == nil)
        #expect(open(.plan) == nil)
        let approved = claude([["type": "tool_use", "name": "ExitPlanMode", "id": "p", "input": ["plan": "# Plan"]]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:01Z", "message": ["content": [["type": "tool_result", "tool_use_id": "p", "content": "ok"]]]])
        let after = OrcaAgentTranscript.parse(Data(approved.utf8))
        #expect(OrcaAgentAskKind.call(.plan, in: after.items, results: after.toolResults) == nil)
        #expect(OrcaAgentAskKind.call(.edit("bye.py"), in: after.items, results: after.toolResults) == nil)
        let two = claude([["type": "tool_use", "name": "Bash", "id": "b1", "input": ["command": "ls"]],
                          ["type": "tool_use", "name": "Bash", "id": "b2", "input": ["command": "pwd"]]])
        let both = OrcaAgentTranscript.parse(Data(two.utf8))
        #expect(OrcaAgentAskKind.call(.command, in: both.items, results: both.toolResults) == nil)
    }

    @Test func anOptionIsTheSameOnlyWhileItsWordsAre() {
        let shown = OrcaAgentScreen.Option(number: 1, label: "Yes, and accept edits")
        #expect(OrcaAgentScreen.same(shown, as: OrcaAgentScreen.Option(number: 1, label: "Yes,  and accept edits")))
        #expect(!OrcaAgentScreen.same(shown, as: OrcaAgentScreen.Option(number: 1, label: "Yes, and bypass permissions")))
        #expect(!OrcaAgentScreen.same(shown, as: OrcaAgentScreen.Option(number: 2, label: "Yes, and accept edits")))
        let wrapped = OrcaAgentScreen.Option(number: 2, label: "Blue", more: "Calm")
        #expect(OrcaAgentScreen.offers(wrapped, "Blue") && !OrcaAgentScreen.offers(wrapped, "Bluebird"))
        #expect(!OrcaAgentScreen.offers(OrcaAgentScreen.Option(number: 2, label: "Blueberry"), "Blue"))
    }

    @Test func onlyAnErrorResultReadsAsARefusal() {
        let quoted = "The user doesn't want to proceed with this tool use. To tell you how to proceed, the user said:\nTest fixture"
        let text = claude([["type": "tool_use", "name": "Read", "id": "r", "input": ["file_path": "/a/fixture.txt"]]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:01Z", "message": ["content": [["type": "tool_result", "tool_use_id": "r", "content": quoted]]]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:02Z", "message": ["content": [["type": "tool_result", "tool_use_id": "s", "content": "[Request interrupted by user]"]]]])
        let batch = OrcaAgentTranscript.parse(Data(text.utf8))
        #expect(batch.items.map(\.kind) == [.step("Read fixture.txt")])
        #expect(batch.toolResults["r"].map { !$0.declined && !$0.stopped } == true)
        #expect(batch.toolResults["s"]?.stopped == false)
    }

    @Test func aCallSkippedByAStopReadsAsStoppedNotFailed() {
        let skipped = "[Tool call skipped: your task was stopped before this call ran. Run it only if a later message tells you to continue.]"
        let text = claude([["type": "tool_use", "name": "Bash", "id": "b", "input": ["command": "python3 bye.py"]]])
            + line(["type": "user", "timestamp": "2026-12-18T09:00:01Z",
                    "message": ["content": [["type": "tool_result", "tool_use_id": "b", "content": skipped, "is_error": true]]]])
        let result = OrcaAgentTranscript.parse(Data(text.utf8)).toolResults["b"]
        #expect(result?.stopped == true)
        #expect(result?.failed == false)
    }

    @Test func aCommandOptionWithAColonKeepsItsScopeOnTheRight() {
        let colon = OrcaAgentScreen.Option(number: 2, label: "Yes, and don't ask again for: python3 *")
        #expect(OrcaAgentScreen.choice(colon).label == "Yes, and don't ask again")
        #expect(OrcaAgentScreen.choice(colon).hint == "For python3 *")
        let curly = OrcaAgentScreen.Option(number: 2, label: "Yes, and don’t ask again for: python3 *")
        #expect(OrcaAgentScreen.choice(curly).hint == "For python3 *")
    }

    @Test @MainActor func aSwitchIsKeptForACardsPanesThroughARestart() throws {
        let name = "OrcaAgentViews-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["old-card-1", "old-card-2"], forKey: OrcaAgentViews.oldKey)
        let views = OrcaAgentViews(defaults: defaults)
        let card = UUID(), pane = UUID(), helper = UUID(), gone = UUID()
        views.toggle(UUID(), panes: [gone], open: [gone])
        views.toggle(card, panes: [pane, helper], open: [pane, helper])
        #expect(views.shows(card))
        views.showTerminal(card, true)
        #expect(!views.shows(card))

        // A restart: the card comes back with a new id and the same panes; a closed card's pane is dropped.
        let restarted = OrcaAgentViews(defaults: defaults)
        let back = UUID()
        restarted.restore(back, panes: [pane, helper])
        restarted.restore(UUID(), panes: [UUID()])
        #expect(restarted.on == [back])
        #expect(restarted.shows(back))
        #expect(defaults.stringArray(forKey: OrcaAgentViews.oldKey) == nil)
        restarted.toggle(back, panes: [pane, helper], open: [pane, helper])
        #expect(!restarted.on.contains(back) && !restarted.terminal.contains(back))
        #expect(defaults.stringArray(forKey: OrcaAgentViews.key) == [])
        let again = OrcaAgentViews(defaults: defaults)
        again.restore(UUID(), panes: [pane])
        #expect(again.on.isEmpty)
    }
}
#endif
