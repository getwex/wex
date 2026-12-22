#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct PaneTasksTests {
    private func agent(_ id: String) -> PaneTask {
        PaneTask(id: id, kind: .subagent, title: "Explore", path: "/h/.claude/projects/p/s/subagents/agent-\(id).jsonl")
    }

    @Test func readsSubagentsAndShellsStartingAndFinishing() {
        // Exact JSON `+claude-state` encodes (see protocol.zig).
        let started = #"{"v":1,"state":"subagent","agent":{"id":"a1","type":"Explore","transcript":"/p/agent-a1.jsonl"}}"#
        let a1 = PaneTask(id: "a1", kind: .subagent, title: "Explore", path: "/p/agent-a1.jsonl")
        #expect(ClaudeMessage.task(started) == .started(a1))
        let done = #"{"v":1,"state":"subagent_done","agent":{"id":"a1","type":"Explore","transcript":"/p/agent-a1.jsonl"}}"#
        #expect(ClaudeMessage.task(done) == .finished("a1"))
        let shell = #"{"v":1,"state":"task","task":{"id":"b1","kind":"shell","description":"Dev server","output":"/t/tasks/b1.output"}}"#
        #expect(ClaudeMessage.task(shell) == .started(PaneTask(id: "b1", kind: .shell, title: "Dev server", path: "/t/tasks/b1.output")))
        #expect(ClaudeMessage.task(#"{"v":1,"state":"task","task":{"id":"b2","kind":"shell"}}"#)
            == .started(PaneTask(id: "b2", kind: .shell, title: "Background command", path: nil)))
        #expect(ClaudeMessage.task(#"{"v":1,"state":"task_done","task":{"id":"b1"}}"#) == .finished("b1"))
        #expect(ClaudeMessage.task(#"{"v":1,"state":"task_done","task":{"id":"b1","ended":"stopped"}}"#) == .finished("b1", .stopped))
        #expect(ClaudeMessage.task(#"{"v":1,"state":"task","task":{"id":"b2","kind":"mystery"}}"#) == nil)
        #expect(ClaudeMessage.task(#"{"v":1,"state":"subagent","agent":{"id":"a1"}}"#) == nil)
        #expect(ClaudeMessage.task(#"{"v":1,"state":"busy"}"#) == nil)
    }

    @Test func readsWatchersTimersAndTeams() {
        let watch = #"{"v":1,"state":"task","task":{"id":"w1","kind":"watch","description":"Watch CI","command":"gh run watch","output":"/t/tasks/w1.output"}}"#
        #expect(ClaudeMessage.task(watch) == .started(PaneTask(id: "w1", kind: .watch, title: "Watch CI", path: "/t/tasks/w1.output")))
        let timer = #"{"v":1,"state":"task","task":{"id":"wakeup","kind":"timer","description":"Check the deploy","due":1796979360}}"#
        #expect(ClaudeMessage.task(timer) == .started(PaneTask(
            id: "wakeup", kind: .timer, title: "Check the deploy", path: nil, due: Date(timeIntervalSince1970: 1_796_979_360))))
        let cron = #"{"v":1,"state":"task","task":{"id":"d1","kind":"timer","description":"Say hi.","cron":"*/20 * * * *","every":"Every 20 minutes"}}"#
        #expect(ClaudeMessage.task(cron) == .started(PaneTask(
            id: "d1", kind: .timer, title: "Say hi.", path: nil, cron: "*/20 * * * *", every: "Every 20 minutes")))
        let team = #"{"v":1,"state":"task","task":{"id":"t1","kind":"team","description":"review-changes","output":"/p/wf_1"}}"#
        #expect(ClaudeMessage.task(team) == .started(PaneTask(id: "t1", kind: .team, title: "Review changes", path: "/p/wf_1")))
        #expect(ClaudeMessage.alive(#"{"v":1,"state":"idle","alive":["b1","wakeup"]}"#) == ["b1", "wakeup"])
        #expect(ClaudeMessage.alive(#"{"v":1,"state":"idle"}"#) == nil)
    }

    @Test func newOnesGoLastAndFinishedOnesGo() {
        var list = PaneTasks.updated([], with: .started(agent("a")))
        list = PaneTasks.updated(list, with: .started(agent("b")))
        list = PaneTasks.updated(list, with: .started(agent("c")))
        list = PaneTasks.updated(list, with: .started(agent("a")))
        #expect(list.map(\.id) == ["a", "b", "c"])
        list = PaneTasks.updated(list, with: .finished("b"))
        list = PaneTasks.updated(list, with: .finished("c", .failed))
        list = PaneTasks.updated(list, with: .finished("unknown"))
        #expect(list.map(\.id) == ["a", "b", "c"])
        #expect(list.map(\.status) == [.running, .done, .failed])
        // Failed first, then maybe stuck, then the rest, newest first.
        #expect(PaneTasks.ordered(list).map(\.id) == ["c", "b", "a"])
        #expect(PaneTasks.ordered(list, stuck: ["a"]).map(\.id) == ["c", "a", "b"])
    }

    @Test func aTimerSetAgainKeepsItsPlaceWithItsNewTime() {
        func timer(_ due: TimeInterval) -> PaneTask {
            PaneTask(id: "wakeup", kind: .timer, title: "Check", path: nil, due: Date(timeIntervalSince1970: due))
        }
        var list = PaneTasks.updated([], with: .started(timer(100)))
        list = PaneTasks.updated(list, with: .started(agent("a")))
        list = PaneTasks.updated(list, with: .started(timer(900)))
        #expect(list.map(\.id) == ["wakeup", "a"])
        #expect(list[0].due == Date(timeIntervalSince1970: 900))
        // So does a subagent Claude sends back to work.
        list = PaneTasks.updated(list, with: .finished("a"))
        list = PaneTasks.updated(list, with: .started(agent("a")))
        #expect(list.map(\.status) == [.running, .running])
    }

    @Test func fiveQuietMinutesMayBeStuckButNotForAWatcherOrTimer() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func quiet(_ kind: PaneTask.Kind, changed: TimeInterval?, at seconds: TimeInterval) -> TimeInterval? {
            PaneTask(id: "x", kind: kind, title: "x", path: nil, started: start)
                .stuckFor(changed: changed.map { start + $0 }, now: start + seconds)
        }
        #expect(quiet(.shell, changed: 10, at: 309) == nil)
        #expect(quiet(.shell, changed: 10, at: 310) == 300)
        #expect(quiet(.team, changed: 0, at: 400) == 400)
        #expect(quiet(.subagent, changed: 0, at: 400) == 400)
        #expect(quiet(.watch, changed: 0, at: 9000) == nil)
        #expect(quiet(.timer, changed: 0, at: 9000) == nil)
        // Output Lostty can't see says nothing.
        #expect(quiet(.shell, changed: nil, at: 9000) == nil)
    }

    @Test func aScheduleNamesItsNextTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        // A Friday.
        func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0, month: Int = 12) -> Date? {
            calendar.date(from: DateComponents(year: month == 12 ? 2026 : 2027, month: month, day: day, hour: hour, minute: minute, second: second))
        }
        let now = try #require(at(11, 10, 20, 5))
        func next(_ schedule: String) -> Date? { CronSchedule(schedule)?.next(after: now, calendar: calendar) }
        #expect(next("*/20 * * * *") == at(11, 10, 40))
        #expect(next("20 10 * * *") == at(12, 10, 20))
        #expect(next("7 9-17/4 * * *") == at(11, 13, 7))
        #expect(next("0 9 * * 1-5") == at(14, 9, 0))
        #expect(next("0 9 * * 7") == at(13, 9, 0))
        #expect(next("0 0 1 1 *") == at(1, 0, 0, month: 1))
        // Either day will do when both are named.
        #expect(next("0 12 25 * 6") == at(12, 12, 0))
        for bad in ["", "* * * *", "60 * * * *", "*/0 * * * *", "5-1 * * * *", "a * * * *"] { #expect(CronSchedule(bad) == nil) }
    }

    @Test func aShellWithNoDescriptionIsNamedFromItsCommand() {
        #expect(PaneTask.name(command: "cd /x/wt-3 && macos/install.sh --edition orca > log 2>&1; echo exit $?")
            == "install.sh --edition orca")
        #expect(PaneTask.name(command: "FOO=1 sudo npm run dev 2>&1 | tail -3") == "npm run dev")
        #expect(PaneTask.name(command: "sleep 5; echo hi") == "sleep 5")
        #expect(PaneTask.name(command: " ") == nil)
        let shell = #"{"v":1,"state":"task","task":{"id":"b3","kind":"shell","command":"cd /x && swift test --filter Y"}}"#
        #expect(ClaudeMessage.task(shell) == .started(PaneTask(id: "b3", kind: .shell, title: "swift test --filter Y", path: nil)))
        #expect(ClaudeMessage.task(#"{"v":1,"state":"task_done","task":{"id":"b3","ended":"failed"}}"#)
            == .finished("b3", .failed))
    }

    @Test func theStripFitsItsRowsUpToItsCap() {
        let row = PaneTaskRows.rowHeight
        #expect(PaneTaskRows.height(rows: 0) == 0)
        #expect(PaneTaskRows.height(rows: 2) == 2 * row)
        #expect(PaneTaskRows.height(rows: 8) == 8 * row)
        // Past it, half a row shows there's more to scroll to.
        #expect(PaneTaskRows.height(rows: 12) == 8 * row + PaneTaskRows.peek)
    }

    @Test func timesAndTokensReadAsThePinWordsThem() {
        #expect(PaneTaskTime.span(42) == "42s")
        #expect(PaneTaskTime.span(725) == "12m 05s")
        #expect(PaneTaskTime.span(3725) == "1h 02m")
        #expect(PaneTaskTime.tokens(830) == "830 tokens")
        #expect(PaneTaskTime.tokens(6_640) == "6.6k tokens")
        #expect(PaneTaskTime.tokens(128_400) == "128k tokens")
        #expect(PaneTaskTime.quiet(252) == "quiet 4m")
        #expect(PaneTaskTime.quiet(7300) == "quiet 2h")
        #expect(PaneTaskTime.until(40) == "in 40s")
        #expect(PaneTaskTime.until(719.4) == "in 12m")
        #expect(PaneTaskTime.until(7500) == "in 2h 5m")
        #expect(PaneTaskTime.until(3600) == "in 1h")
        #expect(PaneTaskTime.until(3 * 86400) == "in 3d")
    }

    @Test func onlyTheNewestAreKept() {
        var list: [PaneTask] = []
        for index in 0..<(PaneTasks.limit + 3) { list = PaneTasks.updated(list, with: .started(agent("\(index)"))) }
        #expect(list.count == PaneTasks.limit)
        #expect(list.first?.id == "3")
    }

    @MainActor @Test func thePanesListGoesWithItsLastTask() {
        let tasks = PaneTasks()
        let pane = UUID()
        tasks.apply(.started(agent("a")), to: pane)
        tasks.apply(.started(agent("b")), to: pane)
        tasks.apply(.finished("a"), to: pane)
        #expect(tasks.lists[pane]?.map(\.status) == [.done, .running])
        #expect(tasks.hasRunning(pane))
        tasks.apply(.finished("b", .failed), to: pane)
        #expect(!tasks.hasRunning(pane))
        tasks.dismiss("b", from: pane)
        #expect(tasks.lists[pane]?.map(\.id) == ["a"])
        tasks.clear(pane)
        #expect(tasks.lists[pane] == nil)
    }

    @MainActor @Test func aStopEndsWhatItNoLongerNames() {
        let tasks = PaneTasks()
        let pane = UUID()
        for id in ["a", "b", "c"] { tasks.apply(.started(agent(id)), to: pane) }
        tasks.apply(.finished("b", .failed), to: pane)
        tasks.settle(pane, alive: ["c"])
        #expect(tasks.lists[pane]?.map(\.status) == [.done, .failed, .running])
    }

    @MainActor @Test func aFailureGoesOnceATurnBegunAfterItEnds() {
        let tasks = PaneTasks(), pane = UUID(), start = Date(timeIntervalSince1970: 1_000)
        tasks.apply(.started(PaneTask(id: "b1", kind: .shell, title: "Review", path: nil)), to: pane, now: start)
        tasks.apply(.finished("b1", .failed), to: pane, now: start + 10)
        // The turn it failed in ends: Claude may not have read it yet.
        tasks.settle(pane, alive: [], now: start + 20)
        #expect(tasks.lists[pane]?.map(\.id) == ["b1"])
        // The next turn, begun after it failed, ends: it has been read.
        tasks.settle(pane, alive: [], now: start + 60)
        #expect(tasks.lists[pane] == nil)
    }

    @MainActor @Test func aTimerIsDoneOnceItFires() async throws {
        let tasks = PaneTasks()
        let pane = UUID()
        tasks.apply(.started(PaneTask(id: "wakeup", kind: .timer, title: "Check", path: nil, due: Date() + 0.2)), to: pane)
        #expect(tasks.hasRunning(pane))
        try await Task.sleep(for: .seconds(0.6))
        #expect(tasks.lists[pane]?.map(\.status) == [.done])
    }

    @MainActor @Test func aRestartHandsOnWhatStillRuns() throws {
        let now = Date()
        func task(_ id: String, _ kind: PaneTask.Kind, _ status: PaneTask.Status = .running, due: Date? = nil, cron: String? = nil) -> PaneTask {
            PaneTask(id: id, kind: kind, title: id, path: nil, due: due, cron: cron, status: status, started: now - 60)
        }
        let list = [
            task("run", .shell), task("bad", .shell, .failed), task("over", .shell, .done), task("gone", .timer, due: now - 5),
            task("soon", .timer, due: now + 600), task("again", .timer, due: now - 5, cron: "*/5 * * * *"),
        ]
        let pane = UUID()
        let tasks = PaneTasks()
        tasks.restore([pane: try JSONDecoder().decode([PaneTask].self, from: JSONEncoder().encode(list))], now: now)
        #expect(tasks.lists[pane]?.map(\.id) == ["run", "bad", "soon", "again"])
    }

    @Test func onlyClaudesOwnFilesAreRead() {
        let home = "/Users/me", env: [String: String] = [:]
        func subagent(_ path: String) -> String? {
            PaneTask(id: "a1", kind: .subagent, title: "Explore", path: path).readablePath(home: home, environment: env, user: 501)
        }
        func shell(_ path: String, id: String = "b1") -> String? {
            PaneTask(id: id, kind: .shell, title: "Shell", path: path).readablePath(home: home, environment: env, user: 501)
        }
        #expect(subagent("/Users/me/.claude/projects/p/s1/subagents/agent-a1.jsonl") != nil)
        #expect(subagent("/Users/me/.claude/projects/p/s1.jsonl") == nil)
        #expect(subagent("/Users/me/.claude/projects/p/s1/subagents/notes.jsonl") == nil)
        #expect(subagent("/Users/me/.claude/projects/../../../etc/subagents/agent-a.jsonl") == nil)
        #expect(subagent("/Users/me/.codex/sessions/s1/subagents/agent-a1.jsonl") == nil)
        #expect(shell("/private/tmp/claude-501/-p/s1/tasks/b1.output") != nil)
        #expect(shell("/private/tmp/claude-501/-p/s1/tasks/b2.output") == nil)
        #expect(shell("/private/tmp/claude-502/-p/s1/tasks/b1.output") == nil)
        #expect(shell("/private/tmp/claude-501/../../etc/tasks/b1.output") == nil)
        #expect(shell("/Users/me/tasks/b1.output") == nil)
        func team(_ path: String) -> String? {
            PaneTask(id: "t1", kind: .team, title: "Team", path: path).readablePath(home: home, environment: env, user: 501)
        }
        #expect(team("/Users/me/.claude/projects/p/s1/subagents/workflows/wf_1") != nil)
        #expect(team("/Users/me/.claude/projects/p/s1/subagents/workflows") == nil)
        #expect(team("/etc/workflows/wf_1") == nil)
    }

    @Test func aSubagentsTranscriptReadsAsItsSteps() {
        func line(_ object: [String: Any]) -> Data {
            (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        }
        let lines = [
            line(["parentUuid": NSNull(), "type": "user", "message": ["content": "Find where zones load.\nBe brief."]]),
            line(["parentUuid": "1", "type": "assistant", "message": ["content": [
                ["type": "tool_use", "name": "Grep", "input": ["pattern": "zone"]],
                ["type": "tool_use", "name": "Read", "input": ["file_path": "/r/Canvas.swift"]],
            ]]]),
            line(["parentUuid": "2", "type": "user", "message": ["content": [
                ["type": "tool_result", "is_error": true, "content": "No such file\nmore"],
            ]]]),
            line(["parentUuid": "3", "type": "assistant", "message": ["stop_reason": "end_turn", "content": [
                ["type": "text", "text": "Zones load in CanvasZoneStore."],
            ]]]),
        ]
        let feed = TaskFeed.subagent(lines)
        #expect(feed.map(\.0) == [
            "Find where zones load.", "Be brief.", "▸ Searching for \"zone\"", "▸ Reading Canvas.swift",
            "✗ No such file", "Zones load in CanvasZoneStore.", "✓ Done",
        ])
        #expect(feed.map(\.1) == [.brief, .brief, .action, .action, .failed, .words, .done])
    }

    @Test func aSubagentWaitsOnItsBackgroundCommandUntilItsNotificationComes() {
        let started = #"{"content":"Command running in background with ID: bv8i7jjet. Output is being written to: /t/bv8i7jjet.output"}"#
        let notified = #"{"content":"<task-notification>\n<task-id>bv8i7jjet</task-id>\n<status>completed</status>"}"#
        #expect(TaskFeed.waitsOnBackground(started))
        #expect(!TaskFeed.waitsOnBackground(started + "\n" + notified))
        #expect(!TaskFeed.waitsOnBackground(#"{"content":"done"}"#))
    }

    @Test func aSubagentsTokensCountEachReplyOnce() {
        func reply(_ id: String, _ tokens: Int) -> Data {
            let object: [String: Any] = ["type": "assistant", "message": ["id": id, "usage": ["output_tokens": tokens]]]
            return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        }
        // Claude Code writes a line for each part of one reply, each with its usage.
        #expect(TaskFeed.tokens([reply("a", 107), reply("b", 330), reply("b", 330), reply("c", 29)]) == 466)
        #expect(TaskFeed.tokens([Data("{\"type\":\"user\"}".utf8)]) == nil)
    }

    @Test func aShellsOutputLosesItsEscapesAndKeepsWhatAProgressBarEndedOn() {
        let output = Data("\u{1B}[32mready\u{1B}[0m on :5173\n10%\r50%\r100%\n\u{1B}]0;title\u{07}GET / 200\n\n".utf8)
        #expect(TaskFeed.shell(output) == ["ready on :5173", "100%", "GET / 200"])
    }

    @Test func aRowShowsWhatACommandSaidNotHowItEnded() {
        #expect(TaskFeed.withoutEnding(["2 failed", "", "[exited with code 1]"]) == ["2 failed"])
        #expect(TaskFeed.withoutEnding(["waiting", "[killed]"]) == ["waiting"])
        #expect(TaskFeed.withoutEnding(["[exited with code 1]"]) == ["[exited with code 1]"])
        #expect(TaskFeed.withoutEnding(["exited with code 1", "2 failed"]) == ["exited with code 1", "2 failed"])
    }

    @Test func aTeamsJournalReadsAsWhoIsDone() {
        let journal = Data("""
        {"type":"launched"}
        {"type":"started","key":"v2:1","agentId":"a1","label":"review bugs","phase":"Review"}
        {"type":"started","key":"v2:2","agentId":"a2","label":"review speed","phase":"Review"}
        {"type":"result","key":"v2:1","agentId":"a1","result":"fine"}

        """.utf8)
        #expect(TaskFeed.team(journal).map(\.0) == ["✓ review bugs", "▸ review speed", "1 of 2 agents done"])
        #expect(TaskFeed.team(Data()).map(\.0) == ["starting"])
    }

    @Test func toolCallsAreWordedAsTheWatcherWordsThem() {
        #expect(TaskFeed.action("Edit", ["file_path": "/a/b/Foo.swift"]) == "Editing Foo.swift")
        #expect(TaskFeed.action("Bash", ["command": "rm -rf x", "description": "Clean up"]) == "Clean up")
        #expect(TaskFeed.action("WebFetch", ["url": "https://docs.example.com/a"]) == "Reading docs.example.com")
        #expect(TaskFeed.action("mcp__xcode__build_sim", [:]) == "build_sim")
        #expect(TaskFeed.action("Mystery", [:]) == "Mystery")
    }
}
#endif
