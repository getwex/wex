import AppKit
import Combine
import LosttyRemote
import SwiftUI

/// What the side menu, its search and its minimap read: the canvas's zones, cards and
/// terminals, each terminal's status, as one value. Rebuilt twice a second and whenever
/// attention changes; views redraw only when it differs.
struct WexSnapshot: Equatable {
    struct Zone: Equatable, Identifiable {
        let id: UUID
        var name: String
        var color: CanvasZone.Color
        var parent: UUID?
        var frame: CGRect
        var folder: String?
        var brief: String
        var prefix: String
        /// The project's manager pane.
        var manager: UUID?
    }

    /// A ticket on the canvas's board, for a zone page.
    struct Ticket: Equatable, Identifiable {
        var key: String
        var title: String
        var state: CanvasTicket.State
        var zone: UUID?
        /// The pane working on it.
        var pane: UUID?

        var id: String { key }
    }

    struct Pane: Equatable, Identifiable {
        let id: UUID
        let card: UUID
        /// Its place in the card (0 is the card's main terminal).
        var index: Int
        var name: String
        var status: WexTheme.Status
        /// A plain shell: the prompt icon, not the status mark.
        var isShell: Bool
        var agent: TerminalAgent?
        /// When it started waiting on you, for "4m".
        var waitingSince: Date?
        var job: String?
        /// The zone it sits in (the smallest that holds its card), nil for none.
        var zone: UUID?
    }

    struct Card: Equatable, Identifiable {
        let id: UUID
        var frame: CGRect
        var panes: [Pane]
    }

    var zones: [Zone] = []
    var cards: [Card] = [] {
        didSet {
            reading = cards.sorted { $0.frame.minY != $1.frame.minY ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
                .flatMap(\.panes)
        }
    }
    /// Every terminal in reading order: top to bottom, left to right, then pane order. Kept as the
    /// cards change, since each zone's rows read it on every redraw.
    private(set) var reading: [Pane] = []
    var tickets: [Ticket] = []
    var focusedCard: UUID?
    var focusedPane: UUID?

    var panes: [Pane] { cards.flatMap(\.panes) }

    func zone(_ id: UUID?) -> Zone? { id.flatMap { id in zones.first { $0.id == id } } }

    /// The color a zone shows in the side menu: a sub-zone takes its parent's.
    func color(of zone: Zone) -> CanvasZone.Color {
        self.zone(zone.parent)?.color ?? zone.color
    }

    /// Top-level zones by name, each followed by its sub-zones by name (the artifact's `ordered`).
    var ordered: [Zone] {
        let tops = zones.filter { $0.parent == nil }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        return tops.flatMap { top in
            [top] + zones.filter { $0.parent == top.id }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        }
    }

    func subZones(of id: UUID) -> [Zone] {
        zones.filter { $0.parent == id }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// The zone and its sub-zones.
    func deep(_ id: UUID) -> [UUID] { [id] + zones.filter { $0.parent == id }.map(\.id) }

    /// A zone's terminals, the busiest first: waiting on you, working, an agent that stopped or
    /// sleeps, then plain shells. Each group keeps reading order: top to bottom, left to
    /// right, then pane order.
    func panes(in zone: UUID?) -> [Pane] {
        let mine = reading.filter { $0.zone == zone }
        return mine.indices.sorted { a, b in
            let (ra, rb) = (Self.rank(mine[a]), Self.rank(mine[b]))
            return ra != rb ? ra < rb : a < b
        }.map { mine[$0] }
    }

    static func rank(_ pane: Pane) -> Int {
        switch pane.status {
        case .waiting: 0
        case .working: 1
        // An agent that falls asleep keeps its place: only its status changes.
        case .idle, .asleep: pane.isShell ? 3 : 2
        }
    }

    func card(_ id: UUID) -> Card? { cards.first { $0.id == id } }

    /// The minutes a pane has waited, at least 1, as its card's chip counts them.
    func waitedMinutes(_ pane: Pane, now: Date = Date()) -> Int {
        guard let since = pane.waitingSince else { return 1 }
        return max(1, Int(now.timeIntervalSince(since) / 60))
    }
}

@MainActor
final class WexMenuModel: ObservableObject {
    @Published private(set) var snapshot = WexSnapshot()
    weak var canvas: CanvasController?
    private var timer: Timer?
    private var watch: AnyCancellable?
    /// A scroll view in the canvas window is scrolling: the list waits, so a new snapshot doesn't
    /// redraw every row mid-scroll. It catches up when the scroll ends.
    private var scrolling: Date?
    private var scrolls: [NSObjectProtocol] = []

    init(canvas: CanvasController?) {
        self.canvas = canvas
        for (name, on) in [(NSScrollView.willStartLiveScrollNotification, true), (NSScrollView.didEndLiveScrollNotification, false)] {
            scrolls.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let view = note.object as? NSScrollView, view.window === self.canvas?.window else { return }
                    self.scrolling = on ? Date() : nil
                    // The side menu's own scroll, not the canvas's pan, which has its own rules.
                    if view !== self.canvas?.scrollView {
                        OrcaSmokeClock.held = on
                        WexListModel.liveScroll = on
                    }
                    if !on { self.refresh() }
                }
            })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        watch = CanvasAttention.shared.$byPane.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        // A scroll whose end never came holds the list, and the smoke, no more than 3 seconds.
        if let scrolling {
            if Date().timeIntervalSince(scrolling) < 3 { return }
            self.scrolling = nil
            OrcaSmokeClock.held = false
            WexListModel.liveScroll = false
        }
        guard let canvas else { return }
        let next = Self.snapshot(of: canvas)
        if next != snapshot { snapshot = next }
        // The agents call each other by the names you see here (the zone files' `shown`).
        let names = Dictionary(next.panes.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        if names != canvas.shownNames {
            canvas.shownNames = names
            canvas.writeZoneFiles()
        }
    }

    /// The status the side menu shows for a pane: asleep, else its attention.
    static func status(of pane: UUID) -> WexTheme.Status {
        if let phase = PaneSleep.shared.phase(pane), case .asleep = phase { return .asleep }
        if case .racing = ClaudeRuntime.shared.phases[pane] { return .working }
        switch CanvasAttention.shared.byPane[pane] {
        case .working, .quiet: return .working
        case .needsYou, .failed, .needsPermission: return .waiting
        case .done, nil: return .idle
        }
    }

    static func snapshot(of canvas: CanvasController) -> WexSnapshot {
        var out = WexSnapshot()
        let model = canvas.model
        out.zones = model.zones.map { zone in
            WexSnapshot.Zone(
                id: zone.id, name: zone.name.isEmpty ? "Untitled" : zone.name, color: zone.color, parent: zone.parent,
                frame: zone.frame, folder: zone.folder, brief: zone.brief, prefix: model.ticketPrefix(ofZone: zone.id),
                manager: zone.manager)
        }
        out.tickets = canvas.tickets.compactMap { ticket in
            ticket.key.map {
                WexSnapshot.Ticket(key: $0, title: ticket.summary, state: ticket.state, zone: ticket.zone, pane: ticket.agentPane)
            }
        }
        let titles = OrcaRowTitles.shared
        for card in canvas.cards {
            guard let frame = model.card(card.id)?.frame else { continue }
            let zone = model.zone(for: frame)
            // The card's own panes, as its split tree has them; a stack's helpers aren't rows.
            let rows = WexSnapshot.mainPanes(of: card)
            var panes: [WexSnapshot.Pane] = []
            for (index, pane) in rows.enumerated() {
                let status = status(of: pane.id)
                let agent = OrcaStack.agent(in: pane)
                let name = PaneName.of(pane, canvas: canvas, rows: titles.rows)
                panes.append(WexSnapshot.Pane(
                    id: pane.id, card: card.id, index: index, name: name, status: status,
                    isShell: agent == nil, agent: agent,
                    // The card's clock, so the row's age and the card's chip agree.
                    waitingSince: status == .waiting ? CanvasAttention.shared.waitingSince(pane.id) : nil,
                    job: OrcaRowTitles.shown(titles.rows[pane.id.uuidString]?.job), zone: zone))
            }
            out.cards.append(WexSnapshot.Card(id: card.id, frame: frame, panes: panes))
            if card === canvas.focusedCard {
                out.focusedCard = card.id
                out.focusedPane = card.focusedSurface?.id
            }
        }
        return out
    }
}

extension WexSnapshot {
    /// A card's own terminals: its split tree's panes without the helpers stacked on it.
    @MainActor
    static func mainPanes(of card: CardController) -> [Ghostty.SurfaceView] {
        let panes = Array(card.surfaceTree)
        let parents = SpawnCap.shared.parents
        let ids = Set(panes.map(\.id.uuidString))
        return panes.filter { parents[$0.id.uuidString].map(ids.contains) != true }
    }
}

extension CanvasController {
    /// The side menu's pan: `rect`'s center to the view's center, zoom and focus unchanged,
    /// gliding .45s.
    func wexPan(to rect: CGRect) {
        let zoom = (glide?.to ?? currentView).zoom
        glide(to: CanvasView(center: CGPoint(x: rect.midX, y: rect.midY), zoom: zoom))
    }

    /// The side menu's pan to a card.
    func wexPan(toCard id: UUID) {
        guard let frame = model.card(id)?.frame else { return }
        wexPan(to: frame)
    }
}
