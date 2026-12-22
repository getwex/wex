#if os(macOS)
import AppKit
import GhosttyKit

/// wex: a card's short output sits at the bottom of its terminal, blank
/// space above it, as the artifact's `.out{justify-content:flex-end}`.
/// The pane's empty rows under its last line and cursor are moved above
/// it: its surface is drawn that many rows lower, cut off at the bottom
/// (SurfaceScrollView.lowered). The grid, the shell and tmux never change.
/// Scrolled back into history, or once the rows fill, it sits as Ghostty
/// draws it.
@MainActor
final class WexBottomPin {
    static let shared = WexBottomPin()
    /// How often the canvas's panes are read: often enough that a new line
    /// never waits under the cut.
    static let tick: TimeInterval = 0.05

    /// A pane's text is read again only when its size, cursor or scrollback moved, or a second has
    /// passed: reading it takes the pane's lock on the main thread.
    static let reread: TimeInterval = 1

    private var timer: Timer?
    private var last: [ObjectIdentifier: (sign: Sign, at: Date)] = [:]

    /// What the rows under the last line depend on, cheap to read.
    private struct Sign: Equatable {
        var rows: Int, cursor: Double, total: UInt64, offset: UInt64, len: UInt64
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { _ in
            MainActor.assumeIsolated { WexBottomPin.shared.update() }
        }
    }

    private func update() {
        let on = LosttyWindowStyle.isMockup
        let now = Date()
        var live = Set<ObjectIdentifier>()
        for card in CanvasController.shared?.cards ?? [] {
            for view in card.surfaceTree {
                guard let host = Self.host(of: view) else { continue }
                // Mid-pinch the pane keeps its pixels: leave it where it is.
                if view.canvasZoomInFlight { continue }
                guard on else { host.lowered = 0; continue }
                // A pane nobody can see is read again when it shows.
                guard view.window != nil, !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty,
                      let sign = Self.sign(view) else { continue }
                let id = ObjectIdentifier(view)
                live.insert(id)
                if let seen = last[id], seen.sign == sign, now.timeIntervalSince(seen.at) < Self.reread { continue }
                last[id] = (sign, now)
                host.lowered = Self.blankHeight(view)
            }
        }
        last = last.filter { live.contains($0.key) }
    }

    private static func sign(_ view: Ghostty.SurfaceView) -> Sign? {
        guard let surface = view.surface else { return nil }
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        let bar = view.scrollbar
        return Sign(rows: Int(ghostty_surface_size(surface).rows), cursor: y,
                    total: UInt64(bar?.total ?? 0), offset: UInt64(bar?.offset ?? 0), len: UInt64(bar?.len ?? 0))
    }

    private static func host(of view: Ghostty.SurfaceView) -> SurfaceScrollView? {
        var next = view.superview
        while let candidate = next {
            if let host = candidate as? SurfaceScrollView { return host }
            next = candidate.superview
        }
        return nil
    }

    /// The height of the rows under the pane's last line and its cursor,
    /// in the pane's own points (on a card, its 100% size at any zoom).
    static func blankHeight(_ view: Ghostty.SurfaceView) -> CGFloat {
        guard let scale = view.window?.backingScaleFactor, let surface = view.surface else { return 0 }
        if let bar = view.scrollbar, bar.offset + bar.len < bar.total { return 0 }
        let size = ghostty_surface_size(surface)
        let rows = Int(size.rows), cell = CGFloat(size.cell_height_px) / scale
        guard rows > 1, cell > 0 else { return 0 }
        let used = max(lastLine(surface).map { $0 + 1 } ?? 0, cursorRow(surface, cell: cell) + 1)
        return CGFloat(max(0, rows - min(used, rows))) * cell
    }

    /// The last row of the viewport with anything but spaces, from its top.
    /// Found by reading from a row down to the bottom, not by counting the
    /// text's lines: Ghostty joins a soft-wrapped line's rows into one, so
    /// counting put the last row too high by one per wrap above it.
    static func lastLine(_ surface: ghostty_surface_t) -> Int? {
        let rows = Int(ghostty_surface_size(surface).rows)
        guard rows > 0, hasText(surface, from: 0) else { return nil }
        var low = 0, high = rows - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if hasText(surface, from: mid) { low = mid } else { high = mid - 1 }
        }
        return low
    }

    private static func hasText(_ surface: ghostty_surface_t, from row: Int) -> Bool {
        var text = ghostty_text_s()
        let selection = ghostty_selection_s(
            top_left: ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_EXACT, x: 0, y: UInt32(row)),
            bottom_right: ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: GHOSTTY_POINT_COORD_BOTTOM_RIGHT, x: 0, y: 0),
            rectangle: false)
        guard ghostty_surface_read_text(surface, selection, &text) else { return false }
        defer { ghostty_surface_free_text(surface, &text) }
        return !String(cString: text.text).allSatisfy(\.isWhitespace)
    }

    /// The cursor's row: Ghostty gives the bottom of its cell, under the
    /// top padding, which is less than a row.
    private static func cursorRow(_ surface: ghostty_surface_t, cell: CGFloat) -> Int {
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        return max(0, Int((y / cell).rounded(.down)) - 1)
    }
}
#endif
