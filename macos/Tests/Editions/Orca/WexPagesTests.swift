#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct WexPagesTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("WexPagesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func aPageLinksToTheFilesBesideIt() {
        let html = #"<img src="shot.png"><video src='clips/a.mp4'></video><a href="https://x.com">x</a>"#
            + ##"<link href="/abs.css"><div style="background:url(bg%20one.jpg)"></div><a href="#top">t</a>"##
        #expect(WexPages.links(in: html) == ["shot.png", "clips/a.mp4", "bg one.jpg"])
    }

    @MainActor @Test func aPageOutlivesItsFileThroughWexsCopy() throws {
        let root = try folder()
        let pages = root.appendingPathComponent("scratch")
        try FileManager.default.createDirectory(at: pages.appendingPathComponent("clips"), withIntermediateDirectories: true)
        let page = pages.appendingPathComponent("drag.html")
        try #"<title>Drag</title><video src="clips/a.mp4"></video><img src="../secret.png">"#.write(to: page, atomically: true, encoding: .utf8)
        try Data("clip".utf8).write(to: pages.appendingPathComponent("clips/a.mp4"))
        try Data("no".utf8).write(to: root.appendingPathComponent("secret.png"))
        let list = root.appendingPathComponent("wex-pages.json")
        let pane = UUID()

        WexPages(url: list).add(page, pane: pane)
        try FileManager.default.removeItem(at: pages)

        let restarted = WexPages(url: list)
        let kept = try #require(restarted.pages(of: pane).first)
        #expect(kept.title == "Drag")
        #expect(kept.url.path != page.path)
        let copied = kept.url.deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: copied.appendingPathComponent("clips/a.mp4").path))
        #expect(!FileManager.default.fileExists(atPath: copied.deletingLastPathComponent().appendingPathComponent("secret.png").path))

        restarted.archive(page.path)
        #expect(restarted.pages(of: pane).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: copied.path))
        let shelved = try FileManager.default.contentsOfDirectory(
            at: restarted.archive.appendingPathComponent(pane.uuidString), includingPropertiesForKeys: nil)
        #expect(shelved.count == 1)
        #expect(FileManager.default.fileExists(atPath: shelved[0].appendingPathComponent("clips/a.mp4").path))
        try? FileManager.default.removeItem(at: root)
    }

    @Test func anyPageGoesStaleAfterAWeekUnopenedAndUnsent() {
        let now = Date()
        func page(_ title: String, _ kind: WexPages.Category?, fresh: Bool = false, starred: Bool? = nil, days: Double) -> WexPages.Page {
            WexPages.Page(path: "/p/\(title).html", title: title, fresh: fresh, made: now.addingTimeInterval(-days * 86400),
                          category: kind, starred: starred)
        }
        #expect(WexPages.use(page("Pop-up closes on one click", nil, days: 0), now: now) == .inUse)
        #expect(WexPages.use(page("Proof", .page, fresh: true, days: 30), now: now) == .inUse)
        #expect(WexPages.use(page("Proof", .page, starred: true, days: 30), now: now) == .inUse)
        #expect(WexPages.use(page("Options", .page, days: 6), now: now) == .inUse)
        #expect(WexPages.use(page("Options", .page, days: 8), now: now) == .stale)
        #expect(WexPages.use(page("Settings mockup", .uiDesign, days: 8), now: now) == .stale)
        #expect(WexPages.use(page("How it works", .explainer, days: 8), now: now) == .stale)
    }

    @MainActor @Test func cleanupArchivesOnlyATerminalsStalePages() throws {
        let root = try folder()
        let pane = UUID()
        let pages = WexPages(url: root.appendingPathComponent("wex-pages.json"))
        for name in ["Menu fixed", "Options"] {
            let page = root.appendingPathComponent("\(name).html")
            try "<title>\(name)</title>".write(to: page, atomically: true, encoding: .utf8)
            pages.add(page, pane: pane)
            pages.opened(page.path)
        }
        #expect(pages.cleanable(pane).isEmpty)
        #expect(pages.cleanable(pane, now: Date().addingTimeInterval(8 * 86400)).count == 2)
        pages.clean(pane)
        #expect(pages.pages(of: pane).count == 2)
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor @Test func aFeaturesEndDimsItsPagesAndThoseFromBeforeItWasNamedNotAnothersOrAStarredOne() throws {
        let root = try folder()
        let pane = UUID()
        let pages = WexPages(url: root.appendingPathComponent("wex-pages.json"))
        let sent: [(String, String?)] = [("Before", nil), ("Names", "Steady tab names"), ("Wake", "Wake trust"),
                                         ("Starred", "Steady tab names")]
        for (name, feature) in sent {
            let page = root.appendingPathComponent("\(name).html")
            try "<title>\(name)</title>".write(to: page, atomically: true, encoding: .utf8)
            pages.add(page, pane: pane, feature: feature)
            pages.opened(page.path)
        }
        let path = { (name: String) in root.appendingPathComponent("\(name).html").path }
        pages.toggleStar(path("Starred"))
        pages.finish("steady tab names", pane: pane)
        let stale = Set(pages.cleanable(pane).map(\.title))
        #expect(stale == ["Before", "Names"])
        // Sent again: it's in use again.
        pages.add(root.appendingPathComponent("Names.html"), pane: pane)
        pages.opened(path("Names"))
        #expect(Set(pages.cleanable(pane).map(\.title)) == ["Before"])
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor @Test func aStarredPageListsFirst() throws {
        let root = try folder()
        let pane = UUID()
        let pages = WexPages(url: root.appendingPathComponent("wex-pages.json"))
        for name in ["a", "b", "c"] {
            let page = root.appendingPathComponent("\(name).html")
            try "<title>\(name)</title>".write(to: page, atomically: true, encoding: .utf8)
            pages.add(page, pane: pane)
        }
        pages.toggleStar(root.appendingPathComponent("a.html").path)
        #expect(WexPages.ordered(pages.pages(of: pane)).map(\.title) == ["a", "c", "b"])
        let restarted = WexPages(url: root.appendingPathComponent("wex-pages.json"))
        #expect(restarted.page(root.appendingPathComponent("a.html").path)?.starred == true)
        restarted.toggleStar(root.appendingPathComponent("a.html").path)
        #expect(WexPages.ordered(restarted.pages(of: pane)).map(\.title) == ["c", "b", "a"])
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor @Test func aPageListedBeforeCopiesGetsOneAtLaunch() throws {
        let root = try folder()
        let page = root.appendingPathComponent("old.html")
        try "<title>Old</title>".write(to: page, atomically: true, encoding: .utf8)
        let pane = UUID()
        let list = root.appendingPathComponent("wex-pages.json")
        let saved = [pane.uuidString: [WexPages.Page(path: page.path, title: "Old", fresh: false, made: nil, copy: nil)]]
        try JSONEncoder().encode(saved).write(to: list)

        let copy = try #require(WexPages(url: list).pages(of: pane).first?.copy)
        #expect(FileManager.default.fileExists(atPath: copy))
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor @Test func aPageKeepsItsCategory() throws {
        let root = try folder()
        let pane = UUID()
        let pages = WexPages(url: root.appendingPathComponent("wex-pages.json"))
        for (name, category) in [("a", WexPages.Category.explainer), ("b", nil), ("c", .uiDesign)] {
            let page = root.appendingPathComponent("\(name).html")
            try "<title>Page \(name)</title>".write(to: page, atomically: true, encoding: .utf8)
            pages.add(page, category: category, pane: pane)
        }
        #expect(pages.pages(of: pane).map(\.group) == [.explainer, .page, .uiDesign])
        let restarted = WexPages(url: root.appendingPathComponent("wex-pages.json"))
        #expect(restarted.pages(of: pane).first?.category == .explainer)
        try? FileManager.default.removeItem(at: root)
    }

    @Test func aPageWithoutACategoryIsGuessedFromItsTitle() {
        #expect(WexPages.Category.guess("Side menu: wider, with option C") == .page)
        #expect(WexPages.Category.guess("Settings redesign: three drafts") == .uiDesign)
        #expect(WexPages.Category.guess("VFX design: icon exit") == .vfxDesign)
        #expect(WexPages.Category.guess("Wex launch video, first cut") == .page)
    }

    @Test func aRetiredKindLoadsAsAPage() throws {
        let kinds = try JSONDecoder().decode([WexPages.Category].self, from: Data(#"["Verify","UI design","Explainer","VFX design","Marketing"]"#.utf8))
        #expect(kinds == [.page, .uiDesign, .explainer, .vfxDesign, .page])
    }

    @MainActor @Test func anExplainerPageIsListedAsOne() throws {
        let root = try folder()
        let pane = UUID()
        let pages = WexPages(url: root.appendingPathComponent("wex-pages.json"))
        let page = root.appendingPathComponent("e.html")
        try #"<meta name="wex-template" content="explainer"><title>How it works</title>"#.write(to: page, atomically: true, encoding: .utf8)
        pages.add(page, pane: pane)
        #expect(pages.pages(of: pane).first?.group == .explainer)
        try? FileManager.default.removeItem(at: root)
    }
}
#endif
