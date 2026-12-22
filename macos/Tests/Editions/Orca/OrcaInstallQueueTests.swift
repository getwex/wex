#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct OrcaInstallQueueTests {
    @Test func oneCardPerBranchKeepsDirectChangesSeparate() {
        let rows = ["one", nil, "two", "one", nil].enumerated().map { index, branch in
            OrcaInstallQueueItem(id: String(index), titles: ["Change \(index)"], from: branch)
        }
        let cards = OrcaInstallQueueGit.grouped(rows)
        #expect(cards.map(\.id) == ["0", "1", "2", "4"])
        #expect(cards.first?.titles == ["Change 0", "Change 3"])
        #expect(cards.first?.key != rows.first?.key)
        #expect(OrcaInstallQueueGit.grouped([rows[3]]).first?.titles == ["Change 3"])
    }

    @Test func fallbackUsesAppWordsAndHidesTechnicalDetails() {
        let item = OrcaInstallQueueItem(id: "a", titles: ["wex: canvas: bottom bar clicks land again; a double click turns on select mode"], from: "wt-9")
        #expect(OrcaInstallWords.fallback(item).headline == "Bottom bar clicks land again")
        for title in ["TurnPin notices a pane", "Change OrcaAgentFeed.swift", "Move wt-9", "Fix hook deadbeef", "Repair mybranch"] {
            let hidden = OrcaInstallQueueItem(id: "a", titles: [title], from: "mybranch")
            #expect(OrcaInstallWords.fallback(hidden) == OrcaInstallWords(headline: "Wex update"))
            #expect(OrcaInstallWords.clean(title, branch: hidden.from) == nil)
        }
    }

    @Test func realTitlesGiveTheWriterContextWithoutAddingLines() {
        let titles = """
        wex: side menu: a page sent again moves to the top of its terminal's list
        wex: side menu: a terminal shows its first 10 pages, then a "more pages" row for the rest
        """
        let item = OrcaInstallQueueItem(id: "a", titles: [String(titles.split(separator: "\n")[1])], from: "wt-9")
        #expect(OrcaInstallWords.fallback(item) == OrcaInstallWords(headline: "Side menu", detail: "A terminal shows its first 10 pages"))
        let prompt = OrcaInstallWords.prompt(titles)
        #expect(prompt.hasSuffix(titles))
        #expect(prompt.contains(OrcaModelCalls.dataLine))
        let answer = "Side menu shows 10 pages first\nSelect More pages to see the rest"
        #expect(OrcaInstallWords.clean(answer, branch: nil)?.detail == "Select More pages to see the rest")
        #expect(OrcaInstallWords.clean(answer + "\nMore context", branch: nil) == nil)
    }

    @Test func aCommitTitleReadsAsPlainWords() {
        #expect(OrcaInstallQueueGit.plain("lostty: canvas: the pill matches its card") == "The pill matches its card")
        #expect(OrcaInstallQueueGit.plain("lostty: side menu: no page count") == "Side menu: no page count")
        #expect(OrcaInstallQueueGit.plain("Fix the build") == "Fix the build")
    }

    @Test func aMergeNamesTheBranchItBrought() {
        #expect(OrcaInstallQueueGit.branch(ofMerge: "Merge branch 'wex-card' into wt-9") == "wex-card")
        #expect(OrcaInstallQueueGit.branch(ofMerge: "Merge main into wex-artifact-port") == nil)
    }

    @Test func theFolderIsTmuxsAndElseTheReportedOne() {
        let listing = "AAA\t/repo/wt-9\nBBB\t/elsewhere\n\t/no-surface\n"
        #expect(OrcaInstallQueueGit.folder(of: "AAA", in: listing, reported: "/stale") == "/repo/wt-9")
        #expect(OrcaInstallQueueGit.folder(of: "CCC", in: listing, reported: "/reported") == "/reported")
        #expect(OrcaInstallQueueGit.folder(of: "CCC", in: listing, reported: nil) == nil)
    }

    @Test func theLastMergedPRLinksToItsPage() throws {
        let merge = try #require(OrcaInstallQueueGit.merge("1765800000\tMerge pull request #12 from Lawliang/wt-9\n",
                                                           remote: "git@github.com:getwex/wex.git\n"))
        #expect(merge.number == 12)
        #expect(merge.url?.absoluteString == "https://github.com/getwex/wex/pull/12")
        #expect(OrcaInstallQueueGit.repoPage("https://github.com/getwex/wex.git") == "https://github.com/getwex/wex")
        #expect(OrcaInstallQueueGit.merge("1765800000\tMerge main into wt-9", remote: nil) == nil)
    }

    @Test func anInstallShowsOnlyWhileItsScriptRuns() throws {
        let note = "pid=42\ncommit=abc\nat=1765800000\n"
        let running = try #require(OrcaInstallQueueGit.Running(note: note, isAlive: { $0 == 42 }))
        #expect(running.commit == "abc")
        #expect(running.started == Date(timeIntervalSince1970: 1_765_800_000))
        #expect(OrcaInstallQueueGit.Running(note: note, isAlive: { _ in false }) == nil)
        #expect(OrcaInstallQueueGit.Running(note: "pid=42\n", isAlive: { _ in true }) == nil)
    }

    @Test func theQueueListsWhatABranchAddsPastTheInstalledBuild() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString)").path
        func git(_ args: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", repo, "-c", "user.name=t", "-c", "user.email=t@t"] + args
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
        }
        try FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main")
        try git("commit", "-q", "--allow-empty", "-m", "start")
        try git("checkout", "-q", "-b", "side")
        try git("commit", "-q", "--allow-empty", "-m", "lostty: canvas: pills stack")
        try git("checkout", "-q", "-b", "wt", "main")
        try git("merge", "-q", "--no-ff", "side", "-m", "Merge branch 'side' into wt")
        try git("commit", "-q", "--allow-empty", "-m", "lostty: queue: the panel shows")
        let items = OrcaInstallQueueGit.items(repo, "main..HEAD")
        #expect(items.map(\.title) == ["The panel shows", "Pills stack"])
        #expect(items.map(\.from) == [nil, "side"])
        // A PR merge into main past what was installed lists only what's new.
        try git("tag", "installed")
        try git("checkout", "-q", "main")
        try git("merge", "-q", "--no-ff", "wt", "-m", "Merge pull request #3 from o/wt")
        try git("checkout", "-q", "wt")
        try git("merge", "-q", "--ff-only", "main")
        try git("commit", "-q", "--allow-empty", "-m", "lostty: queue: a new change")
        #expect(OrcaInstallQueueGit.items(repo, "installed..HEAD").map(\.title) == ["A new change"])
    }

    @MainActor
    @Test func installCardsTryLunaThenHaikuThenPlainWords() async {
        let item = OrcaInstallQueueItem(id: "x", titles: ["wex: canvas: bottom bar clicks land again"], from: nil)
        var calls: [String] = []
        let luna = await OrcaInstallSummaries.write(item) { command, model, _ in
            calls.append(model ?? command)
            return "The install queue shows three columns\nSee what’s next, installing, and installed"
        }
        #expect(calls == ["gpt-6-luna"])
        #expect(luna?.headline == "Install queue shows three columns")
        calls = []
        let haiku = await OrcaInstallSummaries.write(item) { command, model, _ in
            calls.append(command)
            return model == nil ? "Use the bottom bar again" : "OrcaAgentFeed"
        }
        #expect(calls == ["codex", "claude"])
        #expect(haiku?.headline == "Use the bottom bar again")
        let missing = await OrcaInstallSummaries.write(item) { _, _, _ in nil }
        #expect(missing == nil)
        #expect((missing ?? .fallback(item)).headline == "Bottom bar clicks land again")
    }
}
#endif
