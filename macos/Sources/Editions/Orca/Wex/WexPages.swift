import AppKit
import Combine
import CryptoKit
import SwiftUI

/// The pages each terminal showed with `wex +visual`, listed under its row in the side menu, in
/// the order they came. Kept in `editions/orca/wex-pages.json`. Agents write pages in folders the
/// Mac empties (a scratchpad in /tmp), so Wex keeps a copy of each, with the files it links to, in
/// `editions/orca/pages`: a page lasts while its file or its copy does. Wex deletes no copy: one
/// taken off the list, or replaced, moves to `editions/orca/pages-archived`.
@MainActor
final class WexPages: ObservableObject {
    struct Page: Codable, Equatable, Identifiable {
        let path: String
        var title: String
        /// Not opened since it came or last changed: a dot on its row.
        var fresh: Bool
        /// When it was first listed; nil for a page listed before this was kept.
        var made: Date?
        /// Wex's copy, as it was last shown.
        var copy: String?
        /// What kind of page it is, as `wex +visual --category` said; nil before it was kept.
        var category: Category?
        /// Starred: at the top of its terminal's list, with a star.
        var starred: Bool?
        /// When you last opened it, and when its agent last sent it again.
        var seen: Date?
        var updated: Date?
        /// The feature its terminal worked on when it was sent (`wex +ticket working`).
        var feature: String?
        /// That feature ended (`wex +feature done`): the page dims, as a stale one does.
        var finished: Bool?
        var id: String { path }
        /// When it last came in: first listed, or sent again since.
        var changed: Date? { [made, updated].compactMap { $0 }.max() }
        /// Its group in the side menu: the category it was given, else a guess from its title.
        var group: Category { category ?? Category.guess(title) }
        /// The page itself while it's there, the freshest; else Wex's copy.
        var url: URL {
            if let copy, !FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: copy) }
            return URL(fileURLWithPath: path)
        }
        var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    }

    /// What kind of page it is: its icon's color in the side menu, and the label shown on hover. A kind
    /// is one the owner made a template for; every other page is a Page.
    enum Category: String, Codable, CaseIterable {
        case uiDesign = "UI design", explainer = "Explainer", vfxDesign = "VFX design", page = "Page"

        /// A kind that's gone (Brainstorm, Verify, …) loads as a Page.
        init(from decoder: Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .page
        }

        var color: Color {
            switch self {
            case .uiDesign: Color(losttyHex: 0xE5609B)
            case .explainer: Color(losttyHex: 0xF08A3C)
            case .vfxDesign: Color(losttyHex: 0x35B8C4)
            case .page: Color(losttyHex: 0x8A8394)
            }
        }

        /// A page listed without one, by its title's words.
        static func guess(_ title: String) -> Category {
            let words = title.lowercased()
            if words.contains("vfx") { return .vfxDesign }
            return ["redesign", "mockup", "ui design", "screen design"].contains(where: words.contains) ? .uiDesign : .page
        }
    }

    static let shared = WexPages(url: OrcaData.folder.appendingPathComponent("wex-pages.json"))

    @Published private(set) var byPane: [UUID: [Page]] = [:]
    /// When each page last came from `wex +visual` this launch: its row flashes then.
    @Published private(set) var arrived: [String: Date] = [:]
    private let url: URL
    /// Where the copies go: a folder per page, under its terminal's.
    private let store: URL
    /// Where copies go when they leave the list or are replaced, never deleted.
    let archive: URL

    init(url: URL, store: URL? = nil) {
        self.url = url
        self.store = store ?? url.deletingLastPathComponent().appendingPathComponent("pages")
        archive = self.store.deletingLastPathComponent().appendingPathComponent(self.store.lastPathComponent + "-archived")
        guard let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode([String: [Page]].self, from: data) else { return }
        for (key, pages) in saved {
            guard let pane = UUID(uuidString: key) else { continue }
            let kept = pages.filter(\.exists)
            if !kept.isEmpty { byPane[pane] = kept }
        }
        // Pages listed before Wex kept copies: copied once, while their files are still there.
        var copied = false
        for (pane, pages) in byPane {
            for (index, page) in pages.enumerated() where page.copy == nil {
                byPane[pane]?[index].copy = keep(page.url, pane: pane)
                copied = true
            }
        }
        if copied { save() }
    }

    func pages(of pane: UUID) -> [Page] { byPane[pane] ?? [] }

    /// The terminal a page is listed under.
    func pane(of path: String) -> UUID? { byPane.first { $0.value.contains { $0.path == path } }?.key }

    /// Whether a page is still in use, or cleanup would archive it.
    enum Use { case inUse, stale }

    /// Starred and unopened pages are in use. Any other page, whatever its kind, goes stale after a
    /// week with nobody opening it or sending it again.
    nonisolated static func use(_ page: Page, now: Date) -> Use {
        if page.starred == true || page.fresh { return .inUse }
        if page.finished == true { return .stale }
        guard let last = [page.made, page.updated, page.seen].compactMap({ $0 }).max() else { return .inUse }
        return now.timeIntervalSince(last) > 7 * 86400 ? .stale : .inUse
    }

    /// `pane`'s feature `feature` ended: its pages, and those sent before it
    /// named any feature, dim. Starred ones stay.
    func finish(_ feature: String, pane: UUID) {
        guard var pages = byPane[pane] else { return }
        for index in pages.indices where pages[index].feature.map({ $0.caseInsensitiveCompare(feature) == .orderedSame }) ?? true {
            pages[index].finished = true
        }
        byPane[pane] = pages
        save()
    }

    /// The pages cleanup would archive from `pane`'s list.
    func cleanable(_ pane: UUID, now: Date = Date()) -> [Page] {
        pages(of: pane).filter { Self.use($0, now: now) != .inUse }
    }

    /// Archives `pane`'s done and stale pages.
    func clean(_ pane: UUID) {
        for page in cleanable(pane) { drop(page.path, from: pane) }
        save()
    }

    /// How many pages cleanup would archive, every terminal's.
    var cleanableCount: Int { byPane.keys.reduce(0) { $0 + cleanable($1).count } }

    /// Archives every terminal's done and stale pages: how many went.
    @discardableResult func cleanAll() -> Int {
        var count = 0
        for pane in Array(byPane.keys) {
            for page in cleanable(pane) {
                drop(page.path, from: pane)
                count += 1
            }
        }
        if count > 0 { save() }
        return count
    }

    /// A terminal's pages as its list shows them: starred first, then the rest, each by when it was last
    /// made or sent again, newest first; a page sent again moves to the top. Among pages with no date,
    /// the last listed first.
    static func ordered(_ pages: [Page]) -> [Page] {
        let newest = pages.enumerated().sorted { left, right in
            let (a, b) = (left.element.changed ?? .distantPast, right.element.changed ?? .distantPast)
            return a != b ? a > b : left.offset > right.offset
        }.map(\.element)
        return newest.filter { $0.starred == true } + newest.filter { $0.starred != true }
    }

    func page(_ path: String) -> Page? {
        byPane.values.lazy.compactMap { $0.first { $0.path == path } }.first
    }

    func toggleStar(_ path: String) {
        for (pane, pages) in byPane {
            guard let index = pages.firstIndex(where: { $0.path == path }) else { continue }
            byPane[pane]?[index].starred = pages[index].starred == true ? nil : true
        }
        save()
    }

    /// `wex +visual` from `pane`: the page listed under it (only there), fresh, its title read again,
    /// with the `feature` its terminal works on.
    func add(_ page: URL, category: Category? = nil, pane: UUID, feature: String? = nil) {
        // An explainer says so in its page; with no kind given, it's listed as one.
        let category = category ?? (WexPageAsk.isExplainer(page) ? .explainer : nil)
        let title = Self.title(of: page)
        for key in Array(byPane.keys) where key != pane { drop(page.path, from: key) }
        var pages = byPane[pane] ?? []
        let copy = keep(page, pane: pane)
        if let index = pages.firstIndex(where: { $0.path == page.path }) {
            pages[index].title = title
            pages[index].fresh = true
            pages[index].updated = Date()
            pages[index].copy = copy ?? pages[index].copy
            pages[index].category = category ?? pages[index].category
            pages[index].feature = pages[index].feature ?? feature
            pages[index].finished = nil
        } else {
            pages.append(Page(path: page.path, title: title, fresh: true, made: Date(), copy: copy, category: category,
                              feature: feature))
        }
        byPane[pane] = pages
        arrived[page.path] = Date()
        save()
    }

    /// Its page agent built it again: new in its list, and Wex's copy with it.
    func rebuilt(_ page: URL) {
        guard let pane = pane(of: page.path) else { return }
        add(page, pane: pane)
    }

    /// How long an unopened page stays shown under its terminal after it comes in, even while the
    /// terminal's pages are folded away.
    static let newFor: TimeInterval = 30 * 60

    /// The page came in, or came in again, within `newFor`, and hasn't been opened since.
    static func isNew(_ page: Page, now: Date) -> Bool {
        guard page.fresh, let at = page.changed else { return false }
        return now.timeIntervalSince(at) < newFor
    }

    func opened(_ path: String) {
        for (pane, pages) in byPane {
            guard let index = pages.firstIndex(where: { $0.path == path }) else { continue }
            byPane[pane]?[index].fresh = false
            byPane[pane]?[index].seen = Date()
        }
        save()
    }

    /// Off the list for good: Wex's copy moves to the archive; the page's own file stays where it is.
    func archive(_ path: String) {
        for pane in Array(byPane.keys) { drop(path, from: pane) }
        save()
    }

    /// Off one terminal's list for good, Wex's copy deleted, not archived: for a page made by mistake.
    func remove(_ path: String, from pane: UUID) {
        guard let pages = byPane[pane], pages.contains(where: { $0.path == path }) else { return }
        for page in pages where page.path == path {
            if let copy = page.copy { try? FileManager.default.removeItem(at: URL(fileURLWithPath: copy).deletingLastPathComponent()) }
        }
        byPane[pane]?.removeAll { $0.path == path }
        if byPane[pane]?.isEmpty == true { byPane[pane] = nil }
        save()
    }

    private func drop(_ path: String, from pane: UUID) {
        for page in byPane[pane] ?? [] where page.path == path {
            if let copy = page.copy { shelve(URL(fileURLWithPath: copy).deletingLastPathComponent()) }
        }
        byPane[pane]?.removeAll { $0.path == path }
        if byPane[pane]?.isEmpty == true { byPane[pane] = nil }
    }

    private func save() {
        let saved = Dictionary(uniqueKeysWithValues: byPane.map { ($0.key.uuidString, $0.value) })
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// A copy of `page` and the files beside it that it links to, in a folder of its own named
    /// for the page's path, the last copy replaced: the copy's path, or nil when it can't be made.
    private func keep(_ page: URL, pane: UUID) -> String? {
        let digest = SHA256.hash(data: Data(page.path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        let folder = store.appendingPathComponent(pane.uuidString).appendingPathComponent(digest)
        let files = FileManager.default
        shelve(folder)
        guard (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              let html = try? String(contentsOf: page, encoding: .utf8) else { return nil }
        let home = page.deletingLastPathComponent().standardizedFileURL
        for link in Self.links(in: html) {
            let from = home.appendingPathComponent(link).standardizedFileURL
            // Only files inside the page's folder, as the page reads only its own folder.
            guard from.path.hasPrefix(home.path + "/"), files.fileExists(atPath: from.path) else { continue }
            let to = folder.appendingPathComponent(String(from.path.dropFirst(home.path.count + 1)))
            try? files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? files.copyItem(at: from, to: to)
        }
        let copy = folder.appendingPathComponent(page.lastPathComponent)
        return (try? files.copyItem(at: page, to: copy)) != nil ? copy.path : nil
    }

    /// Moves a copy's folder into the archive, under its terminal's, stamped with the time.
    private func shelve(_ folder: URL) {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let pane = folder.deletingLastPathComponent().lastPathComponent
        let to = archive.appendingPathComponent(pane).appendingPathComponent(folder.lastPathComponent + "-" + stamp)
        try? files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.moveItem(at: folder, to: to)
    }

    /// The relative files a page links to: its `src` and `href` values and CSS `url(...)`s.
    nonisolated static func links(in html: String) -> [String] {
        let pattern = #"(?:\b(?:src|href)\s*=\s*["']([^"'#?]+)|url\(\s*["']?([^"')#?]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let text = html as NSString
        var seen: [String] = []
        for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
            for group in 1...2 where match.range(at: group).location != NSNotFound {
                let link = text.substring(with: match.range(at: group)).trimmingCharacters(in: .whitespaces)
                guard !link.isEmpty, !link.contains(":"), !link.hasPrefix("/"), !seen.contains(link) else { continue }
                seen.append(link.removingPercentEncoding ?? link)
            }
        }
        return seen
    }

    /// How long ago, in the largest whole unit: "now", "5m", "6h", "2d".
    nonisolated static func age(since: Date?, now: Date) -> String {
        guard let since else { return "" }
        let minutes = Int(now.timeIntervalSince(since) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 24 * 60 { return "\(minutes / 60)h" }
        return "\(minutes / (24 * 60))d"
    }

    /// The file's creation date, for a page listed before `made` was kept.
    nonisolated static func created(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.creationDate] as? Date
    }

    /// The page's `<title>`, else its file name.
    nonisolated static func title(of page: URL) -> String {
        let fallback = page.deletingPathExtension().lastPathComponent
        guard let handle = try? FileHandle(forReadingFrom: page) else { return fallback }
        defer { try? handle.close() }
        // The first 64 KB, a cut character at its end dropped.
        var data = (try? handle.read(upToCount: 64 * 1024)) ?? Data()
        var head = String(bytes: data, encoding: .utf8)
        for _ in 0..<3 where head == nil && !data.isEmpty {
            data.removeLast()
            head = String(bytes: data, encoding: .utf8)
        }
        guard let head, let match = head.range(of: "(?is)<title[^>]*>(.*?)</title>", options: .regularExpression) else { return fallback }
        let title = head[match]
            .replacingOccurrences(of: "(?is)</?title[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? fallback : title
    }
}

/// A page's row under its terminal: the page icon, its title, and a dot while it's fresh. A click
/// opens it in the popup over the window.
struct WexPageRow: View {
    @ObservedObject var list: WexListModel
    let page: WexPages.Page
    @ObservedObject private var pages = WexPages.shared
    @State private var anchor = WexHoverTag.Anchor()

    static func key(_ page: WexPages.Page) -> String { "f" + page.path }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 10.5))
                .foregroundStyle(page.group.color)
                .frame(width: 13)
                // A new page's dot sits left of its icon, which stays where it is.
                .overlay(alignment: .leading) {
                    if page.fresh {
                        Circle().fill(WexTheme.accent).frame(width: 6, height: 6).offset(x: -10).help("New")
                    }
                }
            Text(page.title)
                .font(.system(size: 12))
                .foregroundStyle(page.fresh ? WexTheme.textPrimary : WexTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Done or stale: dimmed, as cleanup would archive it.
                .opacity(WexPages.use(page, now: Date()) == .inUse ? 1 : 0.45)
            if page.starred == true {
                Image(systemName: "star.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(WexPagePopup.starColor)
                    .accessibilityLabel("Starred")
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(WexPages.age(since: page.changed ?? WexPages.created(page.path), now: context.date))
                    .font(.system(size: 11))
                    .foregroundStyle(WexTheme.textSecondary)
                    .monospacedDigit()
            }
        }
        .modifier(WexRowChrome(list: list, key: Self.key(page), leading: 29, height: 24,
                               label: "Page: \(page.title), \(page.group.rawValue)") {
            WexHoverTag.hide()
            list.openPage(page)
        })
        .background(WexArrivalFlash(at: pages.arrived[page.path]))
        .background(WexHoverTag.Spot(anchor: anchor))
        .onHover { inside in
            if inside, !WexListModel.scrolling {
                WexHoverTag.show(page.group.rawValue, color: page.group.color, beside: anchor)
            } else {
                WexHoverTag.hide()
            }
        }
        .onDisappear { WexHoverTag.hide() }
        .contextMenu {
            Button(page.starred == true ? "Unstar" : "Star") { WexPages.shared.toggleStar(page.path) }
            Button("Archive") { WexPages.shared.archive(page.path) }
        }
    }
}

/// The label that floats right of a side-menu row while the pointer is on it, over the canvas: on
/// top of the window's content, so the side menu's edge doesn't cut it off.
@MainActor enum WexHoverTag {
    /// The row's place, for the label to sit beside.
    final class Anchor {
        weak var view: NSView?
    }

    struct Spot: NSViewRepresentable {
        let anchor: Anchor
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            anchor.view = view
            return view
        }
        func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
    }

    /// Clicks go through it.
    private final class Host: NSHostingView<Label> {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private static let host: Host = {
        let host = Host(rootView: Label(text: "", color: .clear))
        host.wantsLayer = true
        return host
    }()

    static func show(_ text: String, color: Color, beside anchor: Anchor) {
        // Not while something is open over the side menu.
        guard let view = anchor.view, let top = view.window?.contentView,
              (view.window as? CanvasWindow)?.shield == nil else { return }
        let row = top.convert(view.bounds, from: view)
        host.rootView = Label(text: text, color: color)
        let size = host.fittingSize
        if host.superview !== top { top.addSubview(host) } else { top.addSubview(host, positioned: .above, relativeTo: nil) }
        host.frame = NSRect(x: row.maxX + 6, y: row.midY - size.height / 2, width: size.width, height: size.height)
        host.isHidden = false
    }

    static func hide() { host.isHidden = true }

    struct Label: View {
        let text: String
        let color: Color

        var body: some View {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(WexTheme.textPrimary)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(losttyHex: 0x221F27)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .fixedSize()
        }
    }
}

/// The chevron at a terminal row's right while it has pages, that shows or hides them.
struct WexPagesToggle: View {
    let count: Int
    let expanded: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Its width, for the room the row leaves it.
    static let width: CGFloat = 20

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                WexChevron()
                    .rotationEffect(.degrees(expanded ? 0 : -90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: expanded)
            }
            .frame(height: 20)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .modifier(WexKeyFocus(radius: 4, action: toggle))
        .help(expanded ? "Hide this terminal's pages" : "Show this terminal's pages")
        .accessibilityLabel(expanded ? "Hide pages" : "Show \(count) pages")
    }
}

/// A page opened from the side menu: over the whole window, the canvas dimmed behind it. The Mac's
/// three window buttons sit at its top left: red and yellow close it, green fills the window with
/// it and back. Its title is centered, and at its right are reload and the Mac's share menu. Esc or a click outside it closes it too. The page runs as a visual card's does
/// (OrcaVisualView).
@MainActor
final class WexPagePopup: NSView {
    private(set) var page: URL?
    /// The page's place in the side menu's list, for Star and Archive.
    private var listed: String?
    private var view: OrcaVisualView?
    private let panel = Flipped()
    private let header = Flipped()
    private let title = NSTextField(labelWithString: "")
    private lazy var reloadButton = button("arrow.clockwise", "Load the page again", #selector(reloadPage))
    private lazy var shareButton = button("square.and.arrow.up", "Share", #selector(sharePage))
    private lazy var starButton = button("star", "Star: keep it at the top of the list", #selector(starPage))
    private lazy var archiveButton = button("archivebox", "Archive: take it off the list, keep the file", #selector(archivePage))
    static let starColor = Color(losttyHex: 0xF2C94C)
    private lazy var lights = FirstClickHost(rootView: WexWindowButtons(
        close: { [weak self] in self?.closePage() }, fill: { [weak self] in self?.toggleFill() }))
    /// The green button's state: the page fills the window.
    private var filled = false
    private static let headerHeight: CGFloat = 40
    /// A UI design page's notes, its Mark, Reshoot and Tweak bar, and the layer boxes are dragged on.
    private var design: WexDesignNotes?
    private var designBar: FirstClickHost<WexDesignBar>?
    private let markLayer = WexMarkLayer()
    private var designWatch: AnyCancellable?
    /// Types a message into the terminal a page is listed under: that terminal's name, or nil.
    var sendToMaker: (_ listed: String, _ text: String) -> String? = { _, _ in nil }
    /// Opens the work of a page's agent as a terminal on the canvas.
    var watchAgent: (_ page: URL) -> Void = { _ in }
    /// Starts a new terminal in a folder, with a first message: its name, or nil.
    var startTerminal: (_ folder: String, _ text: String) -> String? = { _, _ in nil }
    /// An explainer page's Ask.
    private var pageAsk: WexPageAsk?
    private var askBar: FirstClickHost<WexAskBar>?
    private var askWatch: AnyCancellable?

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Over the dim and the bar, the arrow, whatever cursor the canvas behind had set.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.5).cgColor
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor(losttyHex: 0x17151B).cgColor
        panel.layer?.cornerRadius = WexTheme.cardRadius
        panel.layer?.masksToBounds = true
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = NSColor(losttyHex: 0x2C2833).cgColor
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = NSColor(losttyHex: 0xEFEAF3)
        title.lineBreakMode = .byTruncatingMiddle
        title.alignment = .center
        header.addSubview(title)
        header.addSubview(reloadButton)
        header.addSubview(shareButton)
        header.addSubview(starButton)
        header.addSubview(archiveButton)
        header.addSubview(lights)
        panel.addSubview(header)
        addSubview(panel)
        isHidden = true
        setAccessibilityRole(.group)
        setAccessibilityLabel("Page")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    var isOpen: Bool { page != nil }

    func show(_ page: URL, title text: String, listed path: String? = nil) {
        listed = path
        if self.page?.path == page.path {
            view?.reload()
        } else {
            view?.removeFromSuperview()
            let fresh = OrcaVisualView(page: page)
            panel.addSubview(fresh)
            view = fresh
            self.page = page
        }
        title.stringValue = text
        showStar()
        showDesignBar()
        needsLayout = true
        if isHidden {
            alphaValue = 0
            isHidden = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                animator().alphaValue = 1
            }
        }
        // The page has the keys, so ⌘+, ⌘− and ⌘0 size it; nothing behind it takes them or the pointer.
        (window as? CanvasWindow)?.shield = self
        // It opens under the pointer, which may still wear a terminal's I-beam or a resize arrow.
        NSCursor.arrow.set()
        window?.invalidateCursorRects(for: self)
        window?.makeFirstResponder(view?.web)
    }

    // While it's open the canvas holds still: a scroll or pinch the page doesn't use stops here.
    override func scrollWheel(with event: NSEvent) {}
    override func magnify(with event: NSEvent) {}
    override func smartMagnify(with event: NSEvent) {}

    func reload() { view?.reload() }

    @objc func closePage() {
        guard isOpen else { return }
        page = nil
        listed = nil
        (window as? CanvasWindow)?.shield = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.page == nil else { return }
                self.isHidden = true
                // The canvas's own cursor comes back at the pointer's next move.
                self.window?.invalidateCursorRects(for: self)
                self.view?.removeFromSuperview()
                self.view = nil
                self.showDesignBar()
            }
        })
    }

    @objc private func reloadPage() { view?.reload() }

    @objc private func starPage() {
        guard let listed else { return }
        WexPages.shared.toggleStar(listed)
        showStar()
        starButton.pop()
    }

    @objc private func archivePage() {
        guard let listed else { return }
        WexPages.shared.archive(listed)
        closePage()
    }

    private func showStar() {
        let starred = listed.flatMap { WexPages.shared.page($0)?.starred } == true
        starButton.image = NSImage(systemSymbolName: starred ? "star.fill" : "star", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        starButton.rest = starred ? NSColor(WexPagePopup.starColor) : NSColor(losttyHex: 0xA39DAB)
        starButton.setAccessibilityLabel(starred ? "Unstar" : "Star")
        let usable = listed.flatMap { WexPages.shared.page($0) } != nil
        starButton.isHidden = !usable
        archiveButton.isHidden = !usable
    }

    /// The Mac's share menu, for the page's file.
    @objc private func sharePage() {
        guard let page else { return }
        NSSharingServicePicker(items: [page]).show(relativeTo: shareButton.bounds, of: shareButton, preferredEdge: .minY)
    }

    /// Green: the page fills the window, or goes back.
    private func toggleFill() {
        filled.toggle()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = filled ? max(bounds.width - 16, 320) : min(max(bounds.width - 120, 320), 1180)
        // Filled, it stays below the window's own buttons.
        let height = filled ? max(bounds.height - 48, 240) : max(bounds.height - 100, 240)
        panel.frame = NSRect(x: (bounds.width - width) / 2, y: filled ? 40 : 60, width: width, height: height)
        header.frame = NSRect(x: 0, y: 0, width: width, height: Self.headerHeight)
        lights.frame = NSRect(x: 10, y: (Self.headerHeight - WexWindowButtons.height) / 2,
                              width: WexWindowButtons.width, height: WexWindowButtons.height)
        shareButton.frame = NSRect(x: width - 38, y: 6, width: 28, height: 28)
        reloadButton.frame = NSRect(x: width - 68, y: 6, width: 28, height: 28)
        archiveButton.frame = NSRect(x: width - 104, y: 6, width: 28, height: 28)
        starButton.frame = NSRect(x: width - 134, y: 6, width: 28, height: 28)
        // Centered on the bar, clear of the buttons on both sides.
        let inset = max(lights.frame.maxX, width - starButton.frame.minX) + 14
        title.frame = NSRect(x: inset, y: 11, width: max(width - inset * 2, 0), height: 18)
        view?.frame = NSRect(x: 0, y: Self.headerHeight, width: width, height: height - Self.headerHeight)
        markLayer.frame = view?.frame ?? .zero
        for bar in [designBar as NSView?, askBar as NSView?].compactMap({ $0 }) {
            let size = bar.fittingSize
            bar.frame = NSRect(x: width - size.width, y: height - size.height, width: size.width, height: size.height)
        }
        markLayer.bar = designBar.map { markLayer.convert($0.frame, from: panel) } ?? .zero
    }

    /// Esc on the page closes what's open over it first: the Ask field, a note being written, marking.
    func escapeInside() -> Bool {
        if let pageAsk, pageAsk.open {
            pageAsk.open = false
            return true
        }
        if let design, design.draft != nil || design.marking {
            if design.draft != nil { design.draft = nil } else { design.marking = false }
            return true
        }
        return false
    }

    /// An explainer page gets Ask at its bottom right.
    private func showAskBar() {
        guard let view, let listed, WexPageAsk.isExplainer(view.page) else {
            askBar?.removeFromSuperview()
            askBar = nil
            pageAsk = nil
            askWatch = nil
            return
        }
        if pageAsk?.page == view.page { return }
        let ask = WexPageAsk(page: view.page)
        ask.send = { [weak self] text in self?.sendToMaker(listed, text) }
        ask.start = { [weak self] folder, text in self?.startTerminal(folder, text) }
        pageAsk = ask
        askBar?.removeFromSuperview()
        let bar = FirstClickHost(rootView: WexAskBar(ask: ask))
        panel.addSubview(bar)
        askBar = bar
        askWatch = ask.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.needsLayout = true } }
        }
    }

    /// A UI design page gets Mark, Reshoot and Tweak at its bottom right; any other page doesn't.
    private func showDesignBar() {
        let page = listed.flatMap { WexPages.shared.page($0) }
        guard let view, let listed, let page, page.group == .uiDesign else {
            showAskBar()
            designBar?.removeFromSuperview()
            designBar = nil
            design?.detach()
            design = nil
            designWatch = nil
            markLayer.removeFromSuperview()
            return
        }
        if design?.page == view.page { return }
        let notes = WexDesignNotes(page: view.page)
        notes.redraw = { [weak view, weak notes] in
            guard let notes else { return }
            view?.web.evaluateJavaScript(notes.script)
        }
        // Reshoot and Tweak go to the page's own agent, so the terminal that made the page keeps a clean context.
        let url = view.page
        notes.send = { text, changes, kept in WexPageAgent.shared.ask(text, page: url, changes: changes, notes: kept) }
        notes.reload = { [weak self, weak view] in
            view?.reload()
            // On screen, the new build is seen; closed, its row stays marked new.
            if let self, self.page?.path == url.path, let listed = self.listed { WexPages.shared.opened(listed) }
        }
        notes.watch = { [weak self] in self?.watchAgent(url) }
        notes.sendToMaker = { [weak self] text in self?.sendToMaker(listed, text) }
        view.loaded = { [weak notes] in notes?.pageLoaded() }
        design?.detach()
        notes.attach(view.web)
        notes.follow(.shared)
        design = notes
        markLayer.web = view.web
        markLayer.notes = notes
        markLayer.removeFromSuperview()
        markLayer.isHidden = true
        panel.addSubview(markLayer)
        designBar?.removeFromSuperview()
        let bar = FirstClickHost(rootView: WexDesignBar(notes: notes))
        panel.addSubview(bar)
        designBar = bar
        // Marking shows the layer; the bar's size follows what it shows.
        designWatch = notes.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let notes = self.design else { return }
                    self.markLayer.isHidden = !notes.marking
                    if notes.draft == nil { self.markLayer.clear() }
                    notes.reloadIfWaiting()
                    self.window?.invalidateCursorRects(for: self.markLayer)
                    self.needsLayout = true
                }
            }
        }
        notes.redraw()
    }

    /// A click on the dimmed canvas closes the page; one on the page goes to it.
    override func mouseDown(with event: NSEvent) {
        if !panel.frame.contains(convert(event.locationInWindow, from: nil)) { closePage() }
    }

    // With Wex in the back, the first click on the popup still lands.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    // While it's open, no click goes past it to the canvas.
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}

    /// Whether the open popup covers `point`, in the window: it takes every click there.
    func covers(_ point: NSPoint) -> Bool {
        isOpen && !isHidden && bounds.contains(convert(point, from: nil))
    }

    private final class FirstClickHost<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Laid out top-down, as the popup is.
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    private func button(_ symbol: String, _ help: String, _ action: Selector) -> BarButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        let button = BarButton(image: image ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.rest = NSColor(losttyHex: 0xA39DAB)
        button.toolTip = help
        button.setAccessibilityLabel(help)
        return button
    }

    /// A button in the pop-up's bar: a soft tile and a brighter mark under the pointer, the
    /// pointing hand, a deeper tile while pressed, and a tap on the trackpad when it acts.
    final class BarButton: NSButton {
        /// Its mark's color at rest; under the pointer it brightens.
        var rest = NSColor.secondaryLabelColor { didSet { paint() } }
        private var inside = false { didSet { paint() } }
        private var down = false { didSet { paint() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            wantsLayer = true
            layer?.cornerRadius = 6
            paint()
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { inside = true }
        override func mouseExited(with event: NSEvent) { inside = false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            down = true
            super.mouseDown(with: event)
            down = false
        }

        override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            return super.sendAction(action, to: target)
        }

        /// A quick swell and settle, for a button whose state just changed.
        func pop() {
            guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let mid = CGPoint(x: bounds.midX, y: bounds.midY)
            let animation = CAKeyframeAnimation(keyPath: "transform")
            animation.values = [1, 1.28, 0.94, 1].map { (scale: CGFloat) in
                var transform = CATransform3DMakeTranslation(mid.x, mid.y, 0)
                transform = CATransform3DScale(transform, scale, scale, 1)
                return NSValue(caTransform3D: CATransform3DTranslate(transform, -mid.x, -mid.y, 0))
            }
            animation.keyTimes = [0, 0.35, 0.7, 1]
            animation.duration = 0.3
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: "pop")
        }

        private func paint() {
            let tile = down ? 0.16 : inside ? 0.09 : 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.allowsImplicitAnimation = true
                layer?.backgroundColor = NSColor.white.withAlphaComponent(tile).cgColor
            }
            contentTintColor = inside ? rest.blended(withFraction: 0.45, of: .white) : rest
        }
    }
}

/// A page row just listed by `wex +visual`: its background flashes three times in the accent,
/// breathing as the bottom bar's drop places do, then stays still.
struct WexArrivalFlash: View {
    let at: Date?
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .circular)
            .fill(WexTheme.accent)
            .opacity(lit ? 0.28 : 0)
            .allowsHitTesting(false)
            .onAppear { flash() }
            .onChange(of: at) { _ in flash() }
    }

    private func flash() {
        // Only a page that came in the last few seconds: one already listed stays still.
        guard let at, Date().timeIntervalSince(at) < 3 else { return }
        guard !reduceMotion else { return }
        lit = false
        withAnimation(.easeInOut(duration: 0.35).repeatCount(5, autoreverses: true)) { lit = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * 6) {
            withAnimation(.easeOut(duration: 0.35)) { lit = false }
        }
    }
}

/// A popup's three window buttons, as a Mac window's look: red, yellow and green 12pt dots 8pt
/// apart, their marks (×, −, the arrows) shown while the pointer is over any of them. Red and
/// yellow close, green fills the window.
struct WexWindowButtons: View {
    static let width: CGFloat = 20 * 3
    static let height: CGFloat = 20

    let close: () -> Void
    let fill: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            dot(0xFF5F57, mark: "xmark", help: "Close", action: close)
            dot(0xFEBC2E, mark: "minus", help: "Close", action: close)
            dot(0x28C840, mark: "arrow.up.left.and.arrow.down.right", help: "Fill the window", action: fill)
        }
        .onHover { hovering = $0 }
    }

    private func dot(_ hex: UInt32, mark: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .fill(Color(losttyHex: hex))
                .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
                .overlay {
                    if hovering {
                        Image(systemName: mark)
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.black.opacity(0.55))
                    }
                }
                .frame(width: 12, height: 12)
                // A click a little off the dot still lands on it, as on a window's buttons.
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
