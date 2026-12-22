import AppKit
import SwiftUI

/// What the canvas shows now, as drawn (a glide or a pinch included), for the minimap.
@MainActor
final class WexViewport: ObservableObject {
    @Published private(set) var shown: CGRect = .zero
    @Published private(set) var zoom: CGFloat = 1

    func update(from canvas: CanvasController?) {
        guard let scroll = canvas?.scrollView else { return }
        let rect = scroll.shownRect, zoom = scroll.shownZoom
        if rect != shown { shown = rect }
        if zoom != self.zoom { self.zoom = zoom }
    }
}

/// The map at the bottom of the side menu (the artifact's drawMini): every zone and card fitted with
/// 120pt of room around them, each card in its worst status's tone, the focused card outlined, the
/// view box, and the zoom. A press glides the view there; a drag moves it live.
struct WexMinimap: View {
    @ObservedObject var state: WexSideMenuState

    var body: some View { WexMap(state: state, model: state.model, viewport: state.viewport) }
}

struct WexMap: View {
    var state: WexSideMenuState
    @ObservedObject var model: WexMenuModel
    @ObservedObject var viewport: WexViewport
    @State private var dragging = false

    /// Where the map puts the canvas: scale, offset, and the fitted box's origin.
    struct Fit {
        var s: CGFloat
        var ox: CGFloat
        var oy: CGFloat
        var bx: CGFloat
        var by: CGFloat

        init?(_ snap: WexSnapshot, size: CGSize) {
            let rects = snap.zones.map(\.frame) + snap.cards.map(\.frame)
            guard let first = rects.first, size.width > 0, size.height > 0 else { return nil }
            let all = rects.reduce(first) { $0.union($1) }.insetBy(dx: -120, dy: -120)
            s = min(size.width / all.width, size.height / all.height)
            ox = (size.width - all.width * s) / 2
            oy = (size.height - all.height * s) / 2
            bx = all.minX
            by = all.minY
        }

        func map(_ r: CGRect) -> CGRect {
            CGRect(x: ox + (r.minX - bx) * s, y: oy + (r.minY - by) * s, width: r.width * s, height: r.height * s)
        }

        func canvas(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - ox) / s + bx, y: (p.y - oy) / s + by) }
    }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width - 2, height: geo.size.height - 2)
            let snap = model.snapshot
            let fit = Fit(snap, size: size)
            Canvas { ctx, _ in
                guard let fit else { return }
                draw(ctx, snap: snap, fit: fit)
            }
            .frame(width: size.width, height: size.height)
            .padding(1)
            .background(RoundedRectangle(cornerRadius: 8, style: .circular).fill(WexTheme.background))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard let fit else { return }
                let point = fit.canvas(CGPoint(x: value.location.x - 1, y: value.location.y - 1))
                if !dragging {
                    dragging = true
                    NSCursor.closedHand.push()
                    state.canvas?.wexPan(to: CGRect(origin: point, size: .zero))
                } else {
                    state.canvas?.center(on: point)
                }
            }.onEnded { _ in
                if dragging { NSCursor.pop() }
                dragging = false
            })
            .onHover { inside in
                if inside, !dragging { NSCursor.pointingHand.set() } else if !inside, !dragging { NSCursor.arrow.set() }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Text("\(Int((viewport.zoom * 100).rounded()))%")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(WexTheme.textSecondary)
                .padding(.trailing, 8)
                // 1pt above the box's inset: Chrome draws the 11pt glyphs that much higher in their line.
                .padding(.bottom, 7)
                .allowsHitTesting(false)
        }
        .padding(EdgeInsets(top: 0, leading: 10, bottom: 10, trailing: 10))
        .accessibilityLabel("Map of the canvas: click or drag to move there")
    }

    private func draw(_ ctx: GraphicsContext, snap: WexSnapshot, fit: Fit) {
        for zone in snap.zones {
            let color = WexTheme.zone(snap.zone(zone.parent)?.color ?? zone.color)
            let rect = Path(roundedRect: fit.map(zone.frame), cornerRadius: 3, style: .circular)
            ctx.fill(rect, with: .color(color.opacity(0.08)))
            ctx.stroke(rect, with: .color(color), lineWidth: 1.2)
        }
        for card in snap.cards {
            let status = WexTheme.Status.allCases.first { s in card.panes.contains { $0.status == s } } ?? .idle
            let rect = Path(roundedRect: fit.map(card.frame), cornerRadius: 1.5, style: .circular)
            ctx.fill(rect, with: .color(Self.tone(status).opacity(status == .asleep ? 0.5 : 0.75)))
            if card.id == snap.focusedCard {
                ctx.stroke(rect, with: .color(Color(losttyHex: 0xE8E2EE).opacity(0.75)), lineWidth: 1.5)
            }
        }
        let view = Path(roundedRect: fit.map(viewport.shown), cornerRadius: 3, style: .circular)
        ctx.fill(view, with: .color(WexTheme.textPrimary.opacity(0.07)))
        ctx.stroke(view, with: .color(WexTheme.textPrimary), lineWidth: 1.5)
    }

    /// The map's tones: waiting and working as the marks, idle and asleep darker.
    static func tone(_ status: WexTheme.Status) -> Color {
        switch status {
        case .waiting: WexTheme.warning
        case .working: WexTheme.success
        case .idle: Color(losttyHex: 0x5A5360)
        case .asleep: Color(losttyHex: 0x3A3540)
        }
    }
}
