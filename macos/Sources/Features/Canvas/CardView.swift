#if os(macOS)
import AppKit
import Combine
import GhosttyKit
import SwiftUI

/// A card on the canvas, a small Lostty window: a Mac window's title bar,
/// corners, edge and shadow, its panes with their own bottom bar (the
/// window's own TerminalView, so splits and Ready for Response come with
/// it), resize handles on its edges, and the Window Light round it. Puts
/// its card's controller in the responder chain, so menu actions reach the
/// card.
final class CardView: NSView, CanvasStacked {
    /// A standard title bar's height, or the Mockup window style's (wex's
    /// 54). The Mockup style's has two rows: the agent's job and name, its
    /// title under it.
    static var headerHeight: CGFloat { LosttyWindowStyle.isMockup ? WexTheme.cardHeader : ClaudeUsageBar.height }
    /// The header and bottom bar: a card's height past its panes'.
    static var chromeHeight: CGFloat { headerHeight + ClaudeUsageBar.height }
    /// The Mockup style's is wex's 12.
    static var cornerRadius: CGFloat { LosttyWindowStyle.isMockup ? WexTheme.cardRadius : 10 }

    /// Live: the terminals draw. Hidden: out of view or the canvas is; the
    /// terminals pause.
    enum Mode { case live, hidden }

    let card: CardController
    private weak var canvas: CanvasController?
    /// Everything but the resize handles, clipped to the corners; the card
    /// itself draws the shadow outside them.
    private let content = CardContentView()
    private let header: CardHeaderView
    /// The header's menu, for the Wex view's ··· button.
    var cardMenu: NSMenu { header.cardMenu(full: false) }
    private let terminal: CardTerminalHost
    private var handles: [CardEdgeHandle] = []
    /// Orca: royal or peasant, on the top-right corner.
    private let tier: OrcaTierBadge
    private lazy var ring = CanvasSelectionRing(on: self)
    private var rename: CardRenameOverlay?
    var isRenaming: Bool { rename != nil }
    /// Back-to-front position among the canvas's cards.
    var stackIndex = 0
    var isSelectedCard = false {
        didSet { if isSelectedCard != oldValue { updateRing() } }
    }
    private var chrome: AnyCancellable?
    /// A wash of the card's zone's color over its bars and panes.
    private let tint = CardTintView()
    /// Orca: an Installer terminal's install queue, in its card's right quarter.
    private var installQueue: OrcaInstallQueuePanel?
    /// Orca: a Monitor terminal's view of the Mac's load, over its shell.
    private var monitor: OrcaMonitorPanel?
    /// Orca, a trial: the Wex view over the terminal.
    private(set) var agentView: OrcaAgentViewPanel?
    private var agentViews: AnyCancellable?
    private var jobs: AnyCancellable?
    /// The working animation over the card's edge, and what drives it.
    private let glow = CardWorkingGlow()
    private var glowWatch: AnyCancellable?
    private var outlineWatch: AnyCancellable?
    /// The color of the zone the card is in; nil outside every zone.
    var zoneTint: NSColor? {
        didSet {
            tint.layer?.backgroundColor = zoneTint?.withAlphaComponent(Self.tintStrength).cgColor
            // wex's cards keep their own colors, exactly.
            tint.isHidden = zoneTint == nil || LosttyWindowStyle.isMockup
            // Zone colour (Settings → Terminal look) follows the zone.
            if zoneTint != oldValue {
                needsDisplay = true
                updateGlow(ClaudeRuntime.shared.phases, CardLookPreferences.shared.animation)
            }
        }
    }
    /// Very slight: the terminal's text keeps its colors.
    static let tintStrength: CGFloat = 0.03

    var mode: Mode = .live {
        didSet { if mode != oldValue { applyMode() } }
    }

    /// The focused card is the active window: a deeper shadow. The others
    /// look like inactive windows.
    var isFocusedCard = false {
        didSet { needsDisplay = true }
    }

    init(card: CardController, canvas: CanvasController) {
        self.card = card
        self.canvas = canvas
        header = CardHeaderView(card: card, canvas: canvas)
        terminal = CardTerminalHost(rootView: CardTerminal(card: card))
        terminal.card = card
        tier = OrcaTierBadge(card: card)
        super.init(frame: .zero)
        Self.setUpWindowLook(self, content: content)
        addSubview(content)
        content.addSubview(terminal)
        content.addSubview(header)
        tint.wantsLayer = true
        tint.isHidden = true
        content.addSubview(tint)
        for edges in CanvasModel.handleEdges {
            let handle = CardEdgeHandle(edges: edges, id: card.id, canvas: canvas) { [weak card] in card?.holdGrids($0) }
            handles.append(handle)
            addSubview(handle)
        }
        addSubview(glow)
        addSubview(tier)
        let look = CardLookPreferences.shared
        glowWatch = ClaudeRuntime.shared.$phases.combineLatest(look.$animation, look.$color)
            .receive(on: RunLoop.main).sink { [weak self] phases, animation, _ in self?.updateGlow(phases, animation) }
        outlineWatch = look.$coralOutline.map { _ in () }.merge(with: look.$color.map { _ in () }).dropFirst(2)
            .receive(on: RunLoop.main).sink { [weak self] in self?.needsDisplay = true }
        jobs = OrcaRowTitles.shared.$rows.combineLatest(OrcaCaptain.shared.$revision).map { [weak card] rows, _ in
            card.map {
                [OrcaInstallQueuePanel.isInstaller($0, rows: rows), OrcaMonitorPanel.isMonitor($0, rows: rows),
                 OrcaCaptainPanel.isCaptain($0)]
            } ?? []
        }
            .removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in self?.needsLayout = true }
        OrcaAgentViews.shared.restore(card.id, panes: card.surfaceTree.map(\.id))
        agentViews = OrcaAgentViews.shared.$on.combineLatest(OrcaAgentViews.shared.$terminal)
            .map { [id = card.id] on, terminal in [on.contains(id), terminal.contains(id)] }
            .removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in
                self?.needsLayout = true
                self?.agentView?.takeFocus()
            }
        // wex shows the tier in the header's first line, where the corner
        // badge would cover the status chip.
        tier.isHidden = LosttyWindowStyle.isMockup
        // Light or dark to suit the skin, as a window's title bar is.
        chrome = card.sidebar.$chromeColor.sink { [weak self] color in
            self?.appearance = color.map { NSAppearance(named: $0.isLightColor ? .aqua : .darkAqua) } ?? nil
            self?.header.needsDisplay = true
            self?.needsDisplay = true
            self?.needsLayout = true
            // Behind the panes: fills any sliver a held or zoomed grid leaves.
            self?.content.layer?.backgroundColor = color?.cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        Self.updateWindowLook(self, content: content, focused: isFocusedCard)
        updateRing()
    }

    /// A card's rounded corners (its `content` clipped to them) and shadow,
    /// a ticket's too.
    static func setUpWindowLook(_ card: NSView, content: NSView) {
        card.wantsLayer = true
        card.layer?.masksToBounds = false
        card.layer?.shadowColor = NSColor.black.cgColor
        card.layer?.shadowOffset = CGSize(width: 0, height: -6)
        content.wantsLayer = true
        content.layer?.cornerRadius = cornerRadius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
    }

    /// A Mac window's hairline edge, white on the active card, and its
    /// shadow: deeper on the active one. The Mockup window style's is wex's:
    /// a hairline edge, near-white on the active card with a faint ring
    /// just outside it, both fading in and out over .22s as focus moves, and
    /// a soft shadow, the same on every card.
    static func updateWindowLook(_ card: NSView, content: NSView, focused: Bool) {
        let dark = card.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let coral = CardLookPreferences.shared.coralOutline
        let accent = CardAccent.color(zone: (card as? CardView)?.zoneTint)
        let coralEdge = accent.withAlphaComponent(0.6)
        layOutFocusRing(on: card)
        if LosttyWindowStyle.isMockup {
            let active = focused
            let edge = active ? (coral ? coralEdge : activeEdge) : LosttyWindowStyle.nsColor(LosttyWindowStyle.mockupEdge)
            fade(content.layer, to: edge.cgColor)
            content.layer?.borderWidth = LosttyWindowStyle.mockupEdgeWidth
            // CSS's border-radius: a circle's corner, not Apple's squircle.
            content.layer?.cornerCurve = .circular
            let ring = coral ? accent.withAlphaComponent(0.2) : activeRing.withAlphaComponent(0.24)
            fade(focusRing(on: card), to: (active ? ring : ring.withAlphaComponent(0)).cgColor)
            // wex's `0 10px 30px rgba(0,0,0,.45)`.
            card.layer?.shadowOffset = CGSize(width: 0, height: -10)
            card.layer?.shadowOpacity = 0.45
            card.layer?.shadowRadius = 15
            return
        }
        focusRing(on: card).isHidden = true
        content.layer?.cornerCurve = .continuous
        card.layer?.shadowOffset = CGSize(width: 0, height: -6)
        let edge = focused ? (coral ? coralEdge : NSColor.white) : dark ? NSColor(white: 1, alpha: 0.18) : NSColor(white: 0, alpha: 0.22)
        content.layer?.borderColor = edge.cgColor
        content.layer?.borderWidth = 0.5
        card.layer?.shadowOpacity = focused ? 0.45 : 0.25
        card.layer?.shadowRadius = focused ? 18 : 8
    }

    /// wex's active card: its edge rgba(240,236,244,.8), and a 1 point ring
    /// round it at .24.
    private static let activeRing = NSColor(srgbRed: 240 / 255, green: 236 / 255, blue: 244 / 255, alpha: 1)
    private static let activeEdge = activeRing.withAlphaComponent(0.8)
    private static let ringName = "wex.focusRing"

    /// The ring just outside a card's edge, made on first use.
    private static func focusRing(on card: NSView) -> CALayer {
        if let ring = card.layer?.sublayers?.first(where: { $0.name == ringName }) { return ring }
        let ring = CALayer()
        ring.name = ringName
        ring.borderWidth = 1
        ring.cornerCurve = .circular
        ring.borderColor = NSColor.clear.cgColor
        card.layer?.addSublayer(ring)
        return ring
    }

    /// Lays the ring out round `card`'s bounds.
    static func layOutFocusRing(on card: NSView) {
        let ring = focusRing(on: card)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.isHidden = !LosttyWindowStyle.isMockup
        ring.frame = card.bounds.insetBy(dx: -1, dy: -1)
        ring.cornerRadius = cornerRadius + 1
        CATransaction.commit()
    }

    /// A border color change, eased out over .22s (none with Reduce Motion).
    private static func fade(_ layer: CALayer?, to color: CGColor) {
        guard let layer, layer.borderColor != color else { return }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, layer.borderColor != nil {
            let fade = CABasicAnimation(keyPath: "borderColor")
            fade.fromValue = layer.presentation()?.borderColor ?? layer.borderColor
            fade.toValue = color
            fade.duration = WexTheme.focusFade
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "wex.focusFade")
        }
        layer.borderColor = color
    }

    override func layout() {
        super.layout()
        content.frame = bounds
        Self.layOutFocusRing(on: self)
        tint.frame = bounds
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        // Orca: a stack card's header has a row per terminal.
        let headerHeight = OrcaStack.headerHeight(of: card)
        // The Mockup style's edge is outside the tabs and the bottom bar, as
        // the design's border is, not drawn over their first point.
        let inner = LosttyWindowStyle.isMockup ? bounds.insetBy(dx: LosttyWindowStyle.mockupEdgeWidth, dy: LosttyWindowStyle.mockupEdgeWidth) : bounds
        header.frame = NSRect(x: inner.minX, y: inner.minY, width: inner.width, height: headerHeight)
        let below = NSRect(x: inner.minX, y: inner.minY + headerHeight, width: inner.width, height: max(0, inner.height - headerHeight))
        terminal.frame = OrcaMonitorPanel.layOut(&monitor, card: card, in: content,
            area: OrcaInstallQueuePanel.layOut(&installQueue, card: card, in: content, area: below))
        OrcaCaptainPanel.layOut(&agentView, card: card, in: content, area: terminal.frame)
        for handle in handles { handle.frame = CanvasModel.handleFrame(for: handle.edges, in: bounds) }
        tier.frame = OrcaTierBadge.frame(in: bounds)
        glow.frame = bounds
        // Rows come and go with the header's height: one row or several.
        updateGlow(ClaudeRuntime.shared.phases, CardLookPreferences.shared.animation)
        rename?.frame = bounds
        updateRing()
    }

    /// Asks for the card's title over the card (CardRenameOverlay); blank
    /// restores the default. The card's pane has the keyboard after, unless
    /// a click away took it.
    func beginRename() {
        guard rename == nil else { return }
        let pane = card.focusedSurface
        let shown = pane.map { PaneName.of($0, canvas: canvas) } ?? ""
        let overlay = CardRenameOverlay(title: shown) { [weak self] title in
            if let pane { OrcaRowTitles.shared.rename(title.isEmpty ? nil : title, for: pane.id) }
            self?.card.renameTab(to: title.isEmpty ? nil : title)
        } closed: { [weak self] refocus in
            guard let self else { return }
            rename = nil
            if refocus { canvas?.focus(card) }
        }
        rename = overlay
        // Orca: over the Wex view's words the usual dim isn't enough to read the field.
        if agentView?.model.showing == true { overlay.backSolid() }
        overlay.frame = bounds
        content.addSubview(overlay)
        window?.makeFirstResponder(overlay.field)
    }

    func updateRing() {
        ring.update(selected: isSelectedCard, in: bounds, zoom: CanvasSelectionRing.shownZoom(of: self))
    }

    /// The arrow's pill on the card itself, twice: an edge and glow in
    /// its zone's color.
    func flashArrival(tint: NSColor?) {
        CardArrivalFlash.flash(self, zoom: CanvasSelectionRing.shownZoom(of: self), tint: tint)
    }

    /// A click on the card's SwiftUI controls while the canvas is zoomed
    /// (see CardTerminalHost) makes the card the active one. A double
    /// click zooms to it at 100%, where they take clicks
    /// (CanvasController's `zoomClicked`).
    override func mouseDown(with event: NSEvent) {
        canvas?.focus(card)
    }

    /// The card's controller answers menu actions (Split Right, Close…) for
    /// its panes, as a window's controller does for a window's.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        card.nextResponder = superview
        nextResponder = card
    }

    /// A pane made in a hidden card (a split) starts drawing like any new
    /// pane: tell it the card is hidden.
    func panesChanged() {
        tier.refresh()
        needsLayout = true
        if mode == .hidden { applyMode() }
    }

    private func applyMode() {
        // The panes stay shown, so a focused pane out of view keeps keyboard
        // focus instead of AppKit handing it on.
        // What a hidden window's panes get: no drawing until shown again.
        for view in card.surfaceTree {
            if let surface = view.surface { ghostty_surface_set_occlusion(surface, mode == .live) }
        }
        header.setOnScreen(mode == .live)
        updateGlow(ClaudeRuntime.shared.phases, CardLookPreferences.shared.animation)
    }

    /// The working animation on the card's edge while its one terminal
    /// works and the card is in view. A card of several terminals shows it
    /// on the working one's row or tab instead (`WorkingRowMark`).
    private func updateGlow(_ phases: [UUID: TracePhase], _ animation: WorkingAnimation) {
        let rows = OrcaStack.headerRows(of: card, parents: SpawnCap.shared.parents)
        let working = rows.count <= 1 && card.surfaceTree.contains { if case .racing = phases[$0.id] { true } else { false } }
        glow.show(working && mode == .live ? animation : .off, color: CardAccent.color(zone: zoneTint))
    }
}

/// Renaming a card: a dark veil over just that card, and a field for its
/// new title. Return renames it; Esc, a click on the veil or clicking away
/// leaves it as it was.
final class CardRenameOverlay: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private let label = NSTextField(labelWithString: "Rename")
    private let hint = NSTextField(labelWithString: "Leave blank to restore the default.")
    private let renamed: (String) -> Void
    /// Whether the card should take the keyboard back.
    private let closed: (Bool) -> Void
    private var done = false

    init(title: String, renamed: @escaping (String) -> Void, closed: @escaping (Bool) -> Void) {
        self.renamed = renamed
        self.closed = closed
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = NSColor(white: 1, alpha: 0.7)
        field.stringValue = title
        field.font = .systemFont(ofSize: 13)
        field.delegate = self
        for view in [label, field, hint] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    /// Orca: over the Wex view's words, a near-black backing and a solid field, so nothing behind reads.
    func backSolid() {
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.95).cgColor
        field.drawsBackground = true
        field.backgroundColor = NSColor(white: 0.13, alpha: 1)
    }

    override func layout() {
        super.layout()
        let width = min(320, bounds.width - 40)
        let x = (bounds.width - width) / 2
        let fieldHeight: CGFloat = 24
        let top = (bounds.height - fieldHeight) / 2
        label.sizeToFit()
        hint.sizeToFit()
        label.frame.origin = CGPoint(x: x, y: top - label.frame.height - 6)
        field.frame = NSRect(x: x, y: top, width: width, height: fieldHeight)
        hint.frame.origin = CGPoint(x: x, y: top + fieldHeight + 6)
    }

    override func mouseDown(with event: NSEvent) { finish(rename: false, refocus: true) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): finish(rename: true, refocus: true)
        case #selector(NSResponder.cancelOperation(_:)): finish(rename: false, refocus: true)
        default: return false
        }
        return true
    }

    /// Clicked away: whatever was clicked keeps the keyboard.
    func controlTextDidEndEditing(_ obj: Notification) { finish(rename: false, refocus: false) }

    private func finish(rename: Bool, refocus: Bool) {
        guard !done else { return }
        done = true
        if rename { renamed(field.stringValue) }
        removeFromSuperview()
        closed(refocus)
    }
}

/// The canvas's views that stack: a terminal card's and a ticket's.
protocol CanvasStacked: AnyObject {
    /// Back-to-front position among the canvas's cards.
    var stackIndex: Int { get set }
    /// In the selection: a ring round it (CanvasSelectionRing).
    var isSelectedCard: Bool { get set }
    /// The ring as thick on screen as the zoom has changed.
    func updateRing()
}

/// A card's contents, laid out top-down as the card is.
final class CardContentView: NSView {
    override var isFlipped: Bool { true }
}

/// A card's panes and bottom bar: the window's terminal view.
struct CardTerminal: View {
    let card: CardController

    var body: some View {
        TerminalView(
            ghostty: card.ghostty, viewModel: card, delegate: card, extensionSidebar: card.sidebar, showsWhatsNew: false)
            .environment(\.splitDragChanged) { [weak card] dragging in card?.holdGrids(dragging) }
    }
}

/// Hosts a card's panes and bottom bar. While the canvas is zoomed
/// (an ancestor is magnified) SwiftUI finds the wrong spot for a click (its
/// hit test is off by the zoom) and drops clicks on its own controls
/// (spike check S5, and the apps): so then a click in a pane goes to
/// that pane, bar buttons take their own clicks, and any other goes to the
/// card, which a double click zooms to 100%. Only the part of a pane that
/// shows counts: a short screen's pane is drawn lower, cut off under the
/// bottom bar (SurfaceScrollView.lowered). Near 100% the canvas goes there
/// first, so the click lands (CanvasController).
final class CardTerminalHost: NSHostingView<CardTerminal> {
    weak var card: CardController?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // At 100% SwiftUI finds its panes itself, and its own controls over
        // them (search bar, dividers, grab handle) must keep their clicks.
        guard let card, let superview, (enclosingScrollView?.magnification ?? 1) != 1 else {
            return super.hitTest(point)
        }
        guard frame.contains(point) else { return nil }
        // The new terminal's question covers the panes: its buttons take the
        // clicks, and the rest go to the card.
        if card.sidebar.newWindowPrompt != nil {
            return OrcaBarClickView.find(in: self, at: convert(point, from: superview), clipped: false)
                ?? enclosingCardView
        }
        for pane in card.surfaceTree where pane.isShown(in: self) {
            if pane.visibleRect.contains(pane.convert(point, from: superview)) { return pane }
        }
        if point.y >= frame.maxY - card.sidebar.barHeight,
           card.sidebar.active?.presentation != .window,
           let target = OrcaBarClickView.find(in: self, at: convert(point, from: superview)) {
            return target
        }
        return enclosingCardView
    }

    /// Zoomed, SwiftUI's own accessibility hit test loops until the stack
    /// runs out, and Lostty crashes, when an accessibility app (Rectangle
    /// asks on every click) asks what's under a point off the panes, the
    /// bottom bar's. So zoomed, a pane answers for itself and the rest of
    /// the card is this one element, as clicks there go to the card.
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let card, let window, (enclosingScrollView?.magnification ?? 1) != 1 else {
            return super.accessibilityHitTest(point)
        }
        let inWindow = window.convertPoint(fromScreen: point)
        for pane in card.surfaceTree where pane.isShown(in: self) {
            if pane.visibleRect.contains(pane.convert(inWindow, from: nil)) { return pane }
        }
        return self
    }

    private var enclosingCardView: CardView? {
        var view = superview
        while let next = view, !(next is CardView) { view = next.superview }
        return view as? CardView
    }
}

/// A strip along a card's or zone's edge, or a square at its corner, that
/// resizes it by dragging.
final class CardEdgeHandle: NSView {
    let edges: CanvasModel.Edges
    private let currentFrame: () -> CGRect?
    private let resize: (CGRect) -> Void
    /// Told when a drag starts and ends (a terminal card holds its grids).
    private let hold: (Bool) -> Void
    private var start: (point: CGPoint, frame: CGRect)?

    init(
        edges: CanvasModel.Edges, frame: @escaping () -> CGRect?, resize: @escaping (CGRect) -> Void,
        hold: @escaping (Bool) -> Void = { _ in }
    ) {
        self.edges = edges
        currentFrame = frame
        self.resize = resize
        self.hold = hold
        super.init(frame: .zero)
    }

    /// Card `id`'s: it settles once let go.
    convenience init(edges: CanvasModel.Edges, id: UUID, canvas: CanvasController, hold: @escaping (Bool) -> Void = { _ in }) {
        self.init(
            edges: edges,
            frame: { [weak canvas] in canvas?.model.card(id)?.frame },
            resize: { [weak canvas] frame in canvas?.setFrame(frame, of: id) },
            hold: { [weak canvas] holding in
                hold(holding)
                guard let canvas else { return }
                if holding {
                    canvas.moveBefore = canvas.model.zoneSnapshot(cards: [id])
                } else {
                    canvas.registerMoveUndo("Resize")
                    canvas.cardFrameDidSettle()
                }
            })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: Self.cursor(for: edges))
    }

    /// A window's resize cursor for the edge or corner: diagonal at the
    /// corners from macOS 15 (a crosshair before).
    static func cursor(for edges: CanvasModel.Edges) -> NSCursor {
        guard #available(macOS 15, *) else {
            return switch edges {
            case .left, .right: .resizeLeftRight
            case .top, .bottom: .resizeUpDown
            default: .crosshair
            }
        }
        let position: NSCursor.FrameResizePosition = switch edges {
        case .left: .left
        case .right: .right
        case .top: .top
        case .bottom: .bottom
        case [.left, .top]: .topLeft
        case [.right, .top]: .topRight
        case [.left, .bottom]: .bottomLeft
        default: .bottomRight
        }
        return .frameResize(position: position, directions: .all)
    }

    override func mouseDown(with event: NSEvent) {
        guard let frame = currentFrame(), let point = documentPoint(event) else { return }
        start = (point, frame)
        hold(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let point = documentPoint(event) else { return }
        let delta = CGSize(width: point.x - start.point.x, height: point.y - start.point.y)
        resize(CanvasModel.resized(start.frame, edges: edges, by: delta))
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        hold(false)
    }

    /// Where `event` is on the canvas document, however zoomed.
    private func documentPoint(_ event: NSEvent) -> CGPoint? {
        enclosingScrollView?.documentView?.convert(event.locationInWindow, from: nil)
    }
}

/// A card's zone tint: takes no clicks.
final class CardTintView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A hosting view that never takes clicks, so they reach the view under it.
/// Zoomed, it's one accessibility element, as SwiftUI's own accessibility
/// hit test loops until Lostty crashes (CardTerminalHost).
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        (enclosingScrollView?.magnification ?? 1) != 1 ? self : super.accessibilityHitTest(point)
    }
}
#endif
