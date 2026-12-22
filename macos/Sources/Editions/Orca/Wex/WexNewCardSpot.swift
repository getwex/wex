import CoreGraphics

/// Where "New agent in …" puts its card (the artifact's `freeSpot` and `newAgent`).
extension CanvasModel {
    /// The first spot on a 40pt grid, 40 in from the zone's edges, 20 clear of every card and of
    /// the zone's sub-zones.
    func wexFreeSpot(in zone: CanvasZone, size: CGSize) -> CGRect? {
        let pad: CGFloat = 40, gap: CGFloat = 20, step: CGFloat = 40
        let obstacles = cards.map(\.frame) + zones.filter { $0.parent == zone.id }.map(\.frame)
        let area = zone.frame
        var y = area.minY + pad
        while y + size.height <= area.maxY - pad {
            var x = area.minX + pad
            while x + size.width <= area.maxX - pad {
                let room = CGRect(x: x - gap, y: y - gap, width: size.width + 2 * gap, height: size.height + 2 * gap)
                if !obstacles.contains(where: { room.minX < $0.maxX && $0.minX < room.maxX && room.minY < $0.maxY && $0.minY < room.maxY }) {
                    return CGRect(origin: CGPoint(x: x, y: y), size: size)
                }
                x += step
            }
            y += step
        }
        return nil
    }

    /// A full zone grows down by the card and 40 more; the zones and cards below it (across its
    /// width) move down as much, and its project grows to hold it. The card's spot, or nil, and
    /// nothing changes, when that breaks the zone rules.
    mutating func wexGrowDown(_ id: UUID, toHold size: CGSize) -> CGRect? {
        guard let zone = zone(id) else { return nil }
        let bottom = zone.frame.maxY, drop = size.height + 40
        let spot = CGRect(origin: CGPoint(x: zone.frame.minX + 40, y: bottom), size: size)
        let below = { (r: CGRect) in r.minY >= bottom - 1 && r.minX < zone.frame.maxX && r.maxX > zone.frame.minX }
        var next = self
        let movers = Set(zones.filter { $0.id != id && below($0.frame) }.map(\.id))
        // shiftZones takes a project's domains along: name only the zones whose parent stays.
        let leads = movers.filter { mover in zones.first { $0.id == mover }?.parent.map { !movers.contains($0) } ?? true }
        if !leads.isEmpty, !next.shiftZones(leads, by: CGSize(width: 0, height: drop)) { return nil }
        for card in cards where below(card.frame) {
            next.setFrame(card.frame.offsetBy(dx: 0, dy: drop), of: card.id)
        }
        // Outermost first: a project must hold its grown domain.
        var chain: [UUID] = []
        var current: UUID? = id
        while let at = current { chain.insert(at, at: 0); current = next.zone(at)?.parent }
        for at in chain {
            guard let frame = next.zone(at)?.frame else { return nil }
            var grown = frame
            grown.size.height = max(frame.height, spot.maxY + 40 - frame.minY)
            if grown != frame, !next.setZoneFrame(grown, of: at) { return nil }
        }
        self = next
        return spot
    }
}
