#if os(macOS)
import AppKit
import LosttyRemote
import Testing
@testable import Lostty

@MainActor
struct NewWindowPromptTests {
    let repo = NewWindowRepo(root: "/r/app", checkout: "/r/app", commonDir: "/r/app/.git", branch: "main")

    private func makeWindow() -> NSWindow {
        NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled],
                 backing: .buffered, defer: false)
    }

    private func escape(in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    }

    private func key(_ characters: String, code: UInt16 = 0, in window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: code)!
    }

    @Test func aFocusedCardsQuestionTakesItsKeys() {
        let window = makeWindow()
        let prompt = NewWindowPrompt(repo: repo, window: window, noun: "card", takesKeys: { true }, finish: { _, _ in })
        #expect(prompt.take(key("3", in: window)))
        #expect(prompt.stage == .projects)
    }

    @Test func returnMakesANewWorktree() {
        let window = makeWindow()
        let prompt = NewWindowPrompt(repo: repo, window: window, noun: "window") { _, _ in }
        #expect(prompt.take(key("\r", in: window)))
        #expect(prompt.stage == .working)
    }

    @Test func threeListsProjectsAndEscGoesBack() {
        let window = makeWindow()
        let prompt = NewWindowPrompt(repo: repo, window: window, noun: "window") { _, _ in }
        #expect(prompt.take(key("3", in: window)))
        #expect(prompt.stage == .projects)
        #expect(prompt.shown.last?.isHome == true)
        prompt.query = "zzz-none"
        #expect(prompt.shown.isEmpty)
        // Esc clears what's typed, then goes back.
        #expect(prompt.take(escape(in: window)))
        #expect(prompt.query.isEmpty)
        #expect(prompt.stage == .projects)
        #expect(prompt.take(escape(in: window)))
        #expect(prompt.stage == .choosing)
    }

    @Test func aProjectZonesCardMakesItsWorktreeWithoutAsking() {
        let prompt = NewWindowPrompt(repo: repo, worktreeAtOnce: true, window: makeWindow()) { _, _ in }
        #expect(prompt.stage == .working)
    }

    @Test func withNoRepoItStartsOnTheProjectsAndEscKeepsTheTerminal() {
        let window = makeWindow()
        var picked: String??
        let prompt = NewWindowPrompt(repo: nil, projectsIn: "/nowhere", window: window) { folder, _ in picked = folder }
        #expect(prompt.stage == .projects)
        #expect(prompt.shown.map(\.isHome) == [true])
        prompt.back()
        #expect(prompt.stage == .agent)
        prompt.pickAgent(nil)
        #expect(picked == .some(nil))
    }

    @Test func aTerminalOutsideAnyRepoLooksBesideTheZonesFolders() {
        #expect(NewWindowProject.folder(near: ["/nowhere/x", NSTemporaryDirectory()])
            == (NSTemporaryDirectory() as NSString).deletingLastPathComponent)
    }

    private func withFolder(_ test: (String) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("NewWindowProjects-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try test(dir)
    }

    @Test func projectsAreTheFoldersBesideTheTerminalsMostRecentFirst() throws {
        try withFolder { dir in
            let files = FileManager.default
            for (name, age) in [("old", 100.0), ("new", 10.0), ("here", 0.0)] {
                try files.createDirectory(atPath: "\(dir)/\(name)/.git", withIntermediateDirectories: true)
                try files.setAttributes(
                    [.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: "\(dir)/\(name)/.git")
            }
            // Not a repo, just made in Finder; a file and a hidden folder aren't projects.
            try files.createDirectory(atPath: "\(dir)/friendgroup", withIntermediateDirectories: true)
            try files.createDirectory(atPath: "\(dir)/.hidden", withIntermediateDirectories: true)
            #expect(files.createFile(atPath: "\(dir)/notes.txt", contents: nil))
            let names = NewWindowProject.list(near: "\(dir)/here").map(\.name)
            #expect(names == ["friendgroup", "new", "old", "Home folder"])
        }
    }

    @Test func aSearchThatFindsNothingNamesANewFolderAndStartsThere() throws {
        try withFolder { dir in
            var picked: String??
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: makeWindow()) { folder, _ in picked = folder }
            prompt.query = "brand-new "
            prompt.chooseSelected()
            #expect(prompt.stage == .naming)
            #expect(prompt.folderName == "brand-new")
            prompt.makeFolder()
            prompt.pickAgent(nil)
            #expect(picked == .some("\(dir)/brand-new"))
            #expect(NewWindowProject.list(in: dir, leaving: nil).map(\.name) == ["brand-new", "Home folder"])
        }
    }

    @Test func aNewFoldersNameMustBeFreeAndPlain() throws {
        try withFolder { dir in
            try FileManager.default.createDirectory(atPath: "\(dir)/taken", withIntermediateDirectories: true)
            var ended = false
            let window = makeWindow()
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: window) { _, _ in ended = true }
            prompt.nameFolder()
            for name in ["", "  ", "taken", "..", ".hidden", "a/b"] {
                prompt.folderName = name
                prompt.makeFolder()
                #expect(prompt.error != nil, "\(name)")
            }
            #expect(!ended)
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir) == ["taken"])
            prompt.back()
            #expect(prompt.stage == .projects)
            #expect(prompt.error == nil)
        }
    }

    private final class Asked: @unchecked Sendable { var folders: [String] = [] }

    @Test func aNewFolderGetsNoRepoUnlessAsked() throws {
        try withFolder { dir in
            let asked = Asked()
            var picked: String??
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: makeWindow(), makeRepo: {
                asked.folders.append($0)
                return nil
            }, finish: { folder, _ in picked = folder })
            prompt.nameFolder()
            prompt.folderName = "plain"
            prompt.makeFolder()
            prompt.pickAgent(nil)
            #expect(picked == .some("\(dir)/plain"))
            #expect(asked.folders.isEmpty)
        }
    }

    @Test func aFailedGitHubRepoKeepsTheFolderAndCanBeTriedAgain() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("NewWindowProjects-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let asked = Asked()
        var picked: String??
        let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: makeWindow(), makeRepo: {
            asked.folders.append($0)
            return asked.folders.count == 1 ? .init(message: "offline") : nil
        }, finish: { folder, _ in picked = folder })
        prompt.nameFolder()
        prompt.folderName = "app"
        prompt.wantsGitHub = true
        prompt.makeFolder()
        #expect(prompt.stage == .creating)
        while prompt.stage == .creating { await Task.yield() }
        #expect(prompt.error == "offline")
        #expect(prompt.madeFolder?.path == "\(dir)/app")
        #expect(picked == nil)
        prompt.makeFolder()
        while prompt.stage != .agent { await Task.yield() }
        prompt.pickAgent(nil)
        #expect(picked == .some("\(dir)/app"))
        #expect(asked.folders == ["\(dir)/app", "\(dir)/app"])
    }

    /// A gh that does what `gh repo create` does with its arguments, to a
    /// bare repo beside the folder, and writes them down.
    private func fakeGH(in dir: String, fails: Bool = false) throws -> String {
        let path = "\(dir)/gh"
        let body = fails ? "echo 'GraphQL: Name already exists on this account' >&2; exit 1" : """
        printf '%s\\n' "$@" > '\(dir)/args'
        git init --quiet --bare '\(dir)/remote.git' && git -C "$5" remote add origin '\(dir)/remote.git' \
          && git -C "$5" push --quiet -u origin HEAD
        """
        try "#!/bin/sh\n\(body)\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    @Test func aRepoIsPrivateHasAFirstCommitAndIsPushed() throws {
        try withFolder { dir in
            let folder = "\(dir)/my app"
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            #expect(NewProjectRepo.make(in: folder, gh: try fakeGH(in: dir)) == nil)
            let args = try String(contentsOfFile: "\(dir)/args", encoding: .utf8).split(separator: "\n").map(String.init)
            #expect(args == ["repo", "create", "--private", "--source", folder, "--remote", "origin", "--push", "--", "my app"])
            #expect(NewWindowRepo.read(pwd: folder)?.branch == "main")
            #expect(Git.run(["rev-parse", "main"], in: "\(dir)/remote.git") == Git.run(["rev-parse", "HEAD"], in: folder))
        }
    }

    @Test func aGitHubFailureLeavesGitSetUpAndTryingAgainFinishes() throws {
        try withFolder { dir in
            let folder = "\(dir)/app"
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            #expect(NewProjectRepo.make(in: folder, gh: try fakeGH(in: dir, fails: true))?.message
                .contains("Name already exists") == true)
            #expect(NewProjectRepo.make(in: folder, gh: nil)?.message.contains("gh") == true)
            #expect(NewProjectRepo.make(in: folder, gh: try fakeGH(in: dir)) == nil)
            #expect(Git.run(["rev-list", "--count", "HEAD"], in: folder) == "1\n")
        }
    }

    @Test func downStopsAtTheLastFolderAndAClickLightsOneWithoutStarting() throws {
        try withProjects(["a", "b"]) { dir in
            let window = makeWindow()
            var started = false
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: window) { _, _ in started = true }
            for _ in 0..<5 {
                #expect(prompt.take(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: 125)!))
            }
            #expect(prompt.selected == prompt.shown.count - 1)
            prompt.select(0)
            #expect(prompt.selected == 0)
            #expect(!started)
        }
    }

    @Test func anotherCardsQuestionLeavesTheKeysToTheFocusedCard() {
        let window = makeWindow()
        var picked: String??
        let prompt = NewWindowPrompt(repo: repo, window: window, noun: "card", takesKeys: { false },
                                     finish: { folder, _ in picked = folder })
        #expect(!prompt.take(key("3", in: window)))
        #expect(picked == nil)
    }

    @Test func aNumberSelectsAndTheChoiceTurnsGreenOnlyWhenItsRowIsLeft() {
        let window = makeWindow()
        var started: (folder: String?, agent: TerminalAgent?)?
        let prompt = NewWindowPrompt(repo: repo, window: window) { started = ($0, $1) }
        #expect(prompt.take(key("1", in: window)))
        #expect(prompt.stage == .agent)
        #expect(prompt.take(key("2", in: window)))
        #expect(prompt.clickedAgent == 1)
        #expect(!prompt.agentDone)
        #expect(prompt.row == .agent)
        #expect(prompt.take(key("\t", code: 48, in: window)))
        #expect(prompt.agentDone)
        #expect(prompt.row == .job)
        #expect(prompt.take(key("3", in: window)))
        #expect(!prompt.jobDone)
        #expect(prompt.take(key("\r", in: window)))
        #expect(prompt.jobDone)
        #expect(prompt.row == .start)
        #expect(started == nil)
        #expect(prompt.take(key("\r", in: window)))
        #expect(started?.folder == nil)
        #expect(started?.agent == NewWindowPrompt.agents[1])
        #expect(prompt.job == NewWindowPrompt.jobs[2])
    }

    @Test func comingBackKeepsAGreenRowGreenUntilAnotherCardIsPicked() {
        var started = false
        let prompt = NewWindowPrompt(repo: nil, window: makeWindow()) { _, _ in started = true }
        // A click in the focused row selects, without green; Start does nothing yet.
        prompt.clickAgent(2)
        #expect(prompt.clickedAgent == 2)
        #expect(!prompt.agentDone)
        prompt.startAgent()
        #expect(!started)
        // A click on a job moves the focus there and selects it; the agent turns green.
        prompt.clickJob(1)
        #expect(prompt.row == .job)
        #expect(prompt.agentDone)
        #expect(prompt.cardJob == 1)
        prompt.clickJob(1)
        #expect(prompt.ready)
        #expect(prompt.row == .start)
        // Back on the agent: both stay green; confirming it again goes on to Start.
        prompt.clickAgent(2)
        #expect(prompt.row == .agent)
        #expect(prompt.ready)
        prompt.clickAgent(2)
        #expect(prompt.jobDone)
        #expect(prompt.row == .start)
        // Picking another agent clears its green, and Start waits again.
        prompt.clickAgent(0)
        #expect(prompt.clickedAgent == 0)
        #expect(!prompt.agentDone)
        #expect(prompt.jobDone)
        prompt.startAgent()
        #expect(!started)
        prompt.clickAgent(0)
        #expect(prompt.row == .start)
        prompt.startAgent()
        #expect(started)
    }

    @Test func aSecondClickOnTheSelectedCardConfirmsItAndMovesOnToStart() {
        var started = false
        let prompt = NewWindowPrompt(repo: nil, window: makeWindow()) { _, _ in started = true }
        prompt.clickAgent(1)
        #expect(!prompt.agentDone)
        prompt.clickAgent(1)
        #expect(prompt.agentDone)
        #expect(prompt.row == .job)
        prompt.clickJob(2)
        prompt.clickJob(2)
        #expect(prompt.jobDone)
        #expect(prompt.row == .start)
        #expect(prompt.startFlashes == 1)
        #expect(!started)
    }

    @Test func downFromTheJobsKeepsTheAgentGreenAndGoesToStartUpGoesBack() {
        let window = makeWindow()
        var started = false
        let prompt = NewWindowPrompt(repo: nil, window: window) { _, _ in started = true }
        #expect(prompt.take(key("", code: 125, in: window)))
        #expect(prompt.row == .job)
        #expect(prompt.take(key("", code: 125, in: window)))
        #expect(prompt.row == .start)
        #expect(prompt.ready)
        #expect(prompt.take(key("", code: 126, in: window)))
        #expect(prompt.row == .job)
        #expect(prompt.agentDone)
        #expect(prompt.jobDone)
        // Up to the agents, then down: always the jobs, never straight to Start.
        #expect(prompt.take(key("", code: 126, in: window)))
        #expect(prompt.row == .agent)
        #expect(prompt.take(key("", code: 125, in: window)))
        #expect(prompt.row == .job)
        #expect(prompt.take(key("", code: 125, in: window)))
        #expect(prompt.take(key("\r", in: window)))
        #expect(started)
    }

    @Test func zeroPicksNoJobFeatureIsTheDefault() {
        let window = makeWindow()
        var started = false
        let prompt = NewWindowPrompt(repo: nil, window: window) { _, _ in started = true }
        #expect(NewWindowPrompt.cardJobs[prompt.cardJob] == "Feature")
        #expect(prompt.take(key("0", in: window)))
        #expect(prompt.clickedAgent == 0)
        #expect(prompt.take(key("", code: 125, in: window)))
        #expect(prompt.take(key("0", in: window)))
        #expect(prompt.cardJob == 0)
        #expect(prompt.take(key("\r", in: window)))
        #expect(prompt.take(key("\r", in: window)))
        #expect(started)
        #expect(prompt.job == nil)
    }

    @Test func whileTheWorktreeIsMadeTheAgentCardShowsAndStartWaitsForIt() {
        let window = makeWindow()
        var started = false
        var cancelled = false
        let prompt = NewWindowPrompt(
            repo: repo, worktreeAtOnce: true, window: window, cancel: { cancelled = true },
            finish: { _, _ in started = true }
        )
        #expect(prompt.stage == .working)
        #expect(prompt.asksAgent)
        #expect(prompt.take(key("\r", in: window)))
        #expect(prompt.take(key("\r", in: window)))
        #expect(prompt.ready)
        #expect(prompt.take(key("\r", in: window)))
        #expect(!started)
        #expect(!prompt.asksAgent)
        #expect(prompt.isStarting)
        prompt.cancelStarting()
        #expect(cancelled)
        #expect(!started)
    }

    @Test func startWithDelayShowsStartingScreenAndCancelStopsBeforeOpening() async {
        let window = makeWindow()
        var started = false
        var cancelled = false
        let prompt = NewWindowPrompt(
            repo: nil, window: window, startDelay: 5, cancel: { cancelled = true },
            finish: { _, _ in started = true }
        )
        prompt.clickAgent(0)
        prompt.clickJob(1)
        prompt.clickJob(1)
        prompt.startAgent()
        #expect(prompt.stage == .starting)
        #expect(prompt.isStarting)
        #expect(!started)
        #expect(prompt.take(escape(in: window)))
        #expect(cancelled)
        #expect(!started)
    }

    @Test func aTerminalWithNoProjectAsksOnlyTheAgentAndEscIsAShell() {
        let window = makeWindow()
        var started: (folder: String?, agent: TerminalAgent?)?
        let prompt = NewWindowPrompt(repo: nil, window: window) { started = ($0, $1) }
        #expect(prompt.stage == .agent)
        #expect(prompt.take(key("9", in: window)))
        #expect(started == nil)
        #expect(prompt.take(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!))
        #expect(started != nil)
        #expect(started?.agent == nil)
    }

    @Test func anAgentsNameAndASpacePickItTheRestSearchesFoldersAndASlashPicksTheJob() {
        #expect(NewWindowPrompt.split("co ga").agent == .some(.codex))
        #expect(NewWindowPrompt.split("co ga").folder == "ga")
        #expect(NewWindowPrompt.split("cl lost").agent == .some(.claude))
        #expect(NewWindowPrompt.split("sh ").agent == .some(nil))
        // No space yet: a folder search, so "core" or "codex" can be found.
        #expect(NewWindowPrompt.split("co").agent == nil)
        #expect(NewWindowPrompt.split("core").folder == "core")
        #expect(NewWindowPrompt.split("lostty").agent == nil)
        let typed = NewWindowPrompt.split("co hu /fea")
        #expect(typed.agent == .some(.codex))
        #expect(typed.folder == "hu")
        #expect(typed.job.map { NewWindowPrompt.jobs[$0] } == "Feature")
        #expect(NewWindowPrompt.split("my app /fe").folder == "my app")
        #expect(NewWindowPrompt.split("a/b").folder == "a/b")
    }

    private func withProjects(_ names: [String], _ test: (String) throws -> Void) throws {
        try withFolder { dir in
            for name in names { try FileManager.default.createDirectory(atPath: "\(dir)/\(name)", withIntermediateDirectories: true) }
            try test(dir)
        }
    }

    @Test func typingAnAgentAndAFolderThenReturnStartsItThereWithoutAskingAgain() throws {
        try withProjects(["lostty", "garden"]) { dir in
            var started: (folder: String?, agent: TerminalAgent?)?
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: makeWindow()) { started = ($0, $1) }
            #expect(!prompt.searching)
            prompt.query = "co ga"
            #expect(prompt.searching)
            #expect(prompt.agentChoice == .codex)
            #expect(prompt.shown.map(\.name) == ["garden"])
            prompt.chooseSelected()
            #expect(started?.folder == "\(dir)/garden")
            #expect(started?.agent == .codex)
        }
    }

    @Test func featureComesFirstTabMovesToInstallerAndItGoesWithTheTerminal() throws {
        try withProjects(["lostty"]) { dir in
            let window = makeWindow()
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: window) { _, _ in }
            #expect(NewWindowPrompt.jobs[prompt.jobIndex] == "Feature")
            #expect(prompt.take(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!))
            #expect(NewWindowPrompt.jobs[prompt.jobIndex] == "Installer")
            prompt.pickJob(5)
            #expect(prompt.job == nil)
            prompt.chooseSelected()
            #expect(prompt.job == "Installer")
        }
    }

    @Test func onlyClaudeTakesCaptain() throws {
        try withProjects(["lostty"]) { dir in
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: makeWindow()) { _, _ in }
            let captain = try #require(NewWindowPrompt.jobs.firstIndex(of: "Captain"))
            prompt.pickJob(captain)
            #expect(prompt.jobChoice == captain)
            prompt.click(.codex)
            #expect(prompt.jobChoice == 0)
            prompt.pickJob(captain)
            #expect(prompt.jobChoice == 0)
            prompt.chooseSelected()
            #expect(prompt.job == "Feature")
        }
    }

    @Test func withNothingTypedANumberPicksThatAgentAndReturnStartsIt() throws {
        try withProjects(["lostty"]) { dir in
            let window = makeWindow()
            var started: (folder: String?, agent: TerminalAgent?)?
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: window) { started = ($0, $1) }
            #expect(prompt.take(key("2", in: window)))
            #expect(started == nil)
            #expect(prompt.agentChoice == NewWindowPrompt.agents[1])
            prompt.chooseSelected()
            #expect(started?.folder == "\(dir)/lostty")
            #expect(started?.agent == NewWindowPrompt.agents[1])
        }
    }

    @Test func aTypedJobGoesWithTheTerminalAndAClickGivesWayToIt() throws {
        try withProjects(["lostty"]) { dir in
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: makeWindow()) { _, _ in }
            prompt.query = "co lo /fe"
            #expect(prompt.jobChoice == 0)
            prompt.pickJob(0)
            #expect(prompt.query == "co lo")
            prompt.click(.claude)
            #expect(prompt.query == "lo")
            prompt.query = "lo /feat"
            prompt.chooseSelected()
            #expect(prompt.job == "Feature")
        }
    }

    @Test func aClickedAgentStartsInTheFolderClickedAndTypingANumberIntoTheSearchIsJustText() throws {
        try withProjects(["lostty"]) { dir in
            let window = makeWindow()
            var started: (folder: String?, agent: TerminalAgent?)?
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: window) { started = ($0, $1) }
            prompt.click(.agy)
            prompt.query = "lo"
            #expect(!prompt.take(key("2", in: window)))
            prompt.choose(prompt.shown[0])
            #expect(started?.agent == .agy)
        }
    }

    @Test func escClearsWhatsTypedThenCancelsTheNewTerminal() throws {
        try withProjects(["lostty"]) { dir in
            let window = makeWindow()
            var cancelled = false
            var started: (folder: String?, agent: TerminalAgent?)?
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: window, cancel: { cancelled = true },
                                         finish: { started = ($0, $1) })
            prompt.query = "co"
            #expect(prompt.take(escape(in: window)))
            #expect(prompt.query.isEmpty)
            #expect(!cancelled)
            #expect(prompt.take(escape(in: window)))
            #expect(cancelled)
            #expect(started == nil)
        }
    }

    @Test func withNothingToCancelEscStartsAPlainShellWhereTheTerminalIs() throws {
        try withProjects(["lostty"]) { dir in
            let window = makeWindow()
            var started: (folder: String?, agent: TerminalAgent?)?
            let prompt = NewWindowPrompt(repo: nil, projectsIn: dir, window: window) { started = ($0, $1) }
            prompt.query = "co"
            #expect(prompt.take(escape(in: window)))
            #expect(started == nil)
            #expect(prompt.take(escape(in: window)))
            #expect(started != nil)
            #expect(started?.folder == nil)
            #expect(started?.agent == nil)
        }
    }

    @Test func theAgentsAreClaudeFirstThenTheOthers() {
        #expect(NewWindowPrompt.agents.first == .claude)
        #expect(NewWindowPrompt.agents.contains(.codex))
    }
}
#endif
