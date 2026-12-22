#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct SharpenerTests {
    @Test func addsTheModsToThePanesPluginFolders() {
        #expect(Sharpener.pluginDirs(existing: nil, mods: ["/A/mod"]) == "/A/mod")
        #expect(Sharpener.pluginDirs(existing: "", mods: ["/A/mod"]) == "/A/mod")
        #expect(Sharpener.pluginDirs(existing: "/mine", mods: ["/A/mod"]) == "/mine:/A/mod")
        #expect(Sharpener.pluginDirs(existing: "/mine:/A/mod", mods: ["/A/mod", "/B/mod"]) == "/mine:/A/mod:/B/mod")
    }

    @Test func readsTheSharpenedMessagesID() {
        // Exact JSON `+sharpen-log` encodes (see sharpen_log.zig).
        #expect(ClaudeMessage.sharpened(#"{"v":1,"state":"sharpened","id":"a1b2c3"}"#) == "a1b2c3")
        #expect(ClaudeMessage.sharpened(#"{"v":1,"state":"busy"}"#) == nil)
        #expect(ClaudeMessage.sharpened(#"{"v":1,"state":"sharpened","id":"../x"}"#) == nil)
        #expect(ClaudeMessage.sharpened(#"{"v":2,"state":"sharpened","id":"a1"}"#) == nil)
    }

    @Test func findsTheEntryInTheLog() {
        let log = """
        {"verdict":"clean","original":"why?","sent":"why?","id":"aa","time":1}
        not json
        {"verdict":"rewritten","original":"the scroll thing","sent":"scrolling broke. repro first.","fixed":["repro first"],"tells":["filler"],"id":"bb","time":2}

        """
        let entry = Sharpener.entry(id: "bb", in: log)
        #expect(entry?.original == "the scroll thing")
        #expect(entry?.sent == "scrolling broke. repro first.")
        // A rewrite from before the sharpener said what it cut and added.
        #expect(entry?.isRewrite == true && entry?.addedNote == nil)
        #expect(Sharpener.entry(id: "zz", in: log) == nil)
    }

    @Test func readsTheLogsTailWhenTheCutSplitsACharacter() {
        let line = #"{"verdict":"rewritten","original":"é","sent":"b","id":"cc","time":1}"#
        let whole = Data(("xé\n" + line + "\n").utf8)
        // Cut inside the "é" of the first line, as a seek from the end can.
        let tail = whole.subdata(in: 2..<whole.count)
        #expect(Sharpener.entry(id: "cc", in: Sharpener.tailText(tail, cut: true) ?? "")?.original == "é")
    }

    @Test func copiesTheModOutOfTheAppReplacingAnOldCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("bundle/lostty-sharpener")
        let target = root.appendingPathComponent("support/mods/lostty-sharpener")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("hooks"), withIntermediateDirectories: true)
        try Data("new".utf8).write(to: source.appendingPathComponent("hooks/register.ts"))
        try FileManager.default.createDirectory(at: target.appendingPathComponent("hooks"), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: target.appendingPathComponent("hooks/register.ts"))
        try Data("stale".utf8).write(to: target.appendingPathComponent("hooks/gone.ts"))

        #expect(Sharpener.copyMod(from: source, to: target))
        #expect(try String(contentsOf: target.appendingPathComponent("hooks/register.ts"), encoding: .utf8) == "new")
        #expect(!FileManager.default.fileExists(atPath: target.appendingPathComponent("hooks/gone.ts").path))
    }

    @Test func leavesAnUnchangedCopyAloneSoClaudeCodeDoesNotReloadIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("bundle/lostty-sharpener")
        let target = root.appendingPathComponent("support/mods/lostty-sharpener")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("hooks"), withIntermediateDirectories: true)
        try Data("same".utf8).write(to: source.appendingPathComponent("hooks/register.ts"))
        #expect(Sharpener.copyMod(from: source, to: target))
        let mark = target.appendingPathComponent(".claude-plugin-types")
        try Data("claude's".utf8).write(to: mark)

        #expect(Sharpener.copyMod(from: source, to: target))
        #expect(FileManager.default.fileExists(atPath: mark.path))
    }

    @MainActor @Test func eachTerminalHasItsOwnSwitchOffByDefault() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let one = UUID(), two = UUID()
        let sharpens = PaneSharpens(folder: folder)
        #expect(!sharpens.isOn(one))

        sharpens.setOn(true, for: one)
        #expect(sharpens.isOn(one))
        #expect(!sharpens.isOn(two))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("on/\(one.uuidString)").path))
        // A new launch reads the switches back.
        #expect(PaneSharpens(folder: folder).isOn(one))

        sharpens.setOn(false, for: one)
        #expect(!sharpens.isOn(one))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("on/\(one.uuidString)").path))
    }

    @MainActor @Test func dictationIsNotedForThePaneOnlyWhileItsSwitchIsOn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pane = UUID()
        let file = folder.appendingPathComponent("dictated/\(pane.uuidString)")
        let sharpens = PaneSharpens(folder: folder)
        sharpens.noteDictated("so um the dock", in: pane)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        sharpens.setOn(true, for: pane)
        sharpens.noteDictated("so um the dock", in: pane)
        #expect(try String(contentsOf: file, encoding: .utf8) == "so um the dock")
    }

    @Test func aSharpenedMessageWithNoIDClearsTheStrip() {
        #expect(ClaudeMessage.sharpenCleared(#"{"v":1,"state":"sharpened"}"#))
        #expect(!ClaudeMessage.sharpenCleared(#"{"v":1,"state":"sharpened","id":"a1"}"#))
        #expect(!ClaudeMessage.sharpenCleared(#"{"v":1,"state":"busy"}"#))
    }

    @Test func aMessageSaysWhyThereIsNoRewrite() {
        #expect(ClaudeMessage.sharpenClean(#"{"v":1,"state":"sharpened","clean":true}"#))
        #expect(ClaudeMessage.sharpenCleared(#"{"v":1,"state":"sharpened","clean":true}"#))
        #expect(!ClaudeMessage.sharpenClean(#"{"v":1,"state":"sharpened"}"#))
        #expect(ClaudeMessage.sharpening(#"{"v":1,"state":"sharpening"}"#))
        #expect(!ClaudeMessage.sharpening(#"{"v":1,"state":"sharpened"}"#))
    }

    private func entry(cut: [String]? = nil, added: [Sharpener.Entry.Added]? = nil) -> Sharpener.Entry {
        .init(id: "a", original: "", sent: "", cut: cut, added: added)
    }

    @Test func theLineNamesWhatWasAdded() {
        let asks = [Sharpener.Entry.Added(text: "let me review before you build", label: "review first"), .init(text: "show me", label: "a screenshot")]
        #expect(entry(added: asks).addedNote == "+ review first, a screenshot")
        #expect(entry(added: []).addedNote == nil)
        #expect(entry(cut: ["um"], added: asks).summary == "Trimmed the filler and added two useful asks.")
        #expect(entry(added: [asks[0]]).summary == "Added one useful ask.")
        #expect(entry(cut: ["um"]).summary == "Trimmed the filler.")
        #expect(entry().summary == "Reworded to be clearer.")
        var termed = entry(cut: ["um"], added: [asks[0]])
        termed.terms = [.init(from: "standing time", to: "hold")]
        termed.tags = ["animation", "timing"]
        #expect(termed.summary == "Trimmed the filler, used one field term and added one useful ask.")
        #expect(termed.tagsNote == "animation · timing")
        #expect(entry().tagsNote == nil)
    }

    @Test func oldAndNewLogLinesBothRead() {
        let pane = UUID()
        let log = [
            #"{"id":"a1","verdict":"rewritten","original":"um fix it","sent":"Fix it.","pane":"\#(pane.uuidString)","cut":["um"]}"#,
            #"{"id":"a2","verdict":"clean","original":"what branch is this","sent":"what branch is this","pane":"\#(pane.uuidString)","tags":["git"]}"#,
            #"{"id":"a3","verdict":"rewritten","original":"too much standing time, more acceleraty","sent":"too long a hold, more ease in","pane":"\#(pane.uuidString)","tags":["animation"],"terms":[{"from":"too much standing time","to":"too long a hold"},{"from":"acceleraty","to":"ease in"}]}"#,
        ].joined(separator: "\n")
        let entries = Sharpener.recent(pane: pane, in: log)
        #expect(entries.map(\.id) == ["a3", "a2", "a1"])
        #expect(entries[0].summary == "Used two field terms." && entries[0].tagsNote == "animation")
        #expect(entries[1].tagsNote == "git" && entries[1].terms == nil)
        #expect(entries[2].tags == nil && entries[2].summary == "Trimmed the filler.")
    }

    @Test func marksWholeWordsInOrder() {
        let text = "Um the album is um like unlike um that"
        let marked = Sharpener.marks(["Um", "um", "like", "um", "not there"], in: text).map { text[$0] }
        #expect(marked == ["Um", "um", "like", "um"])
        let starts = Sharpener.marks(["um", "like"], in: text).map { text.distance(from: text.startIndex, to: $0.lowerBound) }
        #expect(starts == [16, 19])
        // Out of order, and at the ends.
        #expect(Sharpener.marks(["that", "Um"], in: text).map { text[$0] } == ["Um", "that"])
    }

    @Test func listsATerminalsLatestMessages() {
        let pane = UUID(), other = UUID()
        func line(_ id: String, _ pane: UUID, _ verdict: String, _ rule: String? = nil) -> String {
            let rule = rule.map { #","rule":"\#($0)""# } ?? ""
            return #"{"id":"\#(id)","pane":"\#(pane.uuidString)","verdict":"\#(verdict)","original":"o","sent":"s"\#(rule)}"#
        }
        let log = [
            line("1", pane, "clean"), line("2", other, "clean"), line("3", pane, "rewritten"),
            line("4", pane, "skipped", "origin"), line("5", pane, "skipped", "short"), line("6", pane, "skipped", "slash"),
        ].joined(separator: "\n")
        #expect(Sharpener.recent(pane: pane, in: log).map(\.id) == ["5", "3", "1"])
        #expect(Sharpener.recent(pane: pane, in: log, limit: 2).map(\.id) == ["5", "3"])
    }

    @MainActor @Test func aRewriteOrAClearEndsTheReading() {
        let sharpens = PaneSharpens(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let pane = UUID()
        sharpens.setPhase(.reading, on: pane)
        #expect(sharpens.phases[pane] == .reading)
        sharpens.show(entry(), on: pane)
        #expect(sharpens.phases[pane] == nil)
        sharpens.setPhase(.reading, on: pane)
        sharpens.clear(pane, .clean)
        #expect(sharpens.phases[pane] == .clean && sharpens.entries[pane] == nil)
    }

    @MainActor @Test func theStripShowsTheLatestRewriteUntilCleared() {
        let sharpens = PaneSharpens(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let pane = UUID()
        let entry = Sharpener.Entry(id: "bb", original: "a", sent: "b")
        sharpens.show(entry, on: pane)
        #expect(sharpens.entries[pane] == entry)
        sharpens.clear(pane)
        #expect(sharpens.entries[pane] == nil)
    }
}
#endif
