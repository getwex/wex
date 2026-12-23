#if os(macOS)
import Foundation
import Testing
import WebKit
@testable import Lostty

struct OrcaVisualTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("orca-visual-\(UUID().uuidString)")

    private func page(_ name: String, bytes: Int = 20) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(repeating: 0x20, count: bytes).write(to: url)
        return url
    }

    @Test func onlyAnExistingHTMLFileOpens() throws {
        let html = try page("chart.html")
        #expect(OrcaVisual.page(html.path) == html.standardizedFileURL)
        #expect(OrcaVisual.page(try page("chart.HTM").path) != nil)
        #expect(OrcaVisual.page(try page("notes.md").path) == nil)
        #expect(OrcaVisual.page(folder.appendingPathComponent("missing.html").path) == nil)
        #expect(OrcaVisual.page("chart.html") == nil, "relative paths don't open")
        #expect(OrcaVisual.page(try page("huge.html", bytes: OrcaVisual.sizeLimit + 1).path) == nil)
    }

    @Test func aPageThatCannotOpenSaysWhy() throws {
        let huge = try page("huge.html", bytes: OrcaVisual.sizeLimit + 1)
        #expect(OrcaVisual.trouble(huge.path).title == "This page is too big to open")
        #expect(OrcaVisual.trouble(huge.path).detail.contains("up to 5 MB"))
        #expect(OrcaVisual.trouble(folder.appendingPathComponent("missing.html").path).title == "This page is gone")
        #expect(OrcaVisual.trouble(try page("notes.md").path).title == "Wex can't open this page")
    }

    @MainActor @Test func aPageTooBigShowsWhyInsteadOfNothingUntilItFits() async throws {
        let html = try page("chart.html", bytes: OrcaVisual.sizeLimit + 1)
        let view = OrcaVisualView(page: html)
        for _ in 0..<100 where !view.isOffline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(view.trouble != nil)
        _ = try page("chart.html")
        view.reload()
        #expect(view.trouble == nil)
    }

    @Test func aLinkOrAPageInTheHomeFolderDoesNotOpen() throws {
        let html = try page("chart.html")
        let link = folder.appendingPathComponent("link.html")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: html)
        #expect(OrcaVisual.page(link.path) == nil)
        #expect(OrcaVisual.page(html.path, home: folder.path) == nil)
    }

    @Test func savedPageInALinkedFolderCanNavigateToItselfAndSiblingFrames() throws {
        let html = try page("chart.html")
        let sibling = try page("frame.html")
        let alias = folder.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let saved = alias.appendingPathComponent("chart.html")
        #expect(OrcaVisual.page(saved.path) == html.resolvingSymlinksInPath().standardizedFileURL)
        #expect(OrcaVisual.allows(saved, page: saved))
        #expect(OrcaVisual.allows(html, page: saved))
        #expect(OrcaVisual.allows(sibling, page: saved, mainFrame: false))
        #expect(!OrcaVisual.allows(sibling, page: saved))
        #expect(!OrcaVisual.allows(folder.deletingLastPathComponent(), page: saved, mainFrame: false))
    }

    @Test func folderAliasesAndEscapingFramesAreChecked() throws {
        let html = try page("chart.html")
        let alias = folder.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        #expect(OrcaVisual.page(alias.appendingPathComponent("chart.html").path, home: folder.path) == nil)
        let outside = folder.appendingPathComponent("outside")
        try FileManager.default.createSymbolicLink(at: outside, withDestinationURL: folder.deletingLastPathComponent())
        #expect(!OrcaVisual.allows(outside, page: html, mainFrame: false))
    }

    @Test func thePageMayGoNowhereButItselfAndFramesItsFolder() {
        let page = URL(fileURLWithPath: "/tmp/v/chart.html")
        #expect(OrcaVisual.allows(URL(fileURLWithPath: "/tmp/v/chart.html"), page: page))
        #expect(OrcaVisual.allows(URL(string: "file:///tmp/v/chart.html#totals"), page: page))
        #expect(!OrcaVisual.allows(URL(fileURLWithPath: "/tmp/v/other.html"), page: page))
        #expect(!OrcaVisual.allows(URL(string: "https://example.com"), page: page))
        #expect(!OrcaVisual.allows(nil, page: page))
        // A frame in the page may show its folder's files, and nothing outside it.
        #expect(OrcaVisual.allows(URL(fileURLWithPath: "/tmp/v/v1.html"), page: page, mainFrame: false))
        #expect(OrcaVisual.allows(URL(fileURLWithPath: "/tmp/v/old/v1.html"), page: page, mainFrame: false))
        #expect(!OrcaVisual.allows(URL(fileURLWithPath: "/tmp/vx/v1.html"), page: page, mainFrame: false))
        #expect(!OrcaVisual.allows(URL(fileURLWithPath: "/tmp/v/../w/v1.html"), page: page, mainFrame: false))
        #expect(!OrcaVisual.allows(URL(string: "https://example.com"), page: page, mainFrame: false))
        // A frame may also show markup the page wrote into it; the page itself may not leave for it.
        #expect(OrcaVisual.allows(URL(string: "about:srcdoc"), page: page, mainFrame: false))
        #expect(OrcaVisual.allows(URL(string: "about:blank"), page: page, mainFrame: false))
        #expect(!OrcaVisual.allows(URL(string: "about:srcdoc"), page: page))
    }

    @Test func theBlockerStopsEverythingButFiles() throws {
        let rules = try #require(
            JSONSerialization.jsonObject(with: Data(OrcaVisual.rules.utf8)) as? [[String: [String: String]]])
        #expect(rules.count == 2)
        #expect(rules[0]["trigger"]?["url-filter"] == ".*" && rules[0]["action"]?["type"] == "block")
        #expect(rules[1]["trigger"]?["url-filter"] == "^file:" && rules[1]["action"]?["type"] == "ignore-previous-rules")
    }

    @MainActor
    @Test func thePageKeepsNothingAndHasNoBridgeToLostty() {
        let configuration = OrcaVisual.configuration()
        #expect(!configuration.websiteDataStore.isPersistent)
        #expect(!configuration.preferences.javaScriptCanOpenWindowsAutomatically)
        #expect(configuration.preferences.value(forKey: "peerConnectionEnabled") as? Bool == false, "WebRTC gets past the blocker")
        let view = OrcaVisualView(page: URL(fileURLWithPath: "/tmp/v/chart.html"))
        #expect(!view.isOffline, "nothing loads before the blocker is in")
        #expect(view.web.uiDelegate == nil)
        #expect(view.web.navigationDelegate === view)
    }
}

@MainActor
struct OrcaVisualTabsTests {
    private let a = URL(fileURLWithPath: "/tmp/v/a.html")
    private let b = URL(fileURLWithPath: "/tmp/v/b.html")

    @Test func aNewPageFromTheSameTerminalIsANewTabAndTheOldOneStays() {
        let tabs = OrcaVisualTabs(pages: [a], shown: a, pane: UUID())
        var changes = 0
        tabs.changed = { changes += 1 }
        tabs.show(b)
        #expect(tabs.pages.map(\.path) == [a.path, b.path])
        #expect(tabs.shown.path == b.path)
        tabs.show(a)
        #expect(tabs.pages.count == 2)
        #expect(tabs.shown.path == a.path)
        #expect(tabs.has(b) && !tabs.has(URL(fileURLWithPath: "/tmp/v/c.html")))
        #expect(changes == 2)
    }

    @Test func aCardSavedBeforeTabsStillOpens() throws {
        let old = #"{"visual":{"file":"/tmp/v/chart.html"}}"#
        let kind = try JSONDecoder().decode(OrcaCanvasItem.Kind.self, from: Data(old.utf8))
        #expect(kind == .visual(file: "/tmp/v/chart.html", tabs: nil, pane: nil))
    }
}

@MainActor
struct OrcaCanvasItemsTests {
    private let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("orca-canvas-\(UUID().uuidString)/canvas.json")

    @Test func cardsComeBackAsTheyWereWithTheirNotes() {
        let items = OrcaCanvasItems(file: file)
        let note = OrcaReviewNote(path: "a.swift", line: 4, text: "why?")
        let diff = OrcaCanvasItem(frame: CGRect(x: 10, y: 20, width: 800, height: 600), kind: .diff(folder: "/repo", notes: [note]))
        let visual = OrcaCanvasItem(frame: CGRect(x: 900, y: 20, width: 700, height: 500), kind: .visual(file: "/tmp/v/chart.html"))
        items.track(diff.id) { diff }
        items.track(visual.id) { visual }
        items.save()
        #expect(OrcaCanvasItems(file: file).saved() == [diff, visual])
        items.untrack(diff.id)
        items.save()
        #expect(OrcaCanvasItems(file: file).saved() == [visual])
    }

    @Test func aMissingOrBrokenFileIsNoCards() throws {
        #expect(OrcaCanvasItems(file: file).saved().isEmpty)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: file)
        #expect(OrcaCanvasItems(file: file).saved().isEmpty)
    }

    @Test func theEditionKeepsItsCardsInItsOwnFolder() {
        #expect(OrcaCanvasItems.shared.file.path.hasSuffix("Library/Application Support/Wex/editions/orca/canvas.json"))
    }
}

struct OrcaGuideTests {
    @Test func headingsParagraphsAndBulletsComeApart() {
        let blocks = OrcaGuideBlock.blocks(of: """
            # Lostty Beta · Orca

            This edition is Core
            plus Orca.

            ## What it adds

            **Agents hear what happened.** When a ticket
            moves, Lostty says so.

            - one
              carried on
            - two
            #notaheading
            """)
        #expect(blocks == [
            .heading(level: 1, text: "Lostty Beta · Orca"),
            .paragraph("This edition is Core plus Orca."),
            .heading(level: 2, text: "What it adds"),
            .paragraph("**Agents hear what happened.** When a ticket moves, Lostty says so."),
            .bullet("one carried on"),
            .bullet("two #notaheading"),
        ])
    }

    @Test func inlineMarkdownIsApplied() {
        let text = OrcaGuideBlock.inline("**Bold** and `code`")
        #expect(String(text.characters) == "Bold and code")
    }

    @MainActor
    @Test func onlyEditionsOtherThanCoreShowTheGuide() {
        let core = NSMenu(), orca = NSMenu()
        OrcaGuide.addItem(to: core, edition: .core)
        OrcaGuide.addItem(to: orca, edition: LosttyEdition(name: "orca"))
        #expect(core.items.isEmpty)
        #expect(orca.items.last?.title == "What This Edition Adds…")
    }

    @MainActor
    @Test func theGuideIsTheEditionsReadme() throws {
        let readme = try #require(OrcaGuide.readme)
        #expect(readme.hasPrefix("# Wex Beta · Orca"))
    }
}

struct OrcaReviewLaunchTests {
    @MainActor
    @Test func aNewClaudeReadsItsWholeFirstMessageFromItsFile() {
        #expect(OrcaLaunch.command(prompt: "/Users/me/Library/Application Support/x.md")
            == "claude \"$(cat '/Users/me/Library/Application Support/x.md')\"")
    }

    @MainActor
    @Test func aNewCardGoesToItsFolderWhicheverZoneItStartsIn() {
        #expect(OrcaLaunch.startLine("claude --resume abc", in: "/Users/me/my repo")
            == "cd '/Users/me/my repo' && claude --resume abc")
    }

    @MainActor
    @Test func theOwnerHearsHowASendWent() {
        #expect(OrcaDiffReview.status(.sent, to: "Ada") == "Sent to Ada.")
        #expect(OrcaDiffReview.status(.refused, to: "Ada").hasSuffix("Your notes are kept."))
        #expect(OrcaDiffReview.status(.requeued, to: "Ada").hasSuffix("Your notes are kept."))
    }
}
#endif
