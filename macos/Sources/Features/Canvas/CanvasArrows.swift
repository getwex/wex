#if os(macOS)
import AppKit
import SwiftUI

/// Edge pills: each card off screen whose terminal finished and waits on
/// you shows a tab docked flush to the window's edge nearest it (or its
/// corner), with its name and title and an arrow pointing out at that edge.
/// Only a royal agent gets a tab: helpers that wait are counted on their
/// royal's.
/// Tabs that would overlap line up along the edge. Notifications → Edge
/// pills in Settings.
enum CanvasArrows {
    /// A waiting pane and its card's frame, in canvas points.
    struct Target: Equatable {
        let pane: UUID
        var frame: CGRect
        var name: String?
        var title: String?
        /// Its card's zone's color; nil outside every zone.
        var tint: NSColor?
        /// How many of its helpers wait on you.
        var helpers = 0
    }

    /// The panes a tab stands for, oldest wait first: each royal once, with
    /// how many of its helpers wait. A waiting helper (a pane in `parents`
    /// whose royal is still `open`) is counted on its royal's tab, which
    /// shows whether the royal itself waits or not.
    static func royals(_ waiting: [UUID], parents: [String: String], open: Set<UUID>) -> [(royal: UUID, helpers: Int)] {
        var order: [UUID] = []
        var helpers: [UUID: Int] = [:]
        for pane in waiting {
            let parent = parents[pane.uuidString].flatMap(UUID.init(uuidString:)).flatMap { open.contains($0) ? $0 : nil }
            let royal = parent ?? pane
            if !order.contains(royal) { order.append(royal) }
            if parent != nil { helpers[royal, default: 0] += 1 }
        }
        return order.map { ($0, helpers[$0] ?? 0) }
    }

    /// The edge, or corner, a tab is docked to: its arrow points that way.
    enum Dock: Equatable {
        case top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight

        var isTop: Bool { [.top, .topLeft, .topRight].contains(self) }
        var isBottom: Bool { [.bottom, .bottomLeft, .bottomRight].contains(self) }
        var isLeft: Bool { [.left, .topLeft, .bottomLeft].contains(self) }
        var isRight: Bool { [.right, .topRight, .bottomRight].contains(self) }
        var isCorner: Bool { (isTop || isBottom) && (isLeft || isRight) }

        var symbol: String {
            switch self {
            case .top: "arrow.up"
            case .bottom: "arrow.down"
            case .left: "arrow.left"
            case .right: "arrow.right"
            case .topLeft: "arrow.up.left"
            case .topRight: "arrow.up.right"
            case .bottomLeft: "arrow.down.left"
            case .bottomRight: "arrow.down.right"
            }
        }

        /// For VoiceOver: where the card is.
        var words: String {
            switch self {
            case .top: "above"
            case .bottom: "below"
            case .left: "to the left"
            case .right: "to the right"
            case .topLeft: "up and to the left"
            case .topRight: "up and to the right"
            case .bottomLeft: "down and to the left"
            case .bottomRight: "down and to the right"
            }
        }
    }

    /// Where a tab sits in the canvas view (points, y down), the edge or
    /// corner it's docked to, and the way its arrow points: a corner's, on
    /// a tab lined up along the edge beside the corner. Its first pane is
    /// the oldest waiting.
    struct Marker: Equatable, Identifiable {
        var panes: [UUID]
        var frame: CGRect
        var dock: Dock
        var arrow: Dock
        var name: String?
        var title: String?
        /// The zone color of its first card; nil outside every zone.
        var tint: NSColor?
        /// How many of its royal's helpers wait on you.
        var helpers = 0

        var id: UUID { panes[0] }
    }

    static let height: CGFloat = 29
    static let maxWidth: CGFloat = 218
    /// Between tabs lined up along an edge.
    static let gap: CGFloat = 5
    /// Within this of a corner, where a tab would butt into the other
    /// edge, it docks to the corner.
    static let cornerReach: CGFloat = maxWidth / 2
    static let font = NSFont.systemFont(ofSize: 12)
    static let nameFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    /// The arrow's side, the arrow, the space after it, and the far side.
    static let chrome: CGFloat = 9 + 10 + 7 + 11

    /// The name in bold, then " · title".
    static func words(name: String?, title: String?) -> (String, String) {
        guard let name else { return (title ?? "A terminal", "") }
        return (name, title.map { " · \($0)" } ?? "")
    }

    /// The helpers' count on a royal's tab: "+2".
    static func helperCount(_ helpers: Int) -> String? { helpers > 0 ? "+\(helpers)" : nil }
    static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    /// The count chip's padding inside and its space from the words.
    static let countChrome: CGFloat = 2 * 6 + 7

    /// A tab's width for its words and helpers' count, up to `maxWidth`.
    static func width(name: String?, title: String?, helpers: Int = 0) -> CGFloat {
        let (bold, rest) = words(name: name, title: title)
        let text = (bold as NSString).size(withAttributes: [.font: nameFont]).width
            + (rest as NSString).size(withAttributes: [.font: font]).width
        let count = helperCount(helpers).map { ($0 as NSString).size(withAttributes: [.font: countFont]).width + countChrome } ?? 0
        return min(maxWidth + count, ceil(chrome + text + count + 1))
    }

    /// The tabs for `targets`, oldest first, on a view of `size` showing
    /// `shown` (canvas points) at `zoom`. A card any part of which shows
    /// gets none.
    static func markers(_ targets: [Target], shown: CGRect, zoom: CGFloat, size: CGSize) -> [Marker] {
        guard size.width > 2 * maxWidth, size.height > 4 * height, zoom > 0 else { return [] }
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        var markers: [Marker] = []
        for target in targets where !target.frame.intersects(shown) {
            let card = CGPoint(x: (target.frame.midX - shown.minX) * zoom, y: (target.frame.midY - shown.minY) * zoom)
            let way = CGVector(dx: card.x - middle.x, dy: card.y - middle.y)
            let scale = min(way.dx == 0 ? .infinity : middle.x / abs(way.dx), way.dy == 0 ? .infinity : middle.y / abs(way.dy))
            guard scale.isFinite else { continue }
            let hit = CGPoint(x: middle.x + way.dx * scale, y: middle.y + way.dy * scale)
            var dock = dock(at: hit, size: size)
            let arrow = dock
            var frame = place(width: width(name: target.name, title: target.title, helpers: target.helpers),
                              at: hit, dock: dock, size: size)
            // Each terminal has its own tab; one that would overlap another
            // moves along the edge, away from the corner it's nearer.
            for _ in markers.indices {
                guard let near = markers.first(where: { $0.frame.insetBy(dx: -gap / 2, dy: -gap / 2).intersects(frame) }) else { break }
                if dock.isTop || dock.isBottom {
                    dock = dock.isTop ? .top : .bottom
                    frame.origin.x = hit.x > middle.x ? near.frame.minX - gap - frame.width : near.frame.maxX + gap
                } else {
                    frame.origin.y = hit.y > middle.y ? near.frame.minY - gap - frame.height : near.frame.maxY + gap
                }
            }
            markers.append(Marker(panes: [target.pane], frame: frame, dock: dock, arrow: arrow,
                                  name: target.name, title: target.title, tint: target.tint, helpers: target.helpers))
        }
        return markers
    }

    /// The edge `point` (on the view's border) is on, or its corner.
    static func dock(at point: CGPoint, size: CGSize) -> Dock {
        let top = point.y <= cornerReach, bottom = point.y >= size.height - cornerReach
        let left = point.x <= cornerReach, right = point.x >= size.width - cornerReach
        switch (top, bottom, left, right) {
        case (true, _, true, _): return .topLeft
        case (true, _, _, true): return .topRight
        case (_, true, true, _): return .bottomLeft
        case (_, true, _, true): return .bottomRight
        default: break
        }
        let edges: [(CGFloat, Dock)] = [(point.y, .top), (size.height - point.y, .bottom), (point.x, .left), (size.width - point.x, .right)]
        return edges.min { $0.0 < $1.0 }?.1 ?? .top
    }

    /// A tab flush to its edge, as near `point` along it as fits.
    static func place(width: CGFloat, at point: CGPoint, dock: Dock, size: CGSize) -> CGRect {
        let x = dock.isLeft ? 0 : dock.isRight ? size.width - width : min(max(0, point.x - width / 2), size.width - width)
        let y = dock.isTop ? 0 : dock.isBottom ? size.height - height : min(max(0, point.y - height / 2), size.height - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// The panes whose tabs went between `before` and `after` because
    /// their cards came into `shown`; not those no longer waiting.
    static func reached(before: [Marker], after: [Marker], targets: [Target], shown: CGRect) -> [UUID] {
        let still = Set(after.flatMap(\.panes))
        return before.flatMap(\.panes).filter { pane in
            !still.contains(pane) && targets.contains { $0.pane == pane && $0.frame.intersects(shown) }
        }
    }
}

@MainActor
final class CanvasArrowsState: ObservableObject {
    @Published var markers: [CanvasArrows.Marker] = []
    var open: (UUID) -> Void = { _ in }
}

/// Over the cards, under the notification stack. Clicks pass through but
/// on a tab.
final class CanvasArrowsView: NSHostingView<CanvasArrowsMarkers> {
    let state: CanvasArrowsState

    init() {
        let state = CanvasArrowsState()
        self.state = state
        super.init(rootView: CanvasArrowsMarkers(state: state))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @available(*, unavailable)
    required init(rootView: CanvasArrowsMarkers) { fatalError("init(rootView:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let flipped = CGPoint(x: local.x, y: isFlipped ? local.y : bounds.height - local.y)
        guard state.markers.contains(where: { $0.frame.contains(flipped) }) else { return nil }
        return super.hitTest(point)
    }
}

struct CanvasArrowsMarkers: View {
    @ObservedObject var state: CanvasArrowsState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(state.markers) { marker in
                let who = marker.name ?? marker.title ?? "A terminal"
                let helpers = marker.helpers == 1 ? ", and 1 helper" : marker.helpers > 1 ? ", and \(marker.helpers) helpers" : ""
                Button {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    state.open(marker.id)
                } label: {
                    CanvasArrowMarker(marker: marker)
                }
                .buttonStyle(CanvasArrowTabStyle(dock: marker.dock, tint: CanvasArrowTabStyle.ink(marker.tint)))
                .backport.pointerStyle(.link)
                .help(marker.helpers > 0 ? "\(who) or its helpers are ready" : "\(who) is ready")
                .accessibilityLabel("Go to \(who)\(helpers), waiting, \(marker.arrow.words)")
                .frame(width: marker.frame.width, height: marker.frame.height)
                .position(x: marker.frame.midX, y: marker.frame.midY)
                .transition(reduceMotion ? .opacity : .move(edge: marker.dock.slideEdge).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.85),
                   value: state.markers.map { [$0.frame.minX, $0.frame.minY] })
        // Tabs are placed in the view's own points, which `hitTest`
        // checks: under wex's transparent title bar, a safe area would draw
        // them lower than they take clicks.
        .ignoresSafeArea()
    }
}

private extension CanvasArrows.Dock {
    var slideEdge: Edge { isTop ? .top : isBottom ? .bottom : isLeft ? .leading : .trailing }
}

/// A tab's face: the arrow at the end nearer its edge, then the name in
/// bold and the title in grey.
struct CanvasArrowMarker: View {
    let marker: CanvasArrows.Marker

    var body: some View {
        let (bold, rest) = CanvasArrows.words(name: marker.name, title: marker.title)
        let trails = marker.arrow.isRight
        let arrow = Image(systemName: marker.arrow.symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(CanvasArrowTabStyle.ink(marker.tint))
            .frame(width: 10)
        let words = (Text(bold).font(Font(CanvasArrows.nameFont)).foregroundColor(Color(red: 0.925, green: 0.914, blue: 0.941))
            + Text(rest).font(Font(CanvasArrows.font)).foregroundColor(Color(red: 0.565, green: 0.541, blue: 0.592)))
            .lineLimit(1)
            .truncationMode(.tail)
        let count = CanvasArrows.helperCount(marker.helpers).map { count in
            Text(count)
                .font(Font(CanvasArrows.countFont))
                .foregroundStyle(CanvasArrowTabStyle.ink(marker.tint))
                .padding(.horizontal, 6)
                .frame(height: 17)
                .background(Capsule().fill(CanvasArrowTabStyle.ink(marker.tint).opacity(0.16)))
                .fixedSize()
        }
        HStack(spacing: 7) {
            if trails { count; words; arrow } else { arrow; words; count }
        }
        .padding(.leading, trails ? 11 : 9)
        .padding(.trailing, trails ? 9 : 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: trails ? .trailing : .leading)
        .contentShape(Rectangle())
    }
}

/// The tab: dark, square where it meets the window's edge, which carries a
/// line in its zone's color; rounded inside. Hover brightens it, a press
/// deepens it and shrinks it a little (not under Reduce Motion).
struct CanvasArrowTabStyle: ButtonStyle {
    let dock: CanvasArrows.Dock
    let tint: Color

    /// Its card's zone color, cyan outside every zone.
    static func ink(_ tint: NSColor?) -> Color { Color(nsColor: tint ?? CardArrivalFlash.cyan) }

    func makeBody(configuration: Configuration) -> some View {
        TabBody(configuration: configuration, dock: dock, tint: tint)
    }

    private struct TabBody: View {
        let configuration: Configuration
        let dock: CanvasArrows.Dock
        let tint: Color
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let pressed = configuration.isPressed
            let shape = UnevenRoundedRectangle(cornerRadii: radii)
            let fill = pressed ? Color(red: 0.078, green: 0.071, blue: 0.098)
                : hovering ? Color(red: 0.137, green: 0.125, blue: 0.173) : Color(red: 0.094, green: 0.086, blue: 0.118).opacity(0.96)
            configuration.label
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(Color.white.opacity(hovering ? 0.2 : 0.1), lineWidth: 1))
                .overlay(alignment: dock.isTop ? .top : .bottom) {
                    if dock.isTop || dock.isBottom { Rectangle().fill(tint).brightness(hovering ? 0.12 : 0).frame(height: 2) }
                }
                .overlay(alignment: dock.isLeft ? .leading : .trailing) {
                    if dock.isLeft || dock.isRight { Rectangle().fill(tint).brightness(hovering ? 0.12 : 0).frame(width: dock.isCorner ? 2 : 2.5) }
                }
                .clipShape(shape)
                .shadow(color: .black.opacity(0.45), radius: 6, y: 4)
                .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
                .onHover { hovering = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: pressed)
        }

        /// Square where it meets the window's edges, rounded inside.
        private var radii: RectangleCornerRadii {
            let r: CGFloat = dock.isCorner ? 10 : 8
            return RectangleCornerRadii(
                topLeading: dock.isTop || dock.isLeft ? 0 : r,
                bottomLeading: dock.isBottom || dock.isLeft ? 0 : r,
                bottomTrailing: dock.isBottom || dock.isRight ? 0 : r,
                topTrailing: dock.isTop || dock.isRight ? 0 : r)
        }
    }
}

/// A card reached from its arrow flashes twice in the arrow's look: an
/// edge and glow in its zone's color (cyan outside a zone), as thick on
/// screen at any zoom.
enum CardArrivalFlash {
    static let cyan = NSColor(srgbRed: 0.157, green: 0.906, blue: 1, alpha: 1)

    @MainActor
    static func flash(_ card: NSView, zoom: CGFloat, tint: NSColor? = nil) {
        let color = tint ?? cyan
        guard let host = card.layer else { return }
        let edge = CAShapeLayer()
        let width = 2 / zoom
        let radius = CardView.cornerRadius + width / 2
        edge.path = CGPath(roundedRect: card.bounds.insetBy(dx: -width / 2, dy: -width / 2),
                           cornerWidth: radius, cornerHeight: radius, transform: nil)
        edge.fillColor = nil
        edge.strokeColor = color.cgColor
        edge.lineWidth = width
        edge.shadowColor = color.cgColor
        edge.shadowOpacity = 0.9
        edge.shadowRadius = 10 / zoom
        edge.shadowOffset = .zero
        edge.zPosition = 1_001
        edge.opacity = 0
        host.addSublayer(edge)
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [0, 1, 1, 0, 0, 1, 1, 0]
        blink.keyTimes = [0, 0.08, 0.3, 0.42, 0.55, 0.63, 0.85, 1]
        blink.duration = 1.1
        CATransaction.begin()
        CATransaction.setCompletionBlock { edge.removeFromSuperlayer() }
        edge.add(blink, forKey: "arrival")
        CATransaction.commit()
    }
}
#endif
