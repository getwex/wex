#if os(macOS)
import AppKit

extension CanvasController {
    /// The zoom changed (a pinch): once it holds still for a moment, the
    /// terminals re-render at it.
    func scheduleSettle() {
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.settleZoom() }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + CanvasZoom.settle, execute: work)
    }

    /// ⌃⌘J: the next pane waiting on you, round and round (Orca: needs
    /// permission first, then failed, then oldest wait): its card at 100%
    /// and the pane focused. Nothing, when none is.
    func jump() {
        // wex: the side menu pans there, zoom and focus unchanged, and selects its row.
        if let wex = window?.contentView as? WexCanvasContent { return wex.sideMenu.list.jump() }
        let panes = Set(cards.flatMap { $0.surfaceTree.map(\.id) })
        guard let id = CanvasAttention.shared.next(after: focusedCard?.focusedSurface?.id, among: panes),
              let card = cards.first(where: { $0.surfaceTree.contains { $0.id == id } }),
              let surface = card.surfaceTree.first(where: { $0.id == id })
        else { return }
        if window?.isVisible != true { showWindow(nil) }
        zoom(to: card)
        card.focusSurface(surface)
    }

    /// The cards whose terminals wait on you, oldest first, for the arrows
    /// at the canvas's edges; none unless Notifications is set to Arrows.
    /// A helper's wait shows on its royal's arrow, as a count.
    func arrowTargets() -> [CanvasArrows.Target] {
        guard NotificationPreferences.shared.showsArrows else { return [] }
        let open = Set(cards.flatMap { $0.surfaceTree.map(\.id) })
        let royals = CanvasArrows.royals(waits.order, parents: SpawnCap.shared.parents, open: open)
        return royals.compactMap { pane, helpers in
            guard ClaudeRuntime.shared.waits[pane] == .permission || !isMuted(pane: pane) else { return nil }
            var target = arrowTarget(pane)
            target?.helpers = helpers
            return target
        }
    }

    /// The arrow for pane `pane`: its card's frame, name and title.
    private func arrowTarget(_ pane: UUID) -> CanvasArrows.Target? {
        guard let card = cards.first(where: { $0.surfaceTree.contains { $0.id == pane } }),
              let frame = model.card(card.id)?.frame else { return nil }
        if !LosttyEdition.current.isCore, let surface = card.surfaceTree.first(where: { $0.id == pane }) {
            // Orca: the arrow says what the card's header says for that terminal.
            return CanvasArrows.Target(pane: pane, frame: frame, name: nil,
                                       title: OrcaStack.title(of: surface, canvas: self),
                                       tint: zoneTint(of: frame))
        }
        let title = headerTitle(ofPane: pane)
        return CanvasArrows.Target(pane: pane, frame: frame, name: title?.agent,
                                   title: title?.topic,
                                   tint: zoneTint(of: frame))
    }

    /// The cards holding `panes` flash twice: you've reached the one its
    /// arrow pointed at.
    func flashArrival(_ panes: [UUID]) {
        let ids = Set(panes)
        for card in cards where card.surfaceTree.contains(where: { ids.contains($0.id) }) {
            (view(card.id) as? CardView)?.flashArrival(tint: model.card(card.id).flatMap { zoneTint(of: $0.frame) })
        }
    }

    /// The color of the zone `frame` is in; nil outside every zone.
    func zoneTint(of frame: CGRect) -> NSColor? {
        model.zone(for: frame).flatMap { model.zone($0) }?.color.tint
    }

    /// The colour of the zone pane `pane`'s card is in; nil outside every zone.
    func zoneColor(ofPane pane: UUID) -> CanvasZone.Color? {
        cards.first { $0.surfaceTree.contains { $0.id == pane } }
            .flatMap { model.card($0.id) }.flatMap { model.zone(for: $0.frame) }.flatMap { model.zone($0) }?.color
    }

    /// Clicking an arrow: its card at 100%, the waiting pane focused.
    func goToWaiting(_ pane: UUID) {
        guard let card = cards.first(where: { $0.surfaceTree.contains { $0.id == pane } }),
              let surface = card.surfaceTree.first(where: { $0.id == pane }) else { return }
        zoom(to: card)
        card.focusSurface(surface)
    }

    /// ⌃⌥⌘ + arrows: focus the nearest terminal card that way, panning to
    /// show it.
    func moveFocus(_ direction: CanvasModel.Direction) {
        guard let from = focusedCard, let id = model.neighbor(of: from.id, direction, among: Set(cards.map(\.id))),
              let card = cards.first(where: { $0.id == id })
        else { return }
        reveal(card)
        focus(card)
    }
}
#endif
