#if os(macOS)
import AppKit
import Foundation
import JavaScriptCore
import Testing
import WebKit
@testable import Lostty

struct WexDesignNotesTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orca-visual-\(UUID().uuidString)")

    private func page(_ name: String, bytes: Int = 20) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(repeating: 0x20, count: bytes).write(to: url)
        return url
    }

    @MainActor private func readTrace(_ page: URL) throws -> [[String: Any]] {
        let data = try #require(BoundedFile.read(WexDesignNotes.traceFile(for: page), limit: WexDesignNotes.traceLimit))
        let text = try #require(String(data: data, encoding: .utf8))
        return try text.split(separator: "\n").map { line in
            let obj = try JSONSerialization.jsonObject(with: Data(line.utf8))
            return try #require(obj as? [String: Any])
        }
    }

    private func makePNG(width: Int, height: Int, gray: CGFloat, block: (CGRect, CGFloat)? = nil) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: gray, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        if let (rect, value) = block {
            NSColor(white: value, alpha: 1).setFill()
            rect.fill()
        }
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @MainActor @Test func notesIgnoreLinksAndInvalidCoordinates() throws {
        let html = try page("design.html")
        let other = try page("other.html")
        let link = WexDesignNotes.file(for: html)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        let notes = WexDesignNotes(page: html)
        notes.save(.init(x: 1e100, y: 1, w: 1, h: 1, text: "", keep: false))
        #expect(notes.notes.isEmpty)
        notes.save(.init(x: 0, y: 1, w: 1, h: 1, text: "", keep: false))
        #expect(try Data(contentsOf: other) == Data(repeating: 0x20, count: 20))
    }

    @MainActor @Test func oldNotesDecodeWithoutPathOrSnippet() throws {
        let legacy = #"[{"id":"11111111-1111-1111-1111-111111111111","x":1,"y":2,"w":30,"h":40,"text":"hi","keep":true}]"#
        let decoded = try JSONDecoder().decode([WexDesignNotes.Note].self, from: Data(legacy.utf8))
        #expect(decoded.count == 1)
        #expect(decoded[0].path == nil)
        #expect(decoded[0].snippet == nil)
    }

    @MainActor @Test func snippetCutsLongAttributesTextAndTotalLength() {
        let longStyle = String(repeating: "a", count: 80)
        let longText = String(repeating: "word ", count: 30)
        let raw = "<div id=\"card\" style=\"\(longStyle)\">\n  <span>\(longText)</span>\n</div>"
        let cut = WexDesignNotes.snippet(from: raw)
        #expect(!cut.contains("\n"))
        #expect(cut.contains("id=\"card\""))
        #expect(cut.contains("style=\"" + String(repeating: "a", count: 40) + "…\""))
        #expect(cut.contains("…<"))
        #expect(!cut.contains(longStyle))

        let huge = "<div>" + String(repeating: "<span>item</span>", count: 80) + "</div>"
        let capped = WexDesignNotes.snippet(from: huge, limit: 600)
        #expect(capped.count <= 600)
        #expect(capped.hasSuffix("…"))
    }

    @MainActor @Test func reshootNamesElementPathSnippetAndRequestsReceipt() {
        let note = WexDesignNotes.Note(
            x: 10, y: 20, w: 300, h: 40, text: "Keep this exactly as it is", keep: true,
            seen: "api-refactor\n  main · 2 changes", place: "Gemini r1 · Appearance",
            path: "div#live-card", snippet: "<div id=\"live-card\" class=\"wex-mini-card\">api-refactor</div>"
        )
        let pageURL = URL(fileURLWithPath: "/d/p.html")
        let text = WexDesignNotes.message(page: pageURL, notes: [note],
                                          file: URL(fileURLWithPath: "/d/p.notes.json"))
        #expect(!text.contains("\n"))
        #expect(text.contains("keep #1 (id \(note.id.uuidString), box at 10,20, 300×40 px, on \"Gemini r1 · Appearance\""))
        #expect(text.contains("element \"div#live-card\""))
        #expect(text.contains("html `<div id=\"live-card\" class=\"wex-mini-card\">api-refactor</div>`"))
        #expect(text.contains("showing \"api-refactor main · 2 changes\""))
        #expect(text.contains("/d/p.trace.jsonl"))
        #expect(text.contains("\"step\":\"understand\""))
        #expect(text.contains("\"step\":\"redraw\""))
        #expect(text.contains("\"who\":\"agent\""))

        let fresh = WexDesignNotes.message(page: pageURL, notes: [], file: nil)
        #expect(fresh.contains("No notes"))
        #expect(!fresh.contains("\"step\":\"understand\""))
    }

    @MainActor @Test func tweakTypesShortRequestAndClearsTheSentNotes() throws {
        let html = try page("tweak.html")
        let notes = WexDesignNotes(page: html)
        notes.save(.init(x: 10, y: 20, w: 300, h: 40, text: "Make the\ntitle bigger", keep: false,
                         seen: "Settings", place: "Gemini r1 › Appearance", path: "h1.title",
                         snippet: "<h1 class=\"title\">Settings</h1>"))
        notes.save(.init(x: 10, y: 80, w: 100, h: 30, text: "Leave as is", keep: true,
                         snippet: "<b>Save</b>"))
        var sent: String?
        notes.send = { text, _, _ in sent = text; return true }
        notes.tweak()

        let text = try #require(sent)
        #expect(!text.contains("\n"))
        #expect(text.hasPrefix("Tweak the UI design \(html.path) (its template: "))
        #expect(text.contains("\"Tweak\"): Make the title bigger, on \"Gemini r1 › Appearance\", element \"h1.title\"; "))
        #expect(text.contains("keep: Leave as is, html `<b>Save</b>`."))
        #expect(!text.contains("<h1"))
        #expect(!text.contains("trace"))

        #expect(notes.notes.isEmpty)
        #expect(WexDesignNotes(page: html).notes.isEmpty)
        let kept = folder.appendingPathComponent("tweak.notes.tweaked-1.json")
        let decoded = try JSONDecoder().decode([WexDesignNotes.Note].self, from: Data(contentsOf: kept))
        #expect(decoded.count == 2)
        #expect(try readTrace(html).filter { $0["step"] as? String == "tweak" }.count == 2)
    }

    @MainActor @Test func tweakSaysWhichDraftANoteGoesInto() {
        let page = URL(fileURLWithPath: "/d/p.html")
        let note = WexDesignNotes.Note(x: 0, y: 0, w: 20, h: 60, text: "Make the rail thinner", keep: false,
                                       place: "Gemini · Working · R5", path: "div#liveRail",
                                       draft: "astra", draftName: "Astra", from: "Gemini")
        let text = WexDesignNotes.tweakMessage(page: page, notes: [note])
        #expect(text.contains("Make the rail thinner, into draft \"Astra\", brought over from draft \"Gemini\", "
            + "on \"Gemini · Working · R5\", element \"div#liveRail\"."))
    }

    @MainActor @Test func tweakKeepsTheNotesWhenItsAgentCantStart() throws {
        let html = try page("gone.html")
        let notes = WexDesignNotes(page: html)
        notes.save(.init(x: 1, y: 2, w: 30, h: 40, text: "Bigger", keep: false))
        notes.send = { _, _, _ in false }
        notes.tweak()
        #expect(notes.notes.count == 1)
        #expect(WexDesignNotes(page: html).notes.count == 1)
    }

    @MainActor @Test func aTweakSaysItsChangesForTheProgressList() throws {
        let notes = WexDesignNotes(page: try page("queue.html"))
        var asked: [[WexPageAgent.Change]] = []
        notes.send = { _, changes, _ in asked.append(changes); return true }
        for text in ["Bigger", "Bluer"] {
            notes.save(.init(x: 1, y: 2, w: 30, h: 40, text: text, keep: false, draft: "gemini", draftName: "Gemini"))
            notes.tweak()
        }
        #expect(asked == [[.init(text: "Bigger", draft: "Gemini")], [.init(text: "Bluer", draft: "Gemini")]])
        #expect(notes.notes.isEmpty)
    }

    @MainActor @Test func notesOfAFailedAskComeBackBeforeNewOnes() throws {
        let html = try page("failed.html")
        let notes = WexDesignNotes(page: html)
        var kept: URL?
        notes.send = { _, _, file in kept = file; return true }
        notes.save(.init(x: 1, y: 2, w: 30, h: 40, text: "First", keep: false))
        notes.tweak()
        notes.save(.init(x: 5, y: 6, w: 30, h: 40, text: "Second", keep: false))
        WexDesignNotes.giveBack(try #require(kept), to: html)
        #expect(WexDesignNotes(page: html).notes.map(\.text) == ["First", "Second"])
    }

    @MainActor @Test func buildWaitsForAnApprovalWhichIsKept() throws {
        let html = try page("approve.html")
        let notes = WexDesignNotes(page: html)
        var sent: [String] = []
        notes.sendToMaker = { sent.append($0); return "the terminal" }
        notes.evaluate = { _, then in then("astra") }
        notes.build()
        #expect(sent.isEmpty)
        #expect(!notes.canBuild)

        notes.approve()
        notes.approve()
        #expect(notes.approvals.count == 1)
        #expect(notes.canBuild)
        #expect(WexDesignNotes(page: html).canBuild)
        notes.build()
        #expect(sent.count == 1)
        #expect(sent.first?.hasPrefix("Build the UI design \(html.path): ") == true)
        #expect(sent.first?.contains("id astra") == true)

        #expect(notes.building == "astra")
        notes.cancelBuild()
        #expect(sent.count == 2)
        #expect(sent.last?.hasPrefix("Cancel the build of the UI design \(html.path), draft astra: ") == true)
        #expect(notes.building == nil)
        notes.cancelBuild()
        #expect(sent.count == 2)
        notes.build()
        notes.dismissSaid()
        #expect(notes.building == nil)
        sent.removeLast(2)

        for id in ["", "a\nrm x", "a; ls", "$(ls)", String(repeating: "a", count: 81)] {
            notes.evaluate = { _, then in then(id) }
            notes.build()
        }
        #expect(sent.count == 1)

        notes.unapprove()
        #expect(!notes.approved)
        #expect(!WexDesignNotes(page: html).canBuild)
        notes.build()
        #expect(sent.count == 1)
        notes.approve()
        #expect(WexDesignNotes(page: html).canBuild)
    }

    @MainActor @Test func aStateMarkedGoodIsKeptAndNamedToTheAgent() throws {
        let html = try page("good.html")
        let notes = WexDesignNotes(page: html)
        let id = "7c95e8429bb0dc2a41b0"
        notes.saveGood(Data(#"{"id":"\#(id)","html":"<p>as it was</p>"}"#.utf8))
        notes.saveGood(Data(#"{"id":"\#(id)","html":"<p>later</p>"}"#.utf8))
        notes.saveGood(Data(#"{"id":"../../7c95e8429bb0dc2a41","html":"x"}"#.utf8))
        let kept = WexDesignNotes.GoodDoc.file(id, for: html)
        #expect(kept.path.hasSuffix("/good.good/\(id).html"))
        #expect(try String(contentsOf: kept, encoding: .utf8) == "<p>as it was</p>")
        #expect(try FileManager.default.contentsOfDirectory(atPath: kept.deletingLastPathComponent().path).count == 1)

        let saved = #"{"copies":[],"names":{},"good":{"astra":{"filled":"\#(id)","a; ls":"\#(id)","empty":"../x"}}}"#
        notes.saveDrafts(Data(saved.utf8))
        #expect(notes.made.good == ["astra": ["filled": id, "a; ls": id]])
        let line = "The owner marked these states as looking good: filled in draft astra."
        #expect(WexDesignNotes.message(page: html, notes: [], file: nil, showing: "astra").contains(line))

        var sent = ""
        notes.send = { text, _, _ in sent = text; return true }
        notes.save(.init(x: 1, y: 2, w: 30, h: 40, text: "Bigger", keep: false))
        notes.tweak()
        #expect(sent.contains(line))

        notes.sendToMaker = { sent = $0; return "it" }
        notes.evaluate = { _, then in then("astra") }
        notes.approve()
        notes.build()
        #expect(sent.contains("filled from \(kept.path)."))
        #expect(!sent.contains("; ls"))
    }

    /// A page may fill its folder of copies only so far.
    @MainActor @Test func aPageKeepsOnlySoManyCopies() throws {
        let html = try page("many.html")
        let notes = WexDesignNotes(page: html)
        let ids = (0..<(WexDesignNotes.GoodDoc.countLimit + 1)).map { String(format: "%020x", $0) }
        for id in ids { notes.saveGood(Data(#"{"id":"\#(id)","html":"x"}"#.utf8)) }
        let folder = WexDesignNotes.GoodDoc.file(ids[0], for: html).deletingLastPathComponent()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == WexDesignNotes.GoodDoc.countLimit)
    }

    /// A Build might be typed into a shell: a file's name in it must stay a name.
    @MainActor @Test func pathsInTypedMessagesAreQuoted() throws {
        let odd = folder.appendingPathComponent("a$(touch x);b.html")
        let build = WexDesignNotes.buildMessage(page: odd, draft: "astra", good: ["filled": "7c95e8429bb0dc2a41b0"])
        let cancel = WexDesignNotes.cancelMessage(page: odd, draft: "astra")
        for text in [build, cancel] { #expect(text.contains("'" + odd.path + "'")) }
        #expect(build.contains("'" + WexDesignNotes.GoodDoc.file("7c95e8429bb0dc2a41b0", for: odd).path + "'"))
    }

    @MainActor @Test func warpedNoteSaysWhereItCameFrom() {
        #expect(WexDesignNotes.warped("keep this UI here.", keep: true, from: "Astra 6.3") == "Keep this UI here, from Astra 6.3")
        #expect(WexDesignNotes.warped("  ", keep: true, from: "Astra") == "Keep this exactly as it is on Astra")
        #expect(WexDesignNotes.warped("", keep: false, from: "Neon") == "Bring this over from Neon, and rework it, your call how")
    }

    @MainActor @Test func madeDraftsDropBadEntriesAndReachReshoot() throws {
        let raw = #"{"copies":[{"id":"claude-copy","label":"Claude Copy","of":"claude"},{"id":"","label":"x","of":"y"}],"names":{"neon":"Neon v2","":"nope"}}"#
        let made = try #require(WexDesignNotes.MadeDrafts.parse(Data(raw.utf8)))
        #expect(made.copies == [.init(id: "claude-copy", label: "Claude Copy", of: "claude")])
        #expect(made.names == ["neon": "Neon v2"])
        #expect(WexDesignNotes.MadeDrafts.parse(Data(repeating: 0x20, count: 70 * 1024)) == nil)
        let picked = try #require(WexDesignNotes.MadeDrafts.parse(Data(#"{"copies":[],"names":{},"defaultDraft":"neon"}"#.utf8)))
        #expect(picked.defaultDraft == "neon")
        #expect(!picked.isEmpty)
        #expect(WexDesignNotes.MadeDrafts.parse(Data(#"{"copies":[],"names":{},"defaultDraft":""}"#.utf8))?.defaultDraft == nil)

        let html = try page("drafts.html")
        try JSONEncoder().encode(made).write(to: WexDesignNotes.draftsFile(for: html))
        let note = WexDesignNotes.Note(x: 1, y: 2, w: 30, h: 40, text: "Keep this UI here, from Astra", keep: true,
                                       draft: "claude-copy", draftName: "Claude Copy", from: "Astra")
        let text = WexDesignNotes.message(page: html, notes: [note], file: html.deletingPathExtension().appendingPathExtension("notes.json"))
        #expect(text.contains("\"Claude Copy\" (id claude-copy) is a new alternative, a copy of id claude"))
        #expect(text.contains("id neon is now called \"Neon v2\""))
        #expect(text.contains("into draft \"Claude Copy\" (id claude-copy), brought over from draft \"Astra\""))
        #expect(text.contains("Keep this UI here, from Astra"))
        let update = WexDesignNotes.Note(x: 1, y: 2, w: 30, h: 40, text: "bigger", keep: false)
        #expect(WexDesignNotes.message(page: html, notes: [update], file: html).contains("update #1"))
    }

    @MainActor @Test func markShowsOnlyOnTheStateAndRoundItWasDrawnOn() throws {
        let js = try #require(JSContext())
        js.evaluateScript("var window=this;" + WexDesignNotes.samePlace)
        let check = try #require(js.objectForKeyedSubscript("__wexSamePlace"))
        let drawn = "A Gemini Proposed · Working · R5 › Gemini r5 · Prompt"
        func shows(_ now: String) -> Bool { check.call(withArguments: [drawn, now]).toBool() }
        #expect(shows("A Gemini Proposed · Working · R5 › Gemini r5 · Prompt"))
        #expect(shows("a  gemini proposed · working · r5 › Gemini r5 · Prompt · Dark"))
        #expect(!shows("A Gemini Proposed · Rich reply · R5 › Gemini r5 · Prompt"))
        #expect(!shows("A Gemini Proposed · Working · R4 › Gemini r4 · Prompt"))
        #expect(!shows("A Gemini Proposed · Working · R5"))
        #expect(!shows("B Codex Proposed · Working · R5 › Codex r5 · Prompt"))
    }

    @MainActor @Test func aNoteRemembersWhereTheDesignWas() throws {
        let html = try page("follow.html")
        let old = #"[{"id":"\#(UUID().uuidString)","x":1,"y":2,"w":30,"h":40,"text":"Old","keep":true}]"#
        try Data(old.utf8).write(to: WexDesignNotes.file(for: html))
        let notes = WexDesignNotes(page: html)
        #expect(notes.notes.map(\.text) == ["Old"])
        #expect(notes.notes.first?.at == nil)
        notes.save(.init(x: 5, y: 6, w: 30, h: 40, at: [100, 200, 480], text: "New", keep: true))
        #expect(WexDesignNotes(page: html).notes.last?.at == [100, 200, 480])
        #expect(notes.script.contains(#""at":[100,200,480]"#))
    }

    @MainActor @Test func compareImagesDetectsSameNoiseResizeAndChange() throws {
        let base = try makePNG(width: 200, height: 80, gray: 0.15)
        let identical = try makePNG(width: 200, height: 80, gray: 0.15)
        let tinyNoise = try makePNG(width: 200, height: 80, gray: 0.158)
        let changed = try makePNG(width: 200, height: 80, gray: 0.15, block: (CGRect(x: 20, y: 10, width: 120, height: 60), 0.9))
        let resized = try makePNG(width: 200, height: 120, gray: 0.15)

        let cmpSame = try #require(WexDesignNotes.compareImages(base, identical))
        #expect(cmpSame.same)
        #expect(cmpSame.diff == 0)

        let cmpNoise = try #require(WexDesignNotes.compareImages(base, tinyNoise))
        #expect(cmpNoise.same)
        #expect(cmpNoise.diff < WexDesignNotes.diffThreshold)

        let cmpChanged = try #require(WexDesignNotes.compareImages(base, changed))
        #expect(!cmpChanged.same)
        #expect(cmpChanged.diff >= WexDesignNotes.diffThreshold)

        let cmpResized = try #require(WexDesignNotes.compareImages(base, resized))
        #expect(!cmpResized.same)
        #expect(cmpResized.sizeDiff > WexDesignNotes.sizeDiffThreshold)
    }

    @MainActor @Test func traceWritesDrawReadSaveCropAndSend() throws {
        let html = try page("index.html")
        let notes = WexDesignNotes(page: html)
        let pngBytes = try makePNG(width: 120, height: 40, gray: 0.2)
        var capturedRect: NSRect?
        notes.snapshot = { rect, done in
            capturedRect = rect
            done(pngBytes)
        }

        let note = WexDesignNotes.Note(
            x: 463, y: 391, w: 451, h: 80, text: "Keep this card", keep: true,
            seen: "api-refactor Claude · Working", place: "Gemini r1 › Appearance",
            path: "div#live-card", snippet: "<div id=\"live-card\">api-refactor</div>"
        )
        notes.pendingPick = WexDesignNotes.Pick(
            noteID: note.id,
            viewBox: .init(x: 463, y: 191, w: 451, h: 80),
            pageBox: .init(x: 463, y: 391, w: 451, h: 80),
            viewportBox: .init(x: 463, y: 191, w: 451, h: 80),
            zoom: 1.0, scrollX: 0, scrollY: 200,
            tag: "div", classes: ["wex-mini-card", "anim-smoke"], path: "div#live-card",
            snippet: "<div id=\"live-card\">api-refactor</div>",
            elementRect: .init(x: 424, y: 189, w: 448, h: 79),
            elementViewRect: NSRect(x: 424, y: 189, width: 448, height: 79),
            seen: "api-refactor Claude · Working", place: "Gemini r1 › Appearance"
        )
        notes.save(note)

        #expect(capturedRect == NSRect(x: 424, y: 189, width: 448, height: 79))
        let cropURL = WexDesignNotes.cropFile(for: html, note: note.id)
        #expect(try Data(contentsOf: cropURL) == pngBytes)

        var sentMessage: String?
        notes.send = { text, _, _ in
            sentMessage = text
            return true
        }
        notes.reshoot()

        let entries = try readTrace(html)
        #expect(entries.count == 4)
        #expect(entries.map { $0["step"] as? String } == ["draw", "read", "save", "send"])
        for entry in entries {
            #expect(entry["who"] as? String == "code")
            #expect(entry["note"] as? String == note.id.uuidString)
            #expect((entry["at"] as? String)?.isEmpty == false)
        }

        let drawIn = try #require(entries[0]["in"] as? [String: Any])
        let drawOut = try #require(entries[0]["out"] as? [String: Any])
        #expect(drawIn["zoom"] as? Double == 1.0)
        #expect((drawIn["viewBox"] as? [String: Any])?["w"] as? Double == 451)
        #expect((drawOut["pageBox"] as? [String: Any])?["y"] as? Double == 391)

        let readOut = try #require(entries[1]["out"] as? [String: Any])
        #expect(readOut["tag"] as? String == "div")
        #expect(readOut["classes"] as? [String] == ["wex-mini-card", "anim-smoke"])
        #expect(readOut["path"] as? String == "div#live-card")
        #expect(readOut["snippet"] as? String == "<div id=\"live-card\">api-refactor</div>")
        #expect((readOut["rect"] as? [String: Any])?["w"] as? Double == 448)
        #expect(readOut["seen"] as? String == "api-refactor Claude · Working")
        #expect(readOut["place"] as? String == "Gemini r1 › Appearance")
        #expect(readOut["crop"] as? String == "index.trace/\(note.id.uuidString)-drawn.png")

        let saveIn = try #require(entries[2]["in"] as? [String: Any])
        #expect(saveIn["keep"] as? Bool == true)
        #expect(saveIn["text"] as? String == "Keep this card")

        let sendOut = try #require(entries[3]["out"] as? [String: Any])
        #expect(sendOut["terminal"] as? String == "page agent")
        #expect(sendOut["message"] as? String == sentMessage)
    }

    @MainActor @Test func verifyChecksSentBatchOnceWritesVerifyAndReceipts() async throws {
        let html = try page("verify.html")
        let notes = WexDesignNotes(page: html)
        let keepPNG = try makePNG(width: 120, height: 40, gray: 0.2)
        let changeOldPNG = try makePNG(width: 120, height: 40, gray: 0.2)
        let changeNewPNG = try makePNG(width: 120, height: 40, gray: 0.85)

        let keepNote = WexDesignNotes.Note(
            x: 10, y: 20, w: 120, h: 40, text: "Keep", keep: true,
            seen: "api-refactor", place: "Gemini r1 › Appearance", path: "div#keep"
        )
        let changeNote = WexDesignNotes.Note(
            x: 10, y: 80, w: 120, h: 40, text: "Make brighter", keep: false,
            seen: "accent swatch", place: "Gemini r1 › Appearance", path: "div#change"
        )

        var snapQueue = [keepPNG, changeOldPNG]
        notes.snapshot = { _, done in done(snapQueue.isEmpty ? nil : snapQueue.removeFirst()) }
        for n in [keepNote, changeNote] {
            notes.pendingPick = WexDesignNotes.Pick(
                noteID: n.id,
                viewBox: .init(x: n.x, y: n.y, w: n.w, h: n.h),
                pageBox: .init(x: n.x, y: n.y, w: n.w, h: n.h),
                viewportBox: .init(x: n.x, y: n.y, w: n.w, h: n.h),
                zoom: 1, scrollX: 0, scrollY: 0, tag: "div", classes: [], path: n.path ?? "", snippet: "<div></div>",
                elementRect: .init(x: n.x, y: n.y, w: n.w, h: n.h),
                elementViewRect: NSRect(x: n.x, y: n.y, width: n.w, height: n.h),
                seen: n.seen ?? "", place: n.place
            )
            notes.save(n)
        }
        notes.send = { _, _, _ in true }
        notes.reshoot()

        // Before the page changes, verifyPending skips.
        await notes.verifyPending()
        let beforeReload = try readTrace(html).filter { $0["step"] as? String == "verify" }
        #expect(beforeReload.isEmpty)

        // Simulate agent receipts (keepNote has both; changeNote is missing redraw) and a new round file.
        let receipts = [
            #"{"step":"understand","who":"agent","note":"\#(keepNote.id.uuidString)","out":"div#keep, leaving as is"}"#,
            #"{"step":"redraw","who":"agent","note":"\#(keepNote.id.uuidString)","out":"designs/gemini-r2.html"}"#,
            #"{"step":"understand","who":"agent","note":"\#(changeNote.id.uuidString)","out":"div#change, brightening"}"#
        ].joined(separator: "\n") + "\n"
        let fh = try FileHandle(forWritingTo: WexDesignNotes.traceFile(for: html))
        try fh.seekToEnd()
        try fh.write(contentsOf: Data(receipts.utf8))
        try fh.close()
        try Data("<html>round 2</html>".utf8).write(to: html)

        notes.viewWidth = { 1000 }
        notes.evaluate = { js, done in
            if js.contains("div#keep") {
                done(#"{"innerWidth":1000,"rect":[10,20,120,40],"matchedBy":"path"}"#)
            } else {
                done(#"{"innerWidth":1000,"rect":[10,80,120,40],"matchedBy":"words"}"#)
            }
        }
        snapQueue = [keepPNG, changeNewPNG]
        await notes.verifyPending()

        #expect(FileManager.default.fileExists(atPath: WexDesignNotes.cropFile(for: html, note: keepNote.id, suffix: "redrawn").path))
        #expect(FileManager.default.fileExists(atPath: WexDesignNotes.cropFile(for: html, note: changeNote.id, suffix: "redrawn").path))

        let entries = try readTrace(html)
        let verifyLines = entries.filter { $0["step"] as? String == "verify" }
        let receiptLines = entries.filter { $0["step"] as? String == "receipt" }
        #expect(verifyLines.count == 2)
        #expect((verifyLines[0]["out"] as? [String: Any])?["same"] as? Bool == true)
        #expect((verifyLines[0]["in"] as? [String: Any])?["expected"] as? String == "same")
        #expect((verifyLines[1]["out"] as? [String: Any])?["same"] as? Bool == false)
        #expect((verifyLines[1]["in"] as? [String: Any])?["expected"] as? String == "changed")

        #expect(receiptLines.count == 1)
        #expect(receiptLines[0]["note"] as? String == changeNote.id.uuidString)
        #expect(receiptLines[0]["out"] as? String == "missing redraw")

        #expect(notes.said == "Checked: 1 kept part the same · 1 mark not acknowledged")
        #expect(notes.saidSticky)
        notes.dismissSaid()
        #expect(notes.said == nil)
        #expect(!notes.saidSticky)

        // Running again does not re-verify the same sent batch.
        await notes.verifyPending()
        #expect(try readTrace(html).count == entries.count)
    }

    @MainActor @Test func verifyFlagsChangedKeepPartAndMissingReceipts() async throws {
        let html = try page("flagged.html")
        let notes = WexDesignNotes(page: html)
        let oldPNG = try makePNG(width: 120, height: 40, gray: 0.2)
        let newPNG = try makePNG(width: 120, height: 40, gray: 0.85)
        let keepNote = WexDesignNotes.Note(x: 10, y: 20, w: 120, h: 40, text: "Keep", keep: true, path: "div#keep")

        notes.snapshot = { _, done in done(oldPNG) }
        notes.pendingPick = WexDesignNotes.Pick(
            noteID: keepNote.id,
            viewBox: .init(x: 10, y: 20, w: 120, h: 40),
            pageBox: .init(x: 10, y: 20, w: 120, h: 40),
            viewportBox: .init(x: 10, y: 20, w: 120, h: 40),
            zoom: 1, scrollX: 0, scrollY: 0, tag: "div", classes: [], path: "div#keep", snippet: "<div id=\"keep\"></div>",
            elementRect: .init(x: 10, y: 20, w: 120, h: 40),
            elementViewRect: NSRect(x: 10, y: 20, width: 120, height: 40),
            seen: "", place: nil
        )
        notes.save(keepNote)
        notes.send = { _, _, _ in true }
        notes.reshoot()

        try Data("<html>round 2</html>".utf8).write(to: html)
        notes.viewWidth = { 1000 }
        notes.evaluate = { _, done in done(#"{"innerWidth":1000,"rect":[10,20,120,40],"matchedBy":"path"}"#) }
        notes.snapshot = { _, done in done(newPNG) }

        await notes.verifyPending()

        let receiptOuts = try readTrace(html)
            .filter { $0["step"] as? String == "receipt" }
            .compactMap { $0["out"] as? String }
        #expect(receiptOuts == ["missing understand", "missing redraw"])
        #expect(notes.said == "1 kept part changed · 1 mark not acknowledged")
    }

    @MainActor @Test func traceAndCropDoNotFollowSymlinks() throws {
        let html = try page("linked.html")
        let targetTrace = try page("target-trace.txt")
        let targetDir = folder.appendingPathComponent("target-dir")
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        try FileManager.default.createSymbolicLink(at: WexDesignNotes.traceFile(for: html), withDestinationURL: targetTrace)
        try FileManager.default.createSymbolicLink(at: WexDesignNotes.traceFolder(for: html), withDestinationURL: targetDir)

        let notes = WexDesignNotes(page: html)
        notes.snapshot = { _, done in done(Data([1, 2, 3, 4])) }
        let note = WexDesignNotes.Note(x: 1, y: 2, w: 30, h: 40, text: "Test", keep: false)
        notes.pendingPick = WexDesignNotes.Pick(
            noteID: note.id,
            viewBox: .init(x: 1, y: 2, w: 30, h: 40),
            pageBox: .init(x: 1, y: 2, w: 30, h: 40),
            viewportBox: .init(x: 1, y: 2, w: 30, h: 40),
            zoom: 1, scrollX: 0, scrollY: 0,
            tag: "div", classes: [], path: "div", snippet: "<div></div>",
            elementRect: .init(x: 1, y: 2, w: 30, h: 40),
            elementViewRect: NSRect(x: 1, y: 2, width: 30, height: 40),
            seen: "", place: nil
        )
        notes.save(note)

        #expect(try Data(contentsOf: targetTrace) == Data(repeating: 0x20, count: 20))
        #expect(try FileManager.default.contentsOfDirectory(atPath: targetDir.path).isEmpty)
    }
}
#endif
