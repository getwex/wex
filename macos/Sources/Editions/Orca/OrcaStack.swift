#if os(macOS)
import AppKit
import Combine
import LosttyRemote
import SwiftUI

/// Orca: a royal's helpers that work where its card does share its card. The card
/// shows one terminal at a time (its split tree zoomed to that pane), under
/// its header (the royal's) and a row per helper, in the order they opened
/// (wex's helper tabs, Thread Mode). Clicking a helper's row shows its
/// terminal; clicking it again goes back to the royal.
@MainActor
enum OrcaStack {
    /// The header's row, and Tab Mode's tabs: a lone card's title bar.
    static var rowHeight: CGFloat { CardView.headerHeight }
    /// A helper's row under the header (wex's `.tab`): as tall as the header.
    static var helperHeight: CGFloat { rowHeight }
    /// Folded, the helpers sit side by side in one row, one line each.
    static let carouselHeight: CGFloat = 36
    /// Thread Mode's rows leave the terminal at least this tall, else the
    /// card shows Tab Mode.
    static let minTerminal: CGFloat = 120
    /// Room at the header's right end for the mode toggle.
    static let toggleRoom: CGFloat = 38

    /// The header's right end that tabs leave free: the toggle's room, and the Wex view's bar when it's on.
    @MainActor
    static func endRoom(of card: CardController) -> CGFloat {
        toggleRoom + (OrcaAgentViews.shared.on.contains(card.id) ? OrcaAgentHeaderBar.width : 0)
    }

    /// The card's terminals in row order; empty when it isn't a stack (a
    /// lone pane, or splits the owner made).
    static func rows(of card: CardController, parents: [String: String]? = nil) -> [Ghostty.SurfaceView] {
        let parents = parents ?? SpawnCap.shared.parents
        let panes = Array(card.surfaceTree)
        guard panes.count > 1 else { return [] }
        let ids = Set(panes.map(\.id.uuidString))
        let helper = { (pane: Ghostty.SurfaceView) in parents[pane.id.uuidString].map(ids.contains) ?? false }
        guard panes.contains(where: helper) else { return [] }
        return panes.filter { !helper($0) } + panes.filter(helper)
    }

    /// The rows the header draws: a stack's, or one row for any other card,
    /// so every card has the same header: its focused terminal's, for splits.
    static func headerRows(of card: CardController, parents: [String: String]? = nil) -> [Ghostty.SurfaceView] {
        let stack = rows(of: card, parents: parents)
        guard stack.isEmpty, LosttyWindowStyle.isMockup else { return stack }
        let panes = Array(card.surfaceTree)
        guard let first = panes.first else { return [] }
        return [card.focusedSurface.flatMap { focused in panes.first { $0 === focused } } ?? first]
    }

    /// The agent in `pane`, awake or asleep; nil for a plain shell.
    static func agent(in pane: Ghostty.SurfaceView) -> TerminalAgent? {
        if let agent = PaneAgentModels.shared.agents[pane.id] ?? CardController.launchedAgent(pane.title) { return agent }
        // Only Claude reports its usage, and only Claude sleeps.
        return ClaudeUsageRuntime.shared.sessions.contains(pane.id) || PaneSleep.shared.phase(pane.id) != nil ? .claude : nil
    }

    /// Claude, Codex or Gemini runs in `pane`, awake or asleep.
    static func runsAgent(_ pane: Ghostty.SurfaceView) -> Bool { agent(in: pane) != nil }

    /// The terminal the card shows: its zoomed pane.
    static func shown(in card: CardController) -> Ghostty.SurfaceView? {
        if case .leaf(let view) = card.surfaceTree.zoomed { return view }
        return nil
    }

    /// The card's header: one row, the stack's header and helper rows
    /// (Thread Mode), or the one row its tabs share (Tab Mode).
    static func headerHeight(of card: CardController) -> CGFloat {
        if let sliding = OrcaStackModes.shared.sliding[card.id] { return sliding }
        return headerHeight(of: card, tabbed: isTabbed(card))
    }

    /// Thread Mode's header with `count` rows: the header, then each
    /// helper's row and a line under them.
    static func threadHeight(rows count: Int) -> CGFloat {
        rowHeight + CGFloat(max(count - 1, 0)) * helperHeight
    }

    /// Thread Mode folded: the header, the helpers' one row, and a line.
    static var foldedHeight: CGFloat { rowHeight + carouselHeight + 1 }

    /// Whether Thread Mode's rows leave the terminal room on the card.
    static func fitsThread(_ card: CardController) -> Bool {
        guard let height = card.canvas?.views[card.id]?.bounds.height, height > 0 else { return true }
        return threadHeight(rows: headerRows(of: card).count) + minTerminal <= height
    }

    /// The card shows Tab Mode: chosen, or Thread Mode's rows, shown, don't
    /// fit.
    static func isTabbed(_ card: CardController) -> Bool {
        let modes = OrcaStackModes.shared
        return modes.isTabbed(card) || (!modes.isFolded(card) && !fitsThread(card))
    }

    /// The header's height in Tab Mode (`tabbed`) or Thread Mode, settled.
    static func headerHeight(of card: CardController, tabbed: Bool) -> CGFloat {
        let count = headerRows(of: card).count
        guard count > 1, !tabbed else { return rowHeight }
        return OrcaStackModes.shared.isFolded(card) ? foldedHeight : threadHeight(rows: count)
    }

    /// Shows `pane` in its card and gives it the keyboard.
    static func show(_ pane: Ghostty.SurfaceView, in card: CardController) {
        zoom(card, to: pane)
        card.focusSurface(pane)
    }

    /// A stack always shows one terminal: after a pane opens or goes, the
    /// focused one, else the royal. When it stops being a stack, every
    /// terminal shows again, and it leaves Tab Mode.
    static func keepOneShown(_ card: CardController) {
        let rows = rows(of: card)
        guard let first = rows.first else {
            guard zoomedHere.remove(card.id) != nil else { return }
            OrcaStackModes.shared.forget(card)
            if card.surfaceTree.zoomed != nil { card.surfaceTree = SplitTree(root: card.surfaceTree.root, zoomed: nil) }
            return
        }
        guard shown(in: card) == nil else { return }
        zoom(card, to: card.focusedSurface.flatMap { rows.contains($0) ? $0 : nil } ?? first)
    }

    /// The cards a stack zoomed to one terminal, so only those unzoom when
    /// they stop being stacks; a zoom the owner made stays.
    private static var zoomedHere: Set<UUID> = []

    /// Focus moved to a hidden terminal of a stack (an arrow, a notice):
    /// show it.
    static func reveal(_ pane: Ghostty.SurfaceView, in card: CardController) {
        guard !rows(of: card).isEmpty, shown(in: card) !== pane else { return }
        zoom(card, to: pane)
    }

    private static func zoom(_ card: CardController, to pane: Ghostty.SurfaceView) {
        guard let node = card.surfaceTree.root?.node(view: pane), card.surfaceTree.zoomed != node else { return }
        zoomedHere.insert(card.id)
        card.surfaceTree = SplitTree(root: card.surfaceTree.root, zoomed: node)
    }

    /// A helper `asker` opens where its card works joins `asker`'s card,
    /// hidden, after its last pane, so the rows keep the order the helpers
    /// opened in: the card keeps showing `asker`, which keeps the keyboard.
    static func join(_ card: CardController, beside asker: Ghostty.SurfaceView,
                     config: Ghostty.SurfaceConfiguration) -> Ghostty.SurfaceView? {
        let last = Array(card.surfaceTree).last ?? asker
        guard let made = card.newSplit(at: last, direction: .right, baseConfig: config) else { return nil }
        zoom(card, to: asker)
        card.focusSurface(asker)
        return made
    }

    /// Whether an agent's new terminal joins the asker's card as a tab.
    /// Only new work on a branch of its own gets a card: a review, a check
    /// or research is a tab, whatever folder it was given.
    nonisolated static func joinsAsker(_ request: NewTerminalRequest) -> Bool {
        request.branch == nil
    }
}

/// Orca: what a stack row says that its terminal doesn't, kept by pane in
/// `rows.json`: the title the royal gave a helper (`+open-terminal
/// --title`), since a card's own title is the royal's, and the job its
/// agent named (`lostty +job Build`).
@MainActor
final class OrcaRowTitles: ObservableObject {
    static let shared = OrcaRowTitles(url: OrcaData.folder.appendingPathComponent("rows.json"))

    struct Row: Codable, Equatable {
        var title: String?
        var job: String?
        /// The title is the first topic the terminal named (PaneName), not
        /// one its opener or you gave it: a new conversation names it again.
        var named: Bool?
    }

    private let url: URL
    @Published private(set) var rows: [String: Row]

    init(url: URL) {
        self.url = url
        rows = (try? JSONDecoder().decode([String: Row].self, from: Data(contentsOf: url))) ?? [:]
    }

    /// Pane `pane`'s title; panes no longer `open` are forgotten.
    func set(_ title: String, for pane: UUID, open: Set<String>) {
        change(pane, open: open) {
            $0.title = title
            $0.named = nil
        }
    }

    /// Pane `pane`'s first topic becomes its name, unless it has one.
    func settle(_ title: String, for pane: UUID) {
        guard rows[pane.uuidString]?.title?.isEmpty ?? true else { return }
        change(pane, open: Set(rows.keys)) {
            $0.title = title
            $0.named = true
        }
    }

    /// Your name for pane `pane`; nil lets it name itself again.
    func rename(_ title: String?, for pane: UUID) {
        change(pane, open: Set(rows.keys)) {
            $0.title = title
            $0.named = nil
        }
    }

    /// Pane `pane`'s conversation ended: a name it took from it goes.
    func conversationEnded(_ pane: UUID) {
        guard rows[pane.uuidString]?.named == true else { return }
        change(pane, open: Set(rows.keys)) {
            $0.title = nil
            $0.named = nil
        }
    }

    /// The job pane `pane`'s agent named; panes no longer `open` are
    /// forgotten.
    func setJob(_ job: String, for pane: UUID, open: Set<String>) {
        if self === Self.shared, job == OrcaCaptain.job, !OrcaCaptain.shared.canAssign(pane) { return }
        change(pane, open: open) { $0.job = job }
        if self === Self.shared { OrcaCaptain.shared.jobsChanged() }
    }

    private func change(_ pane: UUID, open: Set<String>, _ edit: (inout Row) -> Void) {
        var next = rows.filter { open.contains($0.key) || $0.key == pane.uuidString }
        edit(&next[pane.uuidString, default: Row()])
        guard next != rows else { return }
        rows = next
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(rows).write(to: url, options: .atomic)
    }

    /// Cards with a dedicated view show their job. Other rows keep their original word behind “Feature”.
    nonisolated static func shown(_ job: String?) -> String? {
        job.map { $0 == "Installer" || $0 == "Monitor" || $0 == "Captain" ? $0 : "Feature" }
    }

    /// A `lostty +job` report's word, from its user var's JSON; nil for
    /// any other report.
    nonisolated static func job(json: String) -> String? {
        guard let words = try? JSONDecoder().decode([String].self, from: Data(json.utf8)),
              words.count == 2, words[0] == "job" else { return nil }
        let job = words[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return job.isEmpty ? nil : String(job.prefix(24))
    }
}

/// Orca: which stack cards show their terminals as one row of tabs (Tab
/// Mode) instead of stacked rows (Thread Mode, the default). Kept in
/// `modes.json` across restarts, by the royal's pane, since a card's id
/// is new each launch.
@MainActor
final class OrcaStackModes: ObservableObject {
    static let shared = OrcaStackModes(url: OrcaData.folder.appendingPathComponent("modes.json"))

    private let url: URL
    @Published private(set) var tabbed: Set<String> {
        didSet {
            guard tabbed != oldValue else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(tabbed).write(to: url, options: .atomic)
        }
    }

    init(url: URL) {
        self.url = url
        tabbed = (try? JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: url))) ?? []
    }

    /// Stacks whose helper rows are hidden (the header's fold button), by
    /// key; for this launch only.
    @Published private(set) var folded: Set<String> = []

    /// A card's header height while its change of mode slides
    /// (OrcaStackRows), in place of the settled one.
    var sliding: [UUID: CGFloat] = [:]

    /// A stack's key: its royal's pane.
    static func key(of card: CardController) -> String? {
        OrcaStack.rows(of: card).first?.id.uuidString
    }

    func isTabbed(_ card: CardController) -> Bool {
        Self.key(of: card).map(tabbed.contains) ?? false
    }

    func toggle(_ card: CardController) {
        guard let key = Self.key(of: card) else { return }
        if tabbed.remove(key) == nil { tabbed.insert(key) }
    }

    func isFolded(_ card: CardController) -> Bool {
        Self.key(of: card).map(folded.contains) ?? false
    }

    func toggleFold(_ card: CardController) {
        guard let key = Self.key(of: card) else { return }
        if folded.remove(key) == nil { folded.insert(key) }
    }

    /// The card stopped being a stack: it starts in Thread Mode, its rows
    /// shown, next time.
    func forget(_ card: CardController) {
        let panes = card.surfaceTree.map(\.id.uuidString)
        let next = tabbed.subtracting(panes)
        if next != tabbed { tabbed = next }
        let open = folded.subtracting(panes)
        if open != folded { folded = open }
    }
}

/// The Quiet Precision design's colors.
enum OrcaLook {
    static let text = Color(red: 0xE8 / 255, green: 0xE2 / 255, blue: 0xEE / 255)
    static let meta = Color(red: 0xA3 / 255, green: 0x9B / 255, blue: 0xA9 / 255)
    /// Under the pointer: a tab that isn't shown, and the bottom bar (#FFFFFF03).
    static let wash = Color.white.opacity(3.0 / 255)
    /// The shown tab and the bottom bar while it's edited: the wash, a
    /// little stronger.
    static let active = Color.white.opacity(10.0 / 255)
    /// A pill under the pointer.
    static let tint = Color(red: 0x2B / 255, green: 0x28 / 255, blue: 0x31 / 255)
    static let surface = Color(red: 0x19 / 255, green: 0x17 / 255, blue: 0x1D / 255)
    static let quick = Animation.easeOut(duration: 0.1)
    static let slide = Animation.timingCurve(0.2, 0.75, 0.25, 1, duration: 0.15)
}

/// What a stack's rows share with the view that takes their clicks: the
/// row under the pointer, where each row and the mode chevron are, and how
/// far Tab Mode's row has scrolled.
@MainActor
final class OrcaStackState: ObservableObject {
    @Published var hover: UUID?
    @Published var overChevron = false
    @Published var scroll: CGFloat = 0
    /// The rows are drawn as Tab Mode's: it lags the mode while the header
    /// slides up into it, so the rows fold away under the terminal.
    @Published var showsTabs = false
    /// The card is in view: its rows look for new titles each second.
    @Published var onScreen = true
    /// In the rows' own space, before the scroll.
    var frames: [UUID: CGRect] = [:] {
        didSet { if frames != oldValue { framesChanged?() } }
    }
    var framesChanged: (() -> Void)?
    var chevron: CGRect = .null {
        didSet { if chevron != oldValue { framesChanged?() } }
    }
}

/// Orca: every card's header in the wex look, in place of its one-row
/// title: its terminal's row, then in a stack a row per helper (Thread
/// Mode) or one row of tabs (Tab Mode). Takes no clicks itself; the header
/// hands it each click and sideways scroll (CardHeaderView).
final class OrcaStackRows: NSView {
    private let card: CardController
    private let host: PassthroughHostingView<OrcaStackRowsContent>
    private let state = OrcaStackState()
    private var modes: AnyCancellable?
    private var foldsTasks: AnyCancellable?
    private var slide: Timer?
    private var revealPending = false
    /// The line along the header's bottom (wex's bar hairline).
    private let edge = CALayer()

    init(card: CardController, canvas: CanvasController) {
        self.card = card
        host = PassthroughHostingView(rootView: OrcaStackRowsContent(card: card, canvas: canvas, state: state))
        super.init(frame: .zero)
        state.showsTabs = OrcaStack.isTabbed(card)
        // While it slides, the header cuts the rows off at its bottom.
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(host)
        // Tabs report their places a layout after they appear: the scroll
        // waits for them, or Thread Mode's full-width rows would set it.
        state.framesChanged = { [weak self] in
            guard let self else { return }
            if revealPending, state.showsTabs {
                revealPending = false
                revealShown()
            } else {
                clampScroll()
            }
            placeTips()
        }
        edge.backgroundColor = NSColor(losttyHex: 0x26222C).cgColor
        layer?.addSublayer(edge)
        // Tab Mode, or the helper rows folded away: the header's height
        // changes, and the card lays out again.
        let stackModes = OrcaStackModes.shared
        modes = stackModes.$tabbed.combineLatest(stackModes.$folded)
            .map { [weak card] tabbed, folded -> [Bool] in
                guard let key = card.flatMap(OrcaStackModes.key(of:)) else { return [false, false] }
                return [tabbed.contains(key), folded.contains(key)]
            }
            .removeDuplicates().dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                // Published before it changes: this is still the old
                // height, held until the slide starts, so no layout in
                // between jumps it to the new one.
                stackModes.sliding[self.card.id] = stackModes.sliding[self.card.id] ?? OrcaStack.headerHeight(of: self.card)
                DispatchQueue.main.async { self.modeChanged() }
            }
        // As wex's fold: the card's task rows fold away with its helpers.
        foldsTasks = stackModes.$folded
            .map { [weak card] folded in card.flatMap(OrcaStackModes.key(of:)).map(folded.contains) ?? false }
            .removeDuplicates()
            .sink { [weak card] in card?.sidebar.tasksFolded = $0 }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var isHidden: Bool {
        didSet { if isHidden != oldValue { placeTips() } }
    }

    override func layout() {
        super.layout()
        // As tall as Thread Mode's rows, from the top: sliding, the header
        // shows less of them, and they keep their places.
        let thread = OrcaStack.threadHeight(rows: OrcaStack.headerRows(of: card).count)
        host.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(bounds.height, thread))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edge.frame = CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        edge.zPosition = 1
        CATransaction.commit()
        // A resize can leave Thread Mode no room, or give it back.
        if OrcaStackModes.shared.sliding[card.id] == nil, state.showsTabs != OrcaStack.isTabbed(card) {
            state.showsTabs = OrcaStack.isTabbed(card)
        }
        clampScroll()
        placeTips()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopSlide() }
    }

    /// Whether the card is in view (CardView's mode).
    func setOnScreen(_ shown: Bool) {
        if state.onScreen != shown { state.onScreen = shown }
    }

    /// A slide cut short (the card closed): its terminals resize again.
    private func stopSlide() {
        guard let slide else { return }
        slide.invalidate()
        self.slide = nil
        OrcaStackModes.shared.sliding[card.id] = nil
        card.holdGrids(false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { point(event) }
    override func mouseMoved(with event: NSEvent) { point(event) }
    override func mouseExited(with event: NSEvent) { set(nil, chevron: false) }

    private var isTabbed: Bool { OrcaStack.isTabbed(card) }

    /// The helpers' one row under the header is showing (Thread Mode, folded).
    private var hasCarousel: Bool {
        !isTabbed && OrcaStackModes.shared.isFolded(card) && OrcaStack.rows(of: card).count > 1
    }

    /// `point`, in this view, in the rows' space: Tab Mode's row and the
    /// helpers' row scroll; the header above them doesn't.
    private func inRows(_ point: CGPoint) -> CGPoint {
        let scrolls = isTabbed || (hasCarousel && point.y >= OrcaStack.rowHeight)
        return CGPoint(x: point.x + (scrolls ? state.scroll : 0), y: point.y)
    }

    private func pane(at point: CGPoint) -> UUID? {
        let point = inRows(point)
        return state.frames.first { $0.value.contains(point) }?.key
    }

    /// Whether `point` is on the fold button, or Tab Mode's toggle.
    private func onChevron(_ point: CGPoint) -> Bool {
        state.chevron.contains(point)
    }

    private func point(_ event: NSEvent) {
        guard !isHidden else { return set(nil, chevron: false) }
        let point = convert(event.locationInWindow, from: nil)
        set(pane(at: point), chevron: onChevron(point))
    }

    private func set(_ pane: UUID?, chevron: Bool) {
        if state.hover != pane { state.hover = pane }
        if state.overChevron != chevron { state.overChevron = chevron }
    }

    /// A click at `point`: the fold button hides or shows the helper rows,
    /// and Tab Mode's chevron goes back to Thread Mode. A helper's row shows
    /// its terminal, or the royal's when it's the one shown; a tab shows its
    /// terminal.
    func click(at point: CGPoint) {
        let rows = OrcaStack.rows(of: card)
        if onChevron(point) {
            if isTabbed { OrcaStackModes.shared.toggle(card) } else { OrcaStackModes.shared.toggleFold(card) }
        } else if let id = pane(at: point), let pane = rows.first(where: { $0.id == id }) {
            let back = !isTabbed && pane !== rows.first && OrcaStack.shown(in: card) === pane
            OrcaStack.show(back ? rows[0] : pane, in: card)
            DispatchQueue.main.async { [weak self] in self?.revealShown() }
        }
    }

    /// A sideways scroll moves Tab Mode's row, or the helpers' row, when
    /// it doesn't fit; false leaves the scroll to the canvas.
    func scroll(_ event: NSEvent) -> Bool {
        guard maxScroll > 0, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return false }
        state.scroll = min(maxScroll, max(0, state.scroll - event.scrollingDeltaX))
        return true
    }

    private var maxScroll: CGFloat {
        if isTabbed {
            return max(0, (state.frames.values.map(\.maxX).max() ?? 0) + OrcaStack.endRoom(of: card) - bounds.width)
        }
        guard hasCarousel else { return 0 }
        let helpers = OrcaStack.rows(of: card).dropFirst().compactMap { state.frames[$0.id] }
        return max(0, (helpers.map(\.maxX).max() ?? 0) + 6 - bounds.width)
    }

    private func clampScroll() {
        let clamped = min(maxScroll, max(0, state.scroll))
        if clamped != state.scroll { state.scroll = clamped }
    }

    /// The header slides to the new height: up into Tab Mode or with the
    /// helper rows folded away, the rows going under the terminal, or down,
    /// uncovering them. The terminals hold their grids until it settles.
    private func modeChanged() {
        let tabbed = isTabbed
        let to = OrcaStack.headerHeight(of: card, tabbed: tabbed)
        let from = OrcaStackModes.shared.sliding[card.id] ?? to
        state.scroll = 0
        if !tabbed { state.showsTabs = false }
        slide?.invalidate()
        let finish = { [weak self] in
            guard let self else { return }
            slide?.invalidate()
            slide = nil
            OrcaStackModes.shared.sliding[card.id] = nil
            if tabbed {
                revealPending = true
                withAnimation(OrcaLook.quick) { self.state.showsTabs = true }
            }
            relayoutCard()
            card.holdGrids(false)
            // Once the tabs have their places: the shown one in view, and the
            // hover where the pointer is now.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.revealShown()
                self?.refreshHover()
            }
        }
        guard from != to, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return finish() }
        card.holdGrids(true)
        let start = CACurrentMediaTime(), duration = 0.2
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = min(1, (CACurrentMediaTime() - start) / duration)
                guard t < 1 else { return finish() }
                // Ease in and out.
                let eased = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
                OrcaStackModes.shared.sliding[self.card.id] = from + (to - from) * eased
                self.relayoutCard()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        slide = timer
    }

    /// wex's tooltips on the fold button and the helper rows. They go on
    /// the header, which takes the pointer: this view takes no hits.
    private func placeTips() {
        guard let header = superview else { return }
        header.removeAllToolTips()
        guard !isHidden, !isTabbed else { return }
        let helpers = OrcaStack.rows(of: card).dropFirst().compactMap { state.frames[$0.id]?.offsetBy(dx: -state.scroll, dy: 0) }
        for rect in helpers + [state.chevron] {
            let tip = convert(rect, to: header).intersection(header.bounds)
            if !tip.isEmpty { header.addToolTip(tip, owner: self, userData: nil) }
        }
    }

    private func refreshHover() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point), !isHidden else { return set(nil, chevron: false) }
        set(pane(at: point), chevron: onChevron(point))
    }

    private func relayoutCard() {
        var view: NSView? = self
        while let next = view, !(next is CardView) { view = next.superview }
        view?.needsLayout = true
        view?.layoutSubtreeIfNeeded()
    }

    /// Scrolls Tab Mode's row, or the helpers' row, until the shown
    /// terminal is in view.
    private func revealShown() {
        guard isTabbed || hasCarousel, let shown = OrcaStack.shown(in: card), let frame = state.frames[shown.id],
              isTabbed || shown !== OrcaStack.rows(of: card).first else { return }
        let room = bounds.width - (isTabbed ? OrcaStack.endRoom(of: card) : 0)
        if frame.maxX - state.scroll > room { state.scroll = frame.maxX - room }
        if frame.minX - state.scroll < 0 { state.scroll = frame.minX }
        clampScroll()
    }
}

extension OrcaStackRows: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let point = convert(point, from: view)
        if onChevron(point) { return OrcaStackModes.shared.isFolded(card) ? "Stack the helpers" : "Line up the helpers" }
        let rows = OrcaStack.rows(of: card)
        guard let id = pane(at: point), let pane = rows.dropFirst().first(where: { $0.id == id }) else { return "" }
        return OrcaStack.shown(in: card) === pane ? "Back to the main terminal" : "Show this helper"
    }
}

private struct OrcaRowFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct OrcaChevronFrame: PreferenceKey {
    static let defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if !next.isNull { value = next }
    }
}

struct OrcaStackRowsContent: View {
    @ObservedObject var card: CardController
    weak var canvas: CanvasController?
    @ObservedObject var state: OrcaStackState
    @ObservedObject private var spawn = SpawnCap.shared
    @ObservedObject private var titles = OrcaRowTitles.shared
    @ObservedObject private var agents = PaneAgentModels.shared
    @ObservedObject private var runtime = ClaudeRuntime.shared
    @ObservedObject private var usage = ClaudeUsageRuntime.shared
    @ObservedObject private var sleep = PaneSleep.shared
    @ObservedObject private var attention = CanvasAttention.shared
    @ObservedObject private var modes = OrcaStackModes.shared
    @ObservedObject private var agentViews = OrcaAgentViews.shared

    private static let space = "orca-stack"
    private static let carousel = "orca-stack-carousel"
    private static let header = "orca-stack-header"
    /// A helper's row: its white wash while shown, and under the pointer.
    private static let shownWash = Color.white.opacity(0.04)
    private static let hoverWash = Color.white.opacity(0.012)

    var body: some View {
        // Titles and names change without telling SwiftUI: a look each
        // second.
        // Off screen, it waits until it's back in view.
        TimelineView(.periodic(from: .now, by: state.onScreen ? 1 : 3600)) { _ in
            let rows = OrcaStack.headerRows(of: card, parents: spawn.parents)
            let stack = rows.count > 1
            let shown = stack ? OrcaStack.shown(in: card) : rows.first
            let tabbed = state.showsTabs && stack
            let folded = stack && modes.isFolded(card)
            VStack(alignment: .leading, spacing: 0) {
                if tabbed {
                    HStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, pane in
                            tab(pane, index: index, shown: pane === shown)
                        }
                    }
                    .padding(.trailing, OrcaStack.endRoom(of: card))
                    .frame(height: OrcaStack.rowHeight)
                    .coordinateSpace(name: Self.space)
                    .offset(x: -state.scroll)
                    // minWidth 0: tabs wider than the header don't widen the
                    // frame, which the stack would then center, pushing the
                    // first tab past the left edge.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .clipped()
                } else if let main = rows.first {
                    VStack(spacing: 0) {
                        head(main, stack: stack, folded: folded)
                            .frame(height: OrcaStack.rowHeight)
                        if stack, folded {
                            carousel(Array(rows.dropFirst()), shown: shown)
                            Rectangle().fill(WexTheme.barHairline).frame(height: 1)
                        } else if stack {
                            // Each with the header's hairline inside its bottom
                            // edge, as the main row has, so every row is as tall.
                            ForEach(Array(rows.dropFirst()), id: \.id) { pane in
                                helper(pane, shown: pane === shown)
                                    .frame(height: OrcaStack.helperHeight)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(WexTheme.barHairline).frame(height: 1)
                                    }
                            }
                        }
                    }
                    .coordinateSpace(name: Self.space)
                }
                Spacer(minLength: 0)
            }
            // Tab Mode's way back to Thread Mode, at the header's right end,
            // while Thread Mode fits.
            .overlay(alignment: .topTrailing) {
                if tabbed, OrcaStack.fitsThread(card) {
                    chevron()
                        .frame(height: OrcaStack.rowHeight)
                        .padding(.trailing, 10 + (agentViews.on.contains(card.id) ? OrcaAgentHeaderBar.width : 0))
                }
            }
            .coordinateSpace(name: Self.header)
            .environment(\.workingRowMarks, stack)
            .onPreferenceChange(OrcaRowFrames.self) { state.frames = $0 }
            .onPreferenceChange(OrcaChevronFrame.self) { state.chevron = $0 }
        }
    }

    /// The card's header (wex's `cardHead`): what drives the terminal, its
    /// job, tier and name over its title; its status, and in a stack the
    /// button that hides the helpers' rows. Smoke runs across it while its
    /// agent works.
    private func head(_ pane: Ghostty.SurfaceView, stack: Bool, folded: Bool) -> some View {
        let agent = OrcaStack.agent(in: pane)
        return HStack(spacing: 10) {
            if agent == nil {
                OrcaNewTerminalMark(sidebar: card.sidebar)
            } else {
                WexAgentIcon(agent: agent, size: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                let meta = WexMetaLine(job: agent == nil ? "Shell" : job(of: pane), ticket: card.ticketKey)
                if !meta.isEmpty { meta }
                WexTitleLine(title: title(of: pane))
            }
            .orcaSmokeText()
            // wex's `.mt` is flex 1: the title runs to the next part's gap.
            .frame(maxWidth: .infinity, alignment: .leading)
            RaceDiffChip(card: card)
            if let canvas, let project = canvas.outsideProject(of: card) {
                WexOutsideChip(project: project) { canvas.startFresh(beside: card) }
            }
            if card.checkingClose {
                Text("Checking…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WexTheme.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(WexTheme.textPrimary.opacity(0.07)))
            }
            // The Wex view's top bar says the status over the header's right end.
            let agentView = agentViews.on.contains(card.id)
            if !agentView { WexStatusChip(status: WexMenuModel.status(of: pane.id), waitedMinutes: waited(pane)) }
            if stack {
                WexFoldButton(folded: folded, lit: state.overChevron)
                    .background(GeometryReader { geometry in
                        Color.clear.preference(key: OrcaChevronFrame.self, value: geometry.frame(in: .named(Self.header)))
                    })
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, agentViews.on.contains(card.id) ? OrcaAgentHeaderBar.width : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .orcaSmoke(working: working(pane), tint: zoneTint, full: true, still: agentViews.shows(card.id))
        // As wex's border-bottom: the words and the smoke's rail sit in the
        // 53 points above the hairline, not under it.
        .padding(.bottom, 1)
        .overlay(alignment: .bottom) { Rectangle().fill(WexTheme.barHairline).frame(height: 1) }
        .clipped()
        .background(GeometryReader { geometry in
            Color.clear.preference(key: OrcaRowFrames.self, value: [pane.id: geometry.frame(in: .named(Self.space))])
        })
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// A helper's row under the header (wex's `.tab`), indented under the
    /// header's words; otherwise drawn as the header: its icon, spacing and smoke.
    private func helper(_ pane: Ghostty.SurfaceView, shown: Bool) -> some View {
        let agent = OrcaStack.agent(in: pane)
        let hovered = state.hover == pane.id
        return HStack(spacing: 10) {
            WexAgentIcon(agent: agent, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                let meta = WexMetaLine(job: job(of: pane))
                if !meta.isEmpty { meta }
                WexTitleLine(title: title(of: pane))
            }
            .orcaSmokeText()
            Spacer(minLength: 6)
        }
        .padding(.leading, 38)
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Its agent is working: smoke drifts across the row, as across the header.
        .orcaSmoke(working: working(pane), tint: zoneTint, full: true, still: agentViews.shows(card.id))
        .background(shown ? Self.shownWash : hovered ? Self.hoverWash : .clear)
        .animation(OrcaLook.quick, value: shown)
        .animation(OrcaLook.quick, value: hovered)
        .clipped()
        .background(GeometryReader { geometry in
            Color.clear.preference(key: OrcaRowFrames.self, value: [pane.id: geometry.frame(in: .named(Self.space))])
        })
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(shown ? "Back to the main terminal" : "Show this helper")
    }

    /// Folded: the helpers side by side in one row under the header, which
    /// scrolls sideways when they don't fit.
    private func carousel(_ helpers: [Ghostty.SurfaceView], shown: Ghostty.SurfaceView?) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(helpers.enumerated()), id: \.element.id) { index, pane in
                chip(pane, index: index, shown: pane === shown)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: OrcaStack.carouselHeight)
        .coordinateSpace(name: Self.carousel)
        .offset(x: -state.scroll)
        // minWidth 0: a row wider than the header doesn't widen the frame.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    /// A helper in the carousel: its agent's mark, its job and its title,
    /// on one line. Smoke drifts across it while its agent works.
    private func chip(_ pane: Ghostty.SurfaceView, index: Int, shown: Bool) -> some View {
        let agent = OrcaStack.agent(in: pane)
        let hovered = state.hover == pane.id
        return HStack(spacing: 7) {
            WexAgentIcon(agent: agent, size: 16)
            HStack(spacing: 6) {
                if let job = job(of: pane) {
                    Text(job)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(WexMetaLine.ink)
                }
                Text(title(of: pane))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(WexTheme.textPrimary)
                    .truncationMode(.tail)
                    .frame(maxWidth: 240, alignment: .leading)
            }
            .lineLimit(1)
            .orcaSmokeText()
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .orcaSmoke(working: working(pane), tint: zoneTint, still: agentViews.shows(card.id))
        .background(shown ? Self.shownWash : hovered ? Self.hoverWash : .clear)
        .animation(OrcaLook.quick, value: shown)
        .animation(OrcaLook.quick, value: hovered)
        .overlay(alignment: .leading) {
            if index > 0 { Rectangle().fill(Color.white.opacity(0.086)).frame(width: 1, height: 16) }
        }
        .clipped()
        .fixedSize(horizontal: true, vertical: false)
        // In the rows' space before the scroll, as Tab Mode's tabs are.
        .background(GeometryReader { geometry in
            Color.clear.preference(
                key: OrcaRowFrames.self,
                value: [pane.id: geometry.frame(in: .named(Self.carousel)).offsetBy(dx: 0, dy: OrcaStack.rowHeight)])
        })
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(shown ? "Back to the main terminal" : "Show this helper")
    }

    /// A terminal as one of Tab Mode's tabs, side by side in the header.
    private func tab(_ pane: Ghostty.SurfaceView, index: Int, shown: Bool) -> some View {
        let agent = OrcaStack.agent(in: pane)
        let hovered = state.hover == pane.id
        return HStack(spacing: 9) {
            WexAgentIcon(agent: agent, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                let meta = WexMetaLine(job: agent == nil && index == 0 ? "Shell" : job(of: pane))
                if !meta.isEmpty { meta }
                WexTitleLine(title: title(of: pane))
            }
            .orcaSmokeText()
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .leading)
        .orcaSmoke(working: working(pane), tint: zoneTint, still: agentViews.shows(card.id))
        .background(shown ? Self.shownWash : hovered ? Self.hoverWash : .clear)
        .animation(OrcaLook.quick, value: shown)
        .animation(OrcaLook.quick, value: hovered)
        .overlay(alignment: .leading) {
            if index > 0 { Rectangle().fill(Color.white.opacity(0.086)).frame(width: 1, height: 16) }
        }
        .clipped()
        .fixedSize(horizontal: true, vertical: false)
        .background(GeometryReader { geometry in
            Color.clear.preference(key: OrcaRowFrames.self, value: [pane.id: geometry.frame(in: .named(Self.space))])
        })
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Tab Mode's way back to Thread Mode: the fold button's chevron.
    private func chevron() -> some View {
        WexFoldButton(folded: true, lit: state.overChevron)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: OrcaChevronFrame.self, value: geometry.frame(in: .named(Self.header)))
            })
            .accessibilityLabel("Expand to Thread Mode")
    }

    /// The job its agent named (`lostty +job`).
    private func job(of pane: Ghostty.SurfaceView) -> String? {
        OrcaRowTitles.shown(titles.rows[pane.id.uuidString]?.job)
    }

    /// The card's zone's color, for its smoke, as the side menu shows it: a
    /// sub-zone's is its parent's. Read each second with the rows.
    private var zoneTint: NSColor? {
        guard let canvas, let frame = canvas.model.card(card.id)?.frame,
              let zone = canvas.model.zone(for: frame).flatMap({ canvas.model.zone($0) }) else { return nil }
        return WexTheme.nsZone(zone.parent.flatMap { canvas.model.zone($0)?.color } ?? zone.color)
    }

    /// Smoke drifts while the agent works, but not over the Wex view's header: there only the running step moves.
    private func working(_ pane: Ghostty.SurfaceView) -> Bool {
        if agentViews.shows(card.id) { return false }
        if case .racing = runtime.phases[pane.id] { return true }
        return false
    }

    /// The minutes `pane` has waited on you, at least 1.
    private func waited(_ pane: Ghostty.SurfaceView) -> Int {
        guard let since = attention.waitingSince(pane.id) else { return 1 }
        return max(1, Int(Date().timeIntervalSince(since) / 60))
    }

    private func title(of pane: Ghostty.SurfaceView) -> String {
        OrcaStack.title(of: pane, canvas: canvas, rows: titles.rows)
    }
}

extension OrcaStack {
    /// The title a terminal's row shows in its card's header, and its arrow at the canvas's edge.
    @MainActor
    static func title(of pane: Ghostty.SurfaceView, canvas: CanvasController?,
                      rows: [String: OrcaRowTitles.Row]? = nil) -> String {
        PaneName.of(pane, canvas: canvas, rows: rows)
    }
}

#endif
