import AppKit
import Combine
import SwiftUI

/// The side menu's terminal list: grouped by zone or by status, a zone's page, what's selected and
/// folded. A click on a terminal's row selects it, ⇧-click the rows up to it, and a double-click pans
/// the canvas to its card, zoom and focus unchanged (the artifact's `render`, `jump`, `openZone`).
@MainActor
final class WexListModel: ObservableObject {
    enum Mode { case zone, status }

    enum Selection: Hashable {
        case pane(UUID)
        case zone(UUID)
    }

    let model: WexMenuModel
    @Published var mode = Mode.zone
    @Published private(set) var page: UUID?
    @Published var selection: Selection?
    /// The terminals picked by clicks in the side menu; `selection` is where a ⇧-click's range starts.
    @Published private(set) var picked: Set<UUID> = []
    @Published private(set) var folded: Set<String>
    /// The terminals whose pages show under their rows.
    @Published private(set) var expanded: Set<UUID>
    /// The terminals showing all their pages, not just the first `WexMorePages.shown`; until Wex quits.
    @Published var allPages: Set<UUID> = []
    /// The order zones are listed in, as dragged by their headers; a zone not in it follows by name.
    @Published private(set) var zoneOrder: [UUID]
    /// A zone header being dragged: which, and where the pointer started and is, in the zone list.
    @Published var zoneDrag: ZoneDrag?
    /// Each zone group's frame in the zone list, as last laid out.
    var zoneFrames: [UUID: CGRect] = [:]
    /// The row under the pointer: its fill, and the hairlines beside it hidden.
    @Published var hovered: String?
    /// The side menu is in a swipe or its glide, as its scroll view says.
    static var liveScroll = false
    /// The list is scrolling: in a swipe or its glide, or the event being handled turns the wheel.
    /// The hover changes a swipe brings come as their own events, so the swipe is what tells.
    static var scrolling: Bool { liveScroll || NSApp.currentEvent?.type == .scrollWheel }
    /// The row the keyboard is on: the hairlines beside it hidden, as beside a hovered row.
    @Published var keyFocused: String?
    /// The page's slide in (.18s, 18pt): where it starts, then back to 0.
    @Published private(set) var slideX: CGFloat = 0
    @Published private(set) var slideOpacity: Double = 1
    /// The git branch of each zone folder read so far.
    @Published private(set) var branches: [String: String] = [:]
    /// A row to scroll into view: the canvas focused its pane, or Jump went there.
    @Published var reveal: String?
    /// The zone page's agent menu is open; a click anywhere else closes it.
    @Published var recipesOpen = false
    /// The agent menu's bounds in the side menu: a mouse-down outside them closes it, and the
    /// click goes on to whatever is under it.
    var recipesRect: CGRect = .zero
    /// The search panel's close, for ⌃⌘J, and the canvas's toast.
    var closeAsk: () -> Void = {}
    var toast: (String) -> Void = { _ in }
    private var lastJump: UUID?
    private var watch: AnyCancellable?
    private var clicks: Any?
    private static let foldedKey = "WexListFolded"
    private static let expandedKey = "WexListExpanded"
    private static let zoneOrderKey = "WexListZoneOrder"
    /// A page row clicked: it opens over the window.
    var openPage: (WexPages.Page) -> Void = { _ in }

    init(model: WexMenuModel) {
        self.model = model
        folded = Set(UserDefaults.standard.stringArray(forKey: Self.foldedKey) ?? [])
        expanded = Set((UserDefaults.standard.stringArray(forKey: Self.expandedKey) ?? []).compactMap(UUID.init(uuidString:)))
        zoneOrder = (UserDefaults.standard.stringArray(forKey: Self.zoneOrderKey) ?? []).compactMap(UUID.init(uuidString:))
    }

    struct ZoneDrag: Equatable {
        let zone: UUID
        let start: CGFloat
        var y: CGFloat
    }

    /// A place a dragged zone can drop: before the `index`th of its siblings, at `y` in the list.
    struct ZoneGap: Equatable, Identifiable {
        let index: Int
        let y: CGFloat
        let minX: CGFloat
        let width: CGFloat
        var id: Int { index }
    }

    /// `zones` in the dragged order, the ones never dragged after them by name.
    static func ordered(_ zones: [WexSnapshot.Zone], by order: [UUID]) -> [WexSnapshot.Zone] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return zones.sorted { a, b in
            switch (rank[a.id], rank[b.id]) {
            case let (x?, y?): x < y
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): WexSnapshot.byName(a, b)
            }
        }
    }

    func ordered(_ zones: [WexSnapshot.Zone]) -> [WexSnapshot.Zone] { Self.ordered(zones, by: zoneOrder) }

    /// The zones listed beside `zone`, itself included, in their order: the top ones, or its
    /// parent's sub-zones. Only zones with terminals are listed.
    func siblings(of zone: UUID, in snapshot: WexSnapshot) -> [UUID] {
        let parent = snapshot.zone(zone)?.parent
        return ordered(snapshot.zones.filter { $0.parent == parent && snapshot.hasTerminals($0.id) }).map(\.id)
    }

    /// `order` with `zone` moved to `index` among `siblings` (counted without it).
    static func moved(_ zone: UUID, to index: Int, among siblings: [UUID], order: [UUID]) -> [UUID] {
        var placed = siblings.filter { $0 != zone }
        placed.insert(zone, at: min(max(index, 0), placed.count))
        let set = Set(siblings)
        return order.filter { !set.contains($0) } + placed
    }

    /// Where `zone` can drop: the gaps around its siblings, but not the two beside it.
    func gaps(for zone: UUID, in snapshot: WexSnapshot) -> [ZoneGap] {
        let ids = siblings(of: zone, in: snapshot)
        let frames = ids.compactMap { zoneFrames[$0] }
        guard frames.count == ids.count, let first = frames.first, let last = frames.last,
              let own = ids.firstIndex(of: zone) else { return [] }
        return (0...ids.count).compactMap { index in
            guard index != own, index != own + 1 else { return nil }
            let y = index == 0 ? first.minY - 3 : index == ids.count ? last.maxY + 3
                : (frames[index - 1].maxY + frames[index].minY) / 2
            return ZoneGap(index: index, y: y, minX: first.minX, width: first.width)
        }
    }

    /// The gap nearest the pointer while `zone` is dragged.
    func chosenGap(in snapshot: WexSnapshot) -> ZoneGap? {
        guard let drag = zoneDrag else { return nil }
        return gaps(for: drag.zone, in: snapshot).min { abs($0.y - drag.y) < abs($1.y - drag.y) }
    }

    func dragZone(_ zone: UUID, start: CGFloat, at y: CGFloat) {
        if zoneDrag?.zone == zone { zoneDrag?.y = y } else { zoneDrag = ZoneDrag(zone: zone, start: start, y: y) }
    }

    /// The drag ended: the zone moves to the gap nearest the pointer.
    func dropZone() {
        let snapshot = model.snapshot
        defer { zoneDrag = nil }
        guard let drag = zoneDrag, let gap = chosenGap(in: snapshot),
              let own = siblings(of: drag.zone, in: snapshot).firstIndex(of: drag.zone) else { return }
        moveZone(drag.zone, to: gap.index > own ? gap.index - 1 : gap.index)
    }

    /// Zone `zone` to `index` among its siblings (counted without it), as the list keeps it.
    func moveZone(_ zone: UUID, to index: Int) {
        let siblings = siblings(of: zone, in: model.snapshot)
        zoneOrder = Self.moved(zone, to: index, among: siblings, order: zoneOrder)
        UserDefaults.standard.set(zoneOrder.map(\.uuidString), forKey: Self.zoneOrderKey)
    }

    /// One place up (-1) or down (+1), for VoiceOver and the keyboard.
    func nudgeZone(_ zone: UUID, by step: Int) {
        let siblings = siblings(of: zone, in: model.snapshot)
        guard let own = siblings.firstIndex(of: zone) else { return }
        moveZone(zone, to: own + step)
    }

    deinit { if let clicks { NSEvent.removeMonitor(clicks) } }

    var canvas: CanvasController? { model.canvas }

    /// The selected row follows the canvas: a card clicked, or a pane given the keyboard, selects
    /// its pane's row.
    func attach() {
        guard watch == nil, let canvas else { return }
        watch = canvas.sidebar.$focusedSurfaceID.dropFirst().removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.followCanvas() }
        }
        // A click on the card already focused changes no focus, and still selects its row.
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let canvas = self.canvas, event.window === canvas.window,
                  let content = canvas.window?.contentView as? WexCanvasContent, !canvas.orcaPopupCovers(event.locationInWindow),
                  let surface = Optional(content.surface),
                  surface.bounds.contains(surface.convert(event.locationInWindow, from: nil)) else { return event }
            DispatchQueue.main.async {
                self.recipesOpen = false
                self.followCanvas()
            }
            return event
        }
    }

    private func followCanvas() {
        picked = []
        model.refresh()
        guard let card = canvas?.focusedCard, let focused = card.focusedSurface?.id else { return }
        // A helper has no row: its card's main terminal's is selected.
        let panes = model.snapshot.card(card.id)?.panes ?? []
        guard let pane = panes.contains(where: { $0.id == focused }) ? focused : panes.first?.id else { return }
        selection = .pane(pane)
        reveal = "p" + pane.uuidString
    }

    func setMode(_ next: Mode) {
        mode = next
        page = nil
        recipesOpen = false
    }

    func toggleFold(_ key: String) {
        if folded.contains(key) { folded.remove(key) } else { folded.insert(key) }
        UserDefaults.standard.set(Array(folded), forKey: Self.foldedKey)
    }

    func toggleExpand(_ pane: UUID) {
        if expanded.contains(pane) { expanded.remove(pane) } else { expanded.insert(pane) }
        UserDefaults.standard.set(expanded.map(\.uuidString), forKey: Self.expandedKey)
    }

    /// A terminal showed a page: the zone that holds it unfolds. Its other pages stay folded: the
    /// new one shows under it anyway, as a new page does.
    func unfoldZone(of pane: UUID) {
        let snapshot = model.snapshot
        let zone = snapshot.panes.first { $0.id == pane }?.zone
        for id in [zone, snapshot.zone(zone)?.parent].compactMap({ $0 }) where folded.contains(id.uuidString) {
            toggleFold(id.uuidString)
        }
    }

    /// A click on a terminal's row: selects it, a second one goes to it, and with ⇧ every row from
    /// the selected one to it.
    func click(pane id: UUID, event: NSEvent? = NSApp.currentEvent) {
        // A right-click, or a ⌃-click, opens the row's menu: what's picked stays.
        if let event, [.rightMouseDown, .rightMouseUp].contains(event.type) || event.modifierFlags.contains(.control) { return }
        let mouse = event.flatMap { [.leftMouseDown, .leftMouseUp].contains($0.type) ? $0 : nil }
        if mouse?.modifierFlags.contains(.shift) == true, case .pane(let from) = selection {
            let range = Self.range(from: from, to: id, in: shownPanes)
            if !range.isEmpty {
                picked = Set(range)
                recipesOpen = false
                return
            }
        }
        if mouse?.clickCount == 2 { activate(pane: id) } else { select(pane: id) }
    }

    private func select(pane id: UUID) {
        selection = .pane(id)
        picked = [id]
        recipesOpen = false
    }

    /// The rows from one to the other, both included, whichever is on top; none if either isn't shown.
    static func range(from: UUID, to: UUID, in rows: [UUID]) -> ArraySlice<UUID> {
        guard let a = rows.firstIndex(of: from), let b = rows.firstIndex(of: to) else { return [] }
        return rows[min(a, b)...max(a, b)]
    }

    /// The terminals' rows as listed now, top to bottom. A folded zone's aren't, nor is the
    /// Captain's, so a range never closes it.
    var shownPanes: [UUID] {
        let snapshot = model.snapshot
        let panes: [WexSnapshot.Pane] = if let zone = snapshot.zone(page) {
            snapshot.panes(in: zone.id)
        } else if mode == .status {
            WexTheme.Status.allCases.flatMap(snapshot.panes(with:))
        } else {
            ordered(snapshot.zones.filter { $0.parent == nil }).flatMap { shownPanes(in: $0, of: snapshot) } + snapshot.panes(in: nil)
        }
        return panes.map(\.id).filter { !OrcaCaptain.shared.isCaptain($0) }
    }

    private func shownPanes(in zone: WexSnapshot.Zone, of snapshot: WexSnapshot) -> [WexSnapshot.Pane] {
        guard !folded.contains(zone.id.uuidString) else { return [] }
        return snapshot.panes(in: zone.id) + ordered(snapshot.subZones(of: zone.id)).flatMap { shownPanes(in: $0, of: snapshot) }
    }

    /// What a right-click on a terminal's row acts on: every picked row still listed if it's one of
    /// them, else that terminal alone.
    func targets(of id: UUID) -> [UUID] {
        picked.count > 1 && picked.contains(id) ? shownPanes.filter(picked.contains) : [id]
    }

    /// Goes to a terminal: selects it, pans to its card, and flashes the whole card.
    func activate(pane id: UUID) {
        select(pane: id)
        guard let canvas, let card = model.snapshot.panes.first(where: { $0.id == id })?.card else { return }
        canvas.wexPan(toCard: card)
        canvas.wexFlash(card: card)
    }

    /// A zone's header or row: selects it, pans to the zone and flashes its edge.
    func activate(zone id: UUID) {
        selection = .zone(id)
        picked = []
        recipesOpen = false
        guard let frame = model.snapshot.zone(id)?.frame else { return }
        canvas?.wexPan(to: frame)
        canvas?.wexFlash(zone: id)
    }

    /// › on a zone: its page slides in.
    func open(zone id: UUID) {
        page = id
        recipesOpen = false
        slide(from: 18)
        activate(zone: id)
        loadBranch(of: id)
    }

    /// ‹ on a page: to its parent's page, or home.
    func back() {
        page = model.snapshot.zone(page)?.parent
        recipesOpen = false
        slide(from: -18)
    }

    /// ⌃⌘J: the next terminal waiting on you, in the app's order (needs permission, failed, then the
    /// oldest wait), round and round. The canvas pans there and its row is selected.
    func jump() {
        closeAsk()
        guard let canvas else { return }
        model.refresh()
        let panes = Set(model.snapshot.panes.map(\.id))
        // The first jump goes to the head of the order, wherever the focus is.
        guard let id = CanvasAttention.shared.next(after: lastJump, among: panes) else { return }
        lastJump = id
        if canvas.window?.isVisible != true { canvas.showWindow(nil) }
        activate(pane: id)
        reveal = "p" + id.uuidString
    }

    /// The zone page's "New agent in …": `recipe` started in a new card in the zone.
    func newAgent(_ recipe: AgentRecipe, in zone: UUID) {
        guard let canvas else { return }
        let before = Set(canvas.cards.map(\.id))
        canvas.newAgent(recipe, inZone: zone)
        guard let card = canvas.cards.first(where: { !before.contains($0.id) }) else { return }
        canvas.wexPan(toCard: card.id)
        canvas.wexFlash(card: card.id)
        if let name = model.snapshot.zone(zone)?.name { toast("\(recipe.name) started in \(name)") }
    }

    func branch(of zone: UUID) -> String? {
        canvas?.model.startFolder(ofZone: zone).flatMap { branches[$0] }
    }

    /// The zone's folder, as the page shows it.
    func folder(of zone: UUID) -> String? {
        canvas?.model.startFolder(ofZone: zone).map { ($0 as NSString).abbreviatingWithTildeInPath }
    }

    private func loadBranch(of zone: UUID) {
        guard let folder = canvas?.model.startFolder(ofZone: zone) else { return }
        Task.detached(priority: .userInitiated) {
            let out = Git.run(["symbolic-ref", "--short", "HEAD"], in: folder, timeout: 3)
                ?? Git.run(["rev-parse", "--short", "HEAD"], in: folder, timeout: 3)
            let branch = out?.trimmingCharacters(in: .whitespacesAndNewlines)
            await MainActor.run { [weak self] in
                guard let self, let branch, !branch.isEmpty, self.branches[folder] != branch else { return }
                self.branches[folder] = branch
            }
        }
    }

    private func slide(from offset: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        slideX = offset
        slideOpacity = 0
        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.18)) {
                self.slideX = 0
                self.slideOpacity = 1
            }
        }
    }
}

/// The Zone/Status switch and the terminals, grouped by zone or by status, or a zone's page.
struct WexTerminalList: View {
    @ObservedObject var state: WexSideMenuState

    var body: some View {
        WexListBody(list: state.list, model: state.model)
    }
}

private struct WexListBody: View {
    @ObservedObject var list: WexListModel
    @ObservedObject var model: WexMenuModel
    private static let top = "wexListTop"

    var body: some View {
        VStack(spacing: 0) {
            WexGroupBySwitch(list: list)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    content
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.top, 4)
                        .padding(.bottom, 16)
                        .id(Self.top)
                        .offset(x: list.slideX)
                        .opacity(list.slideOpacity)
                }
                .onChange(of: list.reveal) { key in
                    guard let key else { return }
                    list.reveal = nil
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(key) }
                }
                // A zone's page opens, or Back leaves it, at the top of the list.
                .onChange(of: list.page) { _ in proxy.scrollTo(Self.top, anchor: .top) }
            }
        }
        .onAppear { list.attach() }
    }

    @ViewBuilder private var content: some View {
        let snapshot = model.snapshot
        if let page = list.page, let zone = snapshot.zone(page) {
            WexZonePage(list: list, snapshot: snapshot, zone: zone)
        } else if list.mode == .status {
            WexStatusList(list: list, snapshot: snapshot)
        } else {
            WexZoneList(list: list, snapshot: snapshot)
        }
    }
}

/// The list's bar, one rail as wide as the search field: Zone | Status as icons, the chosen one on a
/// sliding thumb (neither on a zone's page); in the middle a word for what's under the pointer; at
/// the right, Archive, which archives every terminal's done and stale pages, with their count.
private struct WexGroupBySwitch: View {
    @ObservedObject var list: WexListModel
    @ObservedObject private var pages = WexPages.shared
    @State private var hover: Target?
    @State private var cleaned: Int?
    @State private var bounce = 0
    @Namespace private var thumb

    private enum Target { case zone, status, archive }

    var body: some View {
        let count = pages.cleanableCount
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                segment(.zone, symbol: "square.grid.2x2", help: "Group by zone")
                segment(.status, symbol: "checklist", help: "Group by status")
            }
            readout(count: count)
            Rectangle().fill(WexTheme.hairline).frame(width: 1, height: 15).padding(.horizontal, 3)
            archive(count: count)
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8, style: .circular).fill(WexTheme.background))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
        .padding(.top, 2)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func segment(_ mode: WexListModel.Mode, symbol: String, help: String) -> some View {
        let on = list.mode == mode && list.page == nil
        let target: Target = mode == .zone ? .zone : .status
        let choose = {
            if !on { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) { list.setMode(mode) }
        }
        return Button(action: choose) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on || hover == target ? WexTheme.textPrimary : WexTheme.textSecondary)
                .frame(width: 32, height: 23)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 5.5, style: .circular).fill(WexTheme.surfaceRaised)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    } else if hover == target {
                        RoundedRectangle(cornerRadius: 5.5, style: .circular).fill(WexTheme.surfaceRaised.opacity(0.5))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(WexPressStyle())
        .backport.pointerStyle(.link)
        .onHover { inside in withAnimation(.easeOut(duration: 0.14)) { hover = inside ? target : hover == target ? nil : hover } }
        .modifier(WexKeyFocus(radius: 5.5) { choose() })
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func readout(count: Int) -> some View {
        let (text, color): (String, Color) = if let cleaned {
            ("\(cleaned) archived", WexTheme.success)
        } else {
            switch hover {
            case .zone: ("Group by zone", WexTheme.textSecondary)
            case .status: ("Group by status", WexTheme.textSecondary)
            case .archive: (count == 0 ? "Nothing to clean" : "Archive \(count) done", WexTheme.textSecondary)
            case nil: (list.mode == .zone ? "Zones" : "Status", WexTheme.textSecondary.opacity(0.6))
            }
        }
        return Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.14), value: text)
    }

    private func archive(count: Int) -> some View {
        let dim = count == 0 && cleaned == nil
        let go = {
            guard count > 0 else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            let went = pages.cleanAll()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                bounce += 1
                cleaned = went
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation(.easeOut(duration: 0.2)) { cleaned = nil }
            }
        }
        return Button(action: go) {
            HStack(spacing: 5) {
                Image(systemName: cleaned == nil ? "archivebox" : "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .symbolEffect(.bounce, value: bounce)
                if cleaned == nil, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(WexTheme.textPrimary)
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(Capsule().fill(hover == .archive ? Color(losttyHex: 0x2E2A36) : WexTheme.surfaceRaised))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .foregroundStyle(cleaned != nil ? WexTheme.success
                : count > 0 || hover == .archive ? WexTheme.textPrimary : WexTheme.textSecondary)
            .opacity(dim ? 0.38 : 1)
            .padding(.horizontal, 7)
            .frame(height: 23)
            .background(RoundedRectangle(cornerRadius: 5.5, style: .circular)
                .fill(hover == .archive && !dim ? WexTheme.surfaceRaised : .clear))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: count)
        }
        .buttonStyle(WexPressStyle())
        .disabled(dim)
        .backport.pointerStyle(dim ? nil : .link)
        .onHover { inside in withAnimation(.easeOut(duration: 0.14)) { hover = inside ? .archive : hover == .archive ? nil : hover } }
        .modifier(WexKeyFocus(radius: 5.5) { go() })
        .help(count == 0 ? "Nothing to clean" : "Archive done and stale pages")
        .accessibilityLabel(count == 0 ? "Nothing to clean" : "Archive \(count) done or stale pages")
    }
}

/// Pressed in a little.
private struct WexPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Zone mode: each project with its terminals and its sub-zones nested inside, then the
/// terminals in no zone as plain rows, with no group of their own.
private struct WexZoneList: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(list.ordered(snapshot.zones.filter { $0.parent == nil && snapshot.hasTerminals($0.id) })) { zone in
                WexZoneBlock(list: list, snapshot: snapshot, zone: zone)
            }
            let loose = snapshot.panes(in: nil)
            if !loose.isEmpty {
                WexRowRun(list: list, keys: loose.map(WexPaneRow.key)) { index, rule in
                    WexPaneRow(list: list, snapshot: snapshot, pane: loose[index], rule: rule)
                }
            }
        }
        .coordinateSpace(name: WexZoneFrames.space)
        .onPreferenceChange(WexZoneFrames.self) { list.zoneFrames = $0 }
        .overlay(alignment: .topLeading) { WexZoneDropSlots(list: list, snapshot: snapshot) }
        // The first group's 4pt margin and the last one's 6pt (the list adds 4 and 16 to both).
        .padding(.top, 4)
        .padding(.bottom, 6)
        .padding(.horizontal, 8)
    }
}

/// Status mode: Waiting on you, Working, Idle, Asleep, each with its count; the longest wait
/// first, the rest by zone then reading order; each row with its zone's square at the right.
private struct WexStatusList: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(WexTheme.Status.allCases, id: \.self) { status in
                let panes = snapshot.panes(with: status)
                if !panes.isEmpty {
                    Text("\(status.title) · \(panes.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(WexTheme.textSecondary)
                        .frame(height: 14.85)
                        .offset(y: -0.5)
                        .padding(EdgeInsets(top: 9, leading: 16, bottom: 3, trailing: 16))
                    WexRowRun(list: list, keys: panes.map(WexPaneRow.key)) { index, rule in
                        let pane = panes[index]
                        WexPaneRow(list: list, snapshot: snapshot, pane: pane, rule: rule,
                                   trailing: status == .waiting ? .minutes : .none, showsZone: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 1)
                    .padding(.bottom, 1)
                }
            }
        }
    }
}

extension WexSnapshot {
    static func byName(_ a: Zone, _ b: Zone) -> Bool { a.name.localizedCompare(b.name) == .orderedAscending }

    /// Status mode's rows for a status: the longest wait first, the rest by zone then reading order.
    func panes(with status: WexTheme.Status) -> [Pane] {
        let panes = reading.filter { $0.status == status }
        if status == .waiting {
            return panes.sorted { ($0.waitingSince ?? .distantFuture) < ($1.waitingSince ?? .distantFuture) }
        }
        let name = { (pane: Pane) in zone(pane.zone)?.name }
        let indexed = Array(panes.enumerated())
        return indexed.sorted { lhs, rhs in
            let (a, b) = (name(lhs.element), name(rhs.element))
            if (a == nil) != (b == nil) { return a != nil }
            if let a, let b, a != b { return a.localizedCompare(b) == .orderedAscending }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}
