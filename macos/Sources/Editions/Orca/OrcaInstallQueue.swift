#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Orca: an Installer terminal's card (`wex +job Installer`) shows the install queue over its shell: what its
/// branch will put into the next install, what's being installed now, and what's in the installed app but
/// not yet in main. Read from git in the terminal's folder and from the installed app's build commit, every
/// few seconds. It shares the card with the shell as the monitor does.
@MainActor
final class OrcaInstallQueuePanel: CanvasHostingView<OrcaInstallQueueList> {
    static let job = "Installer"

    private let model: OrcaInstallQueueModel
    private let place: OrcaMonitorPlace
    private let handle = OrcaMonitorHandle()
    private var area: NSRect = .zero

    init(card: CardController) {
        model = OrcaInstallQueueModel(card: card)
        place = OrcaMonitorPlace(card: card.id, key: "WexInstallQueuePlaces", share: 0.4)
        super.init(rootView: OrcaInstallQueueList(model: model, place: place))
        place.changed = { [weak self] in self?.superview?.superview?.needsLayout = true }
        isFocused = { [weak card] in card?.isFocusedCard ?? false }
        handle.dragged = { [weak self] y in
            guard let self else { return }
            self.place.dragged(to: y - area.minY, in: area.height)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The card's terminal pane whose job names the card: its first row, or its only pane.
    static func main(of card: CardController) -> Ghostty.SurfaceView? {
        OrcaStack.rows(of: card).first ?? card.surfaceTree.first { _ in true }
    }

    static func isInstaller(_ card: CardController, rows: [String: OrcaRowTitles.Row]? = nil) -> Bool {
        guard let pane = main(of: card) else { return false }
        return (rows ?? OrcaRowTitles.shared.rows)[pane.id.uuidString]?.job == job
    }

    /// Lays out `card`'s queue in the top of `area` (the space under its header), adding or removing
    /// `panel`; returns what's left for the shell.
    static func layOut(_ panel: inout OrcaInstallQueuePanel?, card: CardController, in content: NSView, area: NSRect) -> NSRect {
        guard isInstaller(card), OrcaMonitorPlace.fits(area) else {
            panel?.handle.removeFromSuperview()
            panel?.removeFromSuperview()
            panel = nil
            return area
        }
        let queue = panel ?? OrcaInstallQueuePanel(card: card)
        if queue.superview !== content { content.addSubview(queue) }
        if queue.handle.superview !== content { content.addSubview(queue.handle) }
        panel = queue
        queue.area = area
        let height = queue.place.height(in: area.height)
        queue.frame = NSRect(x: area.minX, y: area.minY, width: area.width, height: height)
        queue.handle.frame = NSRect(x: area.minX, y: area.minY + height - 4, width: area.width, height: 8)
        return NSRect(x: area.minX, y: area.minY + height, width: area.width, height: area.height - height)
    }
}

/// A branch’s changes in one stage, newest first. Direct commits stand alone.
struct OrcaInstallQueueItem: Equatable, Identifiable {
    let id: String
    var titles: [String]
    let from: String?

    var title: String { OrcaInstallQueueGit.plain(titles.first ?? "") }
    var key: String { WexTaskSummaries.key(titles.joined(separator: "\n")) }
}

@MainActor
final class OrcaInstallQueueModel: ObservableObject {
    @Published private(set) var read = OrcaInstallQueueGit.Read()

    private weak var card: CardController?
    private var timer: AnyCancellable?
    private var reading = false

    init(card: CardController) {
        self.card = card
        refresh()
        timer = Timer.publish(every: 5, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        guard !reading, let pane = card.flatMap(OrcaInstallQueuePanel.main(of:)) else { return }
        reading = true
        let surface = pane.id.uuidString, reported = pane.pwd
        DispatchQueue.global(qos: .utility).async {
            let listing = TmuxClient().run(["list-panes", "-a", "-F", "#{@lostty_surface}\t#{pane_current_path}"])
            let read = OrcaInstallQueueGit.folder(of: surface, in: listing ?? "", reported: reported).map {
                OrcaInstallQueueGit.read(folder: $0, app: URL(fileURLWithPath: "/Applications/Wex.app"))
            } ?? OrcaInstallQueueGit.Read(problem: "Can't tell this terminal's folder yet.")
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                reading = false
                if self.read != read { self.read = read }
            }
        }
    }
}

/// The queue from git: the commits on the folder's branch past the installed build (the next install), those
/// in the install running now, and those in the installed build that `main` doesn't have yet.
enum OrcaInstallQueueGit {
    struct Read: Equatable {
        var next: [OrcaInstallQueueItem] = []
        var installing: [OrcaInstallQueueItem] = []
        /// When the install running now began; nil when none is.
        var started: Date?
        var inApp: [OrcaInstallQueueItem] = []
        var installed: Date?
        var problem: String?
        var merged: Merge?
    }

    /// The install running now, from the note `macos/install.sh` keeps in its build folder while it runs.
    struct Running: Equatable {
        let commit: String
        let started: Date

        /// nil once the script is gone, so a killed install doesn't show for good.
        init?(note: String, isAlive: (pid_t) -> Bool = { kill($0, 0) == 0 }) {
            var fields: [String: String] = [:]
            for line in note.split(whereSeparator: \.isNewline) {
                let pair = line.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { fields[pair[0]] = pair[1] }
            }
            guard let pid = fields["pid"].flatMap({ pid_t($0) }), pid > 0, isAlive(pid),
                  let commit = fields["commit"], let at = fields["at"].flatMap(TimeInterval.init) else { return nil }
            self.commit = commit
            started = Date(timeIntervalSince1970: at)
        }
    }

    /// The last pull request merged into `main`, as GitHub's merge commit names it.
    struct Merge: Equatable {
        let number: Int
        let url: URL?
        let date: Date
    }

    /// The pane's folder: where tmux says its program runs (an agent may never report it), else the one its
    /// shell reported.
    static func folder(of surface: String, in listing: String, reported: String?) -> String? {
        for line in listing.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
            if fields.count == 2, fields[0] == surface, fields[1].hasPrefix("/") { return fields[1] }
        }
        return reported.flatMap { $0.hasPrefix("/") ? $0 : nil }
    }

    static func read(folder: String, app: URL) -> Read {
        var read = Read()
        read.merged = lastMerge(folder)
        let plist = app.appendingPathComponent("Contents/Info.plist")
        read.installed = (try? FileManager.default.attributesOfItem(atPath: plist.path))?[.modificationDate] as? Date
        guard let built = NSDictionary(contentsOf: plist)?["LosttyBuildCommit"] as? String, !built.isEmpty,
              git(folder, ["cat-file", "-e", "\(built)^{commit}"]) != nil else {
            read.problem = "The installed build isn't in this folder's history."
            return read
        }
        let top = git(folder, ["rev-parse", "--show-toplevel"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? folder
        let running = (try? String(contentsOfFile: "\(top)/macos/build/installing", encoding: .utf8)).flatMap { Running(note: $0) }
        if let running {
            read.started = running.started
            read.installing = items(folder, "\(built)..\(running.commit)")
        }
        read.next = items(folder, "\(running?.commit ?? built)..HEAD")
        read.inApp = items(folder, "main..\(built)")
        return read
    }

    /// The commits in `range`, newest first, each with the branch whose merge brought it.
    static func items(_ folder: String, _ range: String) -> [OrcaInstallQueueItem] {
        guard let log = git(folder, ["log", "--first-parent", "--format=%H%x09%P%x09%s", range]) else { return [] }
        var items: [OrcaInstallQueueItem] = []
        for line in log.split(separator: "\n") {
            let fields = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard fields.count == 3 else { continue }
            let parents = fields[1].split(separator: " ").map(String.init)
            if parents.count > 1, let merged = git(folder, ["log", "--no-merges", "--format=%H%x09%s", "\(parents[0])..\(fields[0])"]) {
                let from = branch(ofMerge: fields[2])
                for change in merged.split(separator: "\n") {
                    let parts = change.split(separator: "\t", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { continue }
                    items.append(OrcaInstallQueueItem(id: parts[0], titles: [parts[1]], from: from))
                }
            } else if parents.count == 1 {
                items.append(OrcaInstallQueueItem(id: fields[0], titles: [fields[2]], from: nil))
            }
        }
        // A merge's side can reach past the range (a PR merge brings back what was installed): keep only
        // the range's own changes.
        let own = Set((git(folder, ["log", "--no-merges", "--format=%H", range]) ?? "").split(separator: "\n").map(String.init))
        var seen = Set<String>()
        return grouped(items.filter { own.contains($0.id) && seen.insert($0.id).inserted })
    }

    static func grouped(_ items: [OrcaInstallQueueItem]) -> [OrcaInstallQueueItem] {
        var cards: [OrcaInstallQueueItem] = []
        var index: [String: Int] = [:]
        for item in items {
            if let branch = item.from, let position = index[branch] {
                cards[position].titles.append(contentsOf: item.titles)
            } else {
                if let branch = item.from { index[branch] = cards.count }
                cards.append(item)
            }
        }
        return cards
    }

    static func lastMerge(_ folder: String) -> Merge? {
        guard let line = git(folder, ["log", "-1", "--first-parent", "-E", "--grep=^Merge pull request #[0-9]+",
                                      "--format=%ct%x09%s", "main"]),
              let merge = merge(line, remote: git(folder, ["remote", "get-url", "origin"])) else { return nil }
        return merge
    }

    /// "1765800000\tMerge pull request #12 from Lawliang/wt-9" and origin's URL → PR 12 and its page.
    static func merge(_ line: String, remote: String?) -> Merge? {
        let fields = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t", maxSplits: 1)
        guard fields.count == 2, let seconds = TimeInterval(fields[0]),
              let hash = fields[1].range(of: "#") else { return nil }
        guard let number = Int(fields[1][hash.upperBound...].prefix { $0.isNumber }) else { return nil }
        return Merge(number: number, url: repoPage(remote).flatMap { URL(string: "\($0)/pull/\(number)") },
                     date: Date(timeIntervalSince1970: seconds))
    }

    /// "git@github.com:getwex/wex.git" or "https://github.com/getwex/wex.git" → "https://github.com/getwex/wex".
    static func repoPage(_ remote: String?) -> String? {
        guard var path = remote?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if path.hasSuffix(".git") { path.removeLast(4) }
        if path.hasPrefix("git@github.com:") { return "https://github.com/" + path.dropFirst("git@github.com:".count) }
        return path.hasPrefix("https://github.com/") ? path : nil
    }

    /// "Merge branch 'wex-card' into wt-9" → "wex-card".
    static func branch(ofMerge subject: String) -> String? {
        guard let open = subject.firstIndex(of: "'"),
              let close = subject[subject.index(after: open)...].firstIndex(of: "'") else { return nil }
        return String(subject[subject.index(after: open)..<close])
    }

    /// "lostty: canvas: the pill matches its card" → "The pill matches its card".
    static func plain(_ subject: String) -> String {
        var rest = Substring(subject)
        for _ in 0..<2 {
            guard let colon = rest.range(of: ": "), !rest[..<colon.lowerBound].contains(" ") else { break }
            rest = rest[colon.upperBound...]
        }
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    private static func git(_ folder: String, _ args: [String]) -> String? {
        Git.run(args, in: folder, timeout: 30)
    }
}

/// The merged PR's link: a soft tile on hover, a deeper one while pressed (no fade with Reduce Motion),
/// and the focus ring from the keyboard.
struct OrcaInstallQueueLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        LinkBody(configuration: configuration)
    }

    private struct LinkBody: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .brightness(hovered ? 0.12 : 0)
                .background(RoundedRectangle(cornerRadius: 6).fill(
                    configuration.isPressed ? WexTheme.rowSelected : hovered ? WexTheme.rowHover : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
        }
    }
}

struct OrcaInstallQueueList: View {
    @ObservedObject var model: OrcaInstallQueueModel
    @ObservedObject var place: OrcaMonitorPlace
    @ObservedObject private var summaries = OrcaInstallSummaries.shared

    var body: some View {
        OrcaInstallQueueBoard(read: model.read, folded: place.folded, words: summaries.words, request: summaries.request) {
            place.folded.toggle()
        }
    }
}

/// The queue's top row, and its three columns in the order a change goes through them.
struct OrcaInstallQueueBoard: View {
    let read: OrcaInstallQueueGit.Read
    let folded: Bool
    var words: (OrcaInstallQueueItem) -> OrcaInstallWords = OrcaInstallWords.fallback
    var request: (OrcaInstallQueueItem) -> Void = { _ in }
    let fold: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Redrawn twice a minute, so "2 minutes ago" keeps up.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            VStack(spacing: 0) {
                top
                Rectangle().fill(WexTheme.rowRule).frame(height: 1)
                if !folded {
                    if let problem = read.problem {
                        note(problem).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        columns
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .background(WexTheme.terminalBackground)
    }

    private var top: some View {
        HStack(spacing: 8) {
            Text("Install queue").font(.system(size: 12, weight: .semibold)).foregroundStyle(WexTheme.textPrimary)
            if folded, read.problem == nil {
                Text(summary).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary)
            }
            Spacer(minLength: 8)
            if !folded, let merged = read.merged { mergedLink(merged) }
            Button(action: fold) {
                Image(systemName: folded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(WexTheme.textSecondary)
                    .frame(width: 22, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill(WexTheme.surfaceRaised.opacity(0.6)))
            }
            .buttonStyle(OrcaMonitorPressStyle())
            .help(folded ? "Show the install queue" : "Fold the install queue away")
            .accessibilityLabel(folded ? "Show the install queue" : "Fold the install queue away")
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: OrcaMonitorPlace.foldedHeight - 1)
    }

    private var summary: String {
        var parts = ["\(read.next.count) next"]
        if read.started != nil { parts.append("\(read.installing.count) installing") }
        parts.append("\(read.inApp.count) not in main")
        return parts.joined(separator: " · ")
    }

    private var columns: some View {
        HStack(alignment: .top, spacing: 0) {
            column("Next", count: read.next.count, tint: WexTheme.accent, items: read.next,
                   empty: "Nothing new since the last install.")
            rule
            column("Installing", count: read.started == nil ? nil : read.installing.count, tint: WexTheme.textSecondary.opacity(0.5),
                   items: read.installing, detail: read.started.map { "started \(ago($0))" }, busy: read.started != nil,
                   empty: read.started == nil ? "No install running." : "The same changes again.")
            rule
            column("Installed", count: read.inApp.count, tint: WexTheme.success, items: read.inApp,
                   detail: read.installed.map(ago), empty: "Everything installed is in main.",
                   heading: read.inApp.isEmpty ? nil : "Not in main yet")
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: read)
    }

    private var rule: some View { Rectangle().fill(WexTheme.rowRule).frame(width: 1) }

    private func ago(_ date: Date) -> String { date.formatted(.relative(presentation: .named)) }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary)
    }

    private func column(_ title: String, count: Int?, tint: Color, items: [OrcaInstallQueueItem], detail: String? = nil,
                        busy: Bool = false, empty: String, heading: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(tint).frame(width: 6, height: 6)
                }
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(WexTheme.textPrimary).fixedSize()
                if let count { Text("\(count)").font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary) }
                Spacer(minLength: 4)
                // Left out whole where the column is too narrow for it.
                if let detail {
                    ViewThatFits(in: .horizontal) {
                        Text(detail).font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary)
                        Color.clear.frame(width: 0)
                    }
                }
            }
            .lineLimit(1)
            .frame(height: 16)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if let heading { note(heading) }
                    if items.isEmpty { note(empty) }
                    ForEach(items) { row($0) }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func row(_ item: OrcaInstallQueueItem) -> some View {
        let copy = words(item)
        return VStack(alignment: .leading, spacing: 3) {
            Text(copy.headline)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(WexTheme.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail = copy.detail {
                ViewThatFits(in: .horizontal) {
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(WexTheme.rowHover))
        .help([copy.headline, copy.detail].compactMap { $0 }.joined(separator: "\n"))
        .task(id: item.key) { request(item) }
        .transition(.opacity)
    }

    private func mergedLink(_ merged: OrcaInstallQueueGit.Merge) -> some View {
        Button {
            guard let url = merged.url else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            NSWorkspace.shared.open(url)
        } label: {
            (Text("In main: ").foregroundColor(WexTheme.textSecondary)
                + Text("PR #\(merged.number)").foregroundColor(WexTheme.accent).underline()
                + Text(", \(ago(merged.date))").foregroundColor(WexTheme.textSecondary))
                .font(.system(size: 11.5))
        }
        .buttonStyle(OrcaInstallQueueLinkStyle())
        .disabled(merged.url == nil)
        .backport.pointerStyle(.link)
        .help(merged.url?.absoluteString ?? "")
        .accessibilityLabel("Open pull request \(merged.number) on GitHub")
    }
}
#endif
