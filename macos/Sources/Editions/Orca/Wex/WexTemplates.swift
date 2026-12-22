import SwiftUI

/// A way to lay out the canvas: where every zone and terminal goes. Only positions and zone sizes
/// change; every zone and card stays.
enum WexTemplate: String, CaseIterable, Identifiable {
    case rows, columns, grid

    var id: String { rawValue }

    var name: String {
        switch self {
        case .rows: "Rows"
        case .columns: "Columns"
        case .grid: "Grid"
        }
    }

    var blurb: String {
        switch self {
        case .rows: "A zone per row, terminals left to right"
        case .columns: "A zone per column, terminals top to bottom"
        case .grid: "Zones as boxes, terminals in a grid"
        }
    }

    var symbol: String {
        switch self {
        case .rows: "rectangle.grid.1x2"
        case .columns: "rectangle.split.3x1"
        case .grid: "square.grid.2x2"
        }
    }

    /// How the zones are placed, and the terminals inside each.
    fileprivate var outer: WexArrangement.Flow {
        switch self {
        case .rows: .column
        case .columns: .row
        case .grid: .grid
        }
    }

    fileprivate var inner: WexArrangement.Flow {
        switch self {
        case .rows: .row
        case .columns: .column
        case .grid: .grid
        }
    }
}

/// Where a template puts everything, worked out on the model alone: the zones and card frames as
/// a snapshot the canvas applies (and Undo puts back).
enum WexArrangement {
    static let cardGap: CGFloat = 24
    static let zoneGap: CGFloat = 80

    enum Flow { case row, column, grid }

    /// A zone and what's in it, or a card, sized and laid out relative to its own top-left.
    private struct Block {
        var size: CGSize
        /// Where each card and zone in it goes, from the block's top-left.
        var cards: [UUID: CGRect] = [:]
        var zones: [UUID: CGRect] = [:]

        func moved(by offset: CGPoint) -> Block {
            var block = self
            block.cards = cards.mapValues { $0.offsetBy(dx: offset.x, dy: offset.y) }
            block.zones = zones.mapValues { $0.offsetBy(dx: offset.x, dy: offset.y) }
            return block
        }
    }

    /// `template` over the whole canvas, or over zone `scope` alone (a domain's project). nil when
    /// there's nothing to arrange, or zone `scope` can't grow to fit without covering another.
    static func arrange(_ model: CanvasModel, _ template: WexTemplate, scope: UUID? = nil) -> CanvasZoneSnapshot? {
        guard !model.cards.isEmpty || !model.zones.isEmpty else { return nil }
        let project = scope.flatMap { model.zone($0) }.map { $0.parent ?? $0.id }
        let projects = project.map { [$0] } ?? model.zones.filter { $0.parent == nil }.sorted(by: byName).map(\.id)
        var units = projects.compactMap { zone($0, in: model, flow: template.inner) }
        if project == nil {
            let loose = readingOrder(model.cards.filter { model.zone(for: $0.frame) == nil })
            if !loose.isEmpty { units.append(flowed(loose.map(card), template.inner, gap: cardGap)) }
        }
        guard !units.isEmpty else { return nil }
        let start = project.flatMap { model.zone($0)?.frame.origin } ?? origin(of: model)
        let laid = flowed(units, template.outer, gap: zoneGap).moved(by: start)

        var zones = model.zones
        for index in zones.indices { if let frame = laid.zones[zones[index].id] { zones[index].frame = frame } }
        let after = CanvasZoneSnapshot(zones: zones, frames: laid.cards, ticketZones: [:])
        return keepsTheRules(after, in: model) ? after : nil
    }

    /// Where the arrangement starts: the top-left of everything there is now.
    private static func origin(of model: CanvasModel) -> CGPoint {
        let all = model.cards.map(\.frame) + model.zones.map(\.frame)
        return all.dropFirst().reduce(all[0]) { $0.union($1) }.origin
    }

    /// Zone `id` as a block: its own terminals in reading order, then its domains by name, laid
    /// out by `flow`, with room round them and its label above. Empty, it keeps its size.
    private static func zone(_ id: UUID, in model: CanvasModel, flow: Flow) -> Block? {
        guard let zone = model.zone(id) else { return nil }
        let own = readingOrder(model.cards.filter { model.zone(for: $0.frame) == id }).map(card)
        let domains = model.zones.filter { $0.parent == id }.sorted(by: byName)
            .compactMap { self.zone($0.id, in: model, flow: flow) }
        let items = own + domains
        let side = CanvasModel.zoneMargin
        let top = CanvasModel.projectLabelBand
        var block = items.isEmpty
            ? Block(size: zone.frame.size)
            : flowed(items, flow, gap: cardGap).moved(by: CGPoint(x: side, y: top))
        if !items.isEmpty { block.size = CGSize(width: block.size.width + 2 * side, height: block.size.height + top + side) }
        block.zones[id] = CGRect(origin: .zero, size: block.size)
        return block
    }

    private static func card(_ card: CanvasModel.Card) -> Block {
        Block(size: card.frame.size, cards: [card.id: CGRect(origin: .zero, size: card.frame.size)])
    }

    /// `items` side by side, one under another, or in a grid as near square as they go.
    private static func flowed(_ items: [Block], _ flow: Flow, gap: CGFloat) -> Block {
        let columns: Int = switch flow {
        case .row: max(items.count, 1)
        case .column: 1
        case .grid: max(Int(Double(items.count).squareRoot().rounded(.up)), 1)
        }
        var widths = [CGFloat](repeating: 0, count: columns)
        var heights = [CGFloat](repeating: 0, count: (items.count + columns - 1) / columns)
        for (index, item) in items.enumerated() {
            widths[index % columns] = max(widths[index % columns], item.size.width)
            heights[index / columns] = max(heights[index / columns], item.size.height)
        }
        var out = Block(size: .zero)
        for (index, item) in items.enumerated() {
            let x = widths.prefix(index % columns).reduce(0) { $0 + $1 + gap }
            let y = heights.prefix(index / columns).reduce(0) { $0 + $1 + gap }
            let placed = item.moved(by: CGPoint(x: x, y: y))
            out.cards.merge(placed.cards) { first, _ in first }
            out.zones.merge(placed.zones) { first, _ in first }
        }
        let total = { (sizes: [CGFloat]) in sizes.reduce(0, +) + gap * CGFloat(max(sizes.count - 1, 0)) }
        out.size = CGSize(width: total(widths), height: total(heights))
        return out
    }

    /// Top to bottom, then left to right, as the side menu lists them.
    private static func readingOrder(_ cards: [CanvasModel.Card]) -> [CanvasModel.Card] {
        cards.sorted { $0.frame.minY != $1.frame.minY ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
    }

    private static func byName(_ a: CanvasZone, _ b: CanvasZone) -> Bool {
        a.name.localizedCompare(b.name) == .orderedAscending
    }

    /// The zones `after` keep the canvas's rules, and every card stays in the zone it was in.
    private static func keepsTheRules(_ after: CanvasZoneSnapshot, in model: CanvasModel) -> Bool {
        var check = CanvasModel()
        check.addZones(after.zones)
        guard check.zones.count == after.zones.count else { return false }
        for card in model.cards {
            check.add(card.id, frame: after.frames[card.id] ?? card.frame)
        }
        return model.cards.allSatisfy { card in
            check.card(card.id).map { check.zone(for: $0.frame) } == model.zone(for: card.frame)
        }
    }
}

/// The Templates popup from the dock: the templates on the left, your own canvas as the one
/// picked would leave it on the right, then Apply. ⌘Z puts it back.
struct WexTemplatesPanel: View {
    weak var canvas: CanvasController?
    let close: () -> Void

    @State private var template: WexTemplate = .rows
    @State private var thisZone = false

    var body: some View {
        let scope = thisZone ? canvas?.templateZone : nil
        let result = canvas.flatMap { WexArrangement.arrange($0.model, template, scope: scope) }
        VStack(alignment: .leading, spacing: 12) {
            Text("Templates").font(.system(size: 15, weight: .semibold))
            Picker("", selection: $thisZone) {
                Text("Whole canvas").tag(false)
                Text("This zone").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(canvas?.templateZone == nil)
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 4) {
                    ForEach(WexTemplate.allCases) { item in
                        row(item)
                    }
                }
                .frame(width: 200)
                preview(result)
            }
            Text(caption(result))
                .font(.system(size: 12))
                .foregroundStyle(WexTheme.textSecondary)
            HStack {
                Text("⌘Z puts it back").font(.system(size: 12)).foregroundStyle(WexTheme.textSecondary)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Apply") {
                    if let result { canvas?.applyArrangement(result, "Arrange as \(template.name)") }
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(result == nil)
            }
        }
        .padding(16)
        .frame(width: 560)
    }

    private func row(_ item: WexTemplate) -> some View {
        let picked = item == template
        return Button { template = item } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol).font(.system(size: 15)).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.system(size: 13, weight: .medium))
                    Text(item.blurb).font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(picked ? WexTheme.rowSelected : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// The canvas as `result` would leave it: zones in their colors, terminals as cards.
    private func preview(_ result: CanvasZoneSnapshot?) -> some View {
        Canvas { ctx, size in
            guard let result, let canvas else { return }
            let model = canvas.model
            let scoped = Set(result.frames.keys)
            let cards = model.cards.map { (id: $0.id, frame: result.frames[$0.id] ?? $0.frame, moved: scoped.contains($0.id)) }
            let rects = result.zones.map(\.frame) + cards.map(\.frame)
            guard let first = rects.first else { return }
            let bounds = rects.dropFirst().reduce(first) { $0.union($1) }
            let scale = min((size.width - 16) / bounds.width, (size.height - 16) / bounds.height)
            let place = { (rect: CGRect) in
                CGRect(
                    x: 8 + (rect.minX - bounds.minX) * scale, y: 8 + (rect.minY - bounds.minY) * scale,
                    width: rect.width * scale, height: rect.height * scale)
            }
            for zone in result.zones {
                let tint = WexTheme.zone(zone.color)
                let shape = Path(roundedRect: place(zone.frame), cornerRadius: 4)
                ctx.fill(shape, with: .color(tint.opacity(zone.parent == nil ? 0.10 : 0.16)))
                ctx.stroke(shape, with: .color(tint.opacity(0.7)), lineWidth: 1)
            }
            for card in cards {
                let shape = Path(roundedRect: place(card.frame).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 2)
                ctx.fill(shape, with: .color(WexTheme.textPrimary.opacity(card.moved ? 0.22 : 0.08)))
            }
        }
        .frame(height: 240)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WexTheme.background))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(WexTheme.hairline))
        .accessibilityLabel("Preview of the canvas as \(template.name)")
    }

    private func caption(_ result: CanvasZoneSnapshot?) -> String {
        guard let canvas else { return "" }
        guard let result else {
            return thisZone ? "This zone can't grow to fit without covering another zone. Try Whole canvas."
                : "Nothing to arrange yet."
        }
        let zones = result.zones.filter { $0.parent == nil }.count
        let terminals = result.frames.count
        let scope = thisZone ? canvas.templateZone.flatMap { canvas.model.zone($0)?.name } ?? "This zone" : "Your canvas"
        return "\(scope): \(zones == 0 || thisZone ? "" : "\(zones) zones and ")\(terminals) cards, as \(template.name)."
    }
}

extension CanvasController {
    /// The zone "This zone" arranges: the project of the focused card's zone, else of the zone
    /// in the middle of the view.
    var templateZone: UUID? {
        let frame = focusedCard.flatMap { model.card($0.id)?.frame }
            ?? CGRect(x: scrollView.documentVisibleRect.midX, y: scrollView.documentVisibleRect.midY, width: 0, height: 0)
        return model.zone(for: frame).flatMap { model.zone($0) }.map { $0.parent ?? $0.id }
    }
}
