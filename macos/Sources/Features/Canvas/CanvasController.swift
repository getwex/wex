#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Lostty Beta's canvas: one window that is an infinite whiteboard of
/// terminal cards. Owns the window, the cards' layout (CanvasModel) and
/// the cards (CardController, one per split group). Closing the window
/// hides it; its terminals keep running.
@MainActor
/// The canvas's window. While a view is open over everything (Wex's page popup), nothing behind it
/// takes the keyboard or lights up under the pointer.
final class CanvasWindow: NSWindow {
    weak var shield: NSView?

    private func behind(_ responder: NSResponder?) -> Bool {
        guard let shield else { return false }
        return !((responder as? NSView)?.isDescendant(of: shield) ?? false)
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        behind(responder) ? false : super.makeFirstResponder(responder)
    }

    /// ⌘C, ⌘V and ⌘X are a pane's own keybindings, not the Edit menu's, so text outside a pane (a box, or
    /// words selected on a page) gets them here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           let responder = firstResponder, !(responder is Ghostty.SurfaceView) {
            let action: Selector? = switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "x": #selector(NSText.cut(_:))
            default: nil
            }
            if let action, responder.tryToPerform(action, with: nil) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// A tracking area outside the shield. WebKit's belong to an object of its own, not a view, so
    /// the shield is searched for the view that holds the area.
    private func behind(_ area: NSTrackingArea?) -> Bool {
        guard let shield, let area else { return shield != nil }
        if let view = area.owner as? NSView { return !view.isDescendant(of: shield) }
        func holds(_ view: NSView) -> Bool {
            view.trackingAreas.contains { $0 === area } || view.subviews.contains(where: holds)
        }
        return !holds(shield)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .mouseEntered || event.type == .mouseExited || event.type == .cursorUpdate,
           behind(event.trackingArea) { return }
        // A move goes only to what's under the pointer in the shield (a page's own hover), not to
        // the hover of every view behind it.
        if event.type == .mouseMoved, let shield {
            shield.hitTest(shield.superview?.convert(event.locationInWindow, from: nil) ?? .zero)?.mouseMoved(with: event)
            return
        }
        // AppKit keeps a press in the title bar's strip for the window; a zone's gear there takes its own.
        if event.type == .leftMouseDown, shield == nil, event.locationInWindow.y > contentLayoutRect.maxY,
           let gear = contentView?.superview?.hitTest(event.locationInWindow) as? CanvasZoneGear {
            gear.mouseDown(with: event)
            return
        }
        super.sendEvent(event)
    }
}

final class CanvasController: NSWindowController, NSWindowDelegate {
    /// The app's one canvas, made the first time it's opened or restored.
    /// Set only by `show(_:freshCard:)` and `restore(_:state:)`.
    static var shared: CanvasController?
    /// Screen points a press may move and still be a click.
    static let clickWobble: CGFloat = 3

    /// The canvas while it's the key window: where ⌘N makes a card.
    static var key: CanvasController? {
        shared.flatMap { $0.window?.isKeyWindow == true ? $0 : nil }
    }

    /// Every card's controller, for the app's pane lookups.
    nonisolated static var allCards: [CardController] {
        onMain { shared?.cards ?? [] }
    }

    /// Closed cards kept so Undo can bring one back.
    static let retiredLimit = 10

    let ghostty: Ghostty.App
    private(set) var model = CanvasModel()
    /// In the order they were added; `model.cards` has them back to front.
    private(set) var cards: [CardController] = []
    /// The card holding keyboard focus, or that last held it.
    private(set) weak var focusedCard: CardController?
    private weak var lastFocusedCard: CardController?
    /// The canvas's tickets, kept while no panel is open. Every panel lists
    /// them.
    private(set) var tickets: [CanvasTicket] = []
    /// The zone of the card focused last, kept after its cards close.
    private var lastZone: UUID?
    /// The last click on empty canvas outside every zone, while nothing was focused since: ⌘N and ⌘T
    /// make a card there, in your home folder.
    private var outsideSpot: CGPoint?
    /// The open tickets panels' cards. They share `model` with the terminal
    /// cards, so they stack, block clicks and fit to view alike.
    private(set) var ticketPanels: [UUID: TicketBoardView] = [:]
    /// An edition's own cards (macos/Sources/Editions): moved, stacked and
    /// zoned like any card, never saved with the canvas.
    private(set) var editionItems: [UUID: NSView & CanvasStacked] = [:]
    /// Queued tickets the owner pressed Start on, or sent back: they go in
    /// when their agent is free, auto-start or not. Not saved. Written by
    /// CanvasController+Board alone.
    var startedByHand: Set<String> = []
    /// The delivery attempt waiting to run (CanvasController+Board).
    var deliveryWork: DispatchWorkItem?
    /// Each pane `lostty +agent open` made, with the pane that asked:
    /// where its `+agent report` goes.
    var agentOpeners: [UUID: UUID] = [:]
    /// What Lostty has to tell each pane, typed in once its Claude is free
    /// (CanvasController+Agents).
    var agentInbox: [UUID: [String]] = [:]
    /// A new ticket's sheet left open in a panel since closed: the next
    /// panel opened takes it.
    var parkedDraft: CanvasTicket? {
        didSet { if parkedDraft != oldValue { saveSoon() } }
    }
    /// The title bar's pill follows the focused card's pane. (Each card has
    /// its own bottom bar.)
    let sidebar = ExtensionSidebarModel()

    let surface = CanvasSurfaceView()
    var scrollView: CanvasScrollView { surface.scrollView }
    private(set) var views: [UUID: CardView] = [:]
    /// Closed cards with where they were, newest last, for Undo.
    private var retired: [(card: CardController, frame: CGRect)] = []
    /// The selected cards, of either kind: a marquee's, ⇧-clicks' or ⌘A's.
    var selection: Set<UUID> = [] {
        didSet {
            guard selection != oldValue else { return }
            if selection.isEmpty { selectedZones = [] }
            selectionDidChange()
        }
    }
    /// The zones a marquee wholly covered: they move with the selection.
    var selectedZones: Set<UUID> = [] {
        didSet { if selectedZones != oldValue { updateSelectionOutline() } }
    }
    /// What a marquee under way adds to: the selection it started with
    /// under ⇧, else nothing.
    var marqueeBase: Set<UUID>?
    var marqueeZoneBase: Set<UUID> = []
    /// A move of the selection with zones in it: the zones it moves, where
    /// everything was before, and how far it has gone.
    var zoneMove: (zones: Set<UUID>, before: CanvasZoneSnapshot, delta: CGSize)?
    /// Where the cards and zones a move or resize under way started, for
    /// its Undo.
    var moveBefore: CanvasZoneSnapshot?
    /// Cards dragged near the canvas's edge pan it (CanvasDragPan).
    var dragPanning: CanvasDragPan?
    /// A move of cards is under way; Esc cancelled it, so the rest of its
    /// drag does nothing.
    var moveUnderWay = false
    var moveCancelled = false

    private var pendingCursorCause: (cause: BugStateCause, detail: String)?

    private func withCursorCause(_ cause: BugStateCause, _ detail: String, _ body: () -> Void) {
        let prev = pendingCursorCause
        pendingCursorCause = (cause, detail)
        defer { pendingCursorCause = prev }
        body()
    }
    var drawsZone = false {
        didSet {
            if drawsZone != oldValue {
                let info = pendingCursorCause ?? (.unknown, "directMutation")
                BugRecorder.shared.recordStateChange(
                    feature: "canvas.cursor",
                    key: "drawsZone",
                    oldState: String(oldValue),
                    newState: String(drawsZone),
                    cause: info.cause,
                    detail: info.detail
                )
                updateGroupHover(at: window?.mouseLocationOutsideOfEventStream ?? .zero)
            }
        }
    }
    /// Select mode: a double click on the bare canvas turns it on or off,
    /// Esc turns it off. In it a plain drag draws the marquee, over the cards too, and the
    /// pointer is a crosshair in the selection's color.
    var selects = false {
        didSet {
            guard selects != oldValue else { return }
            CursorTrace.log.notice("select mode \(self.selects ? "on" : "off", privacy: .public)")
            let info = pendingCursorCause ?? (.unknown, "directMutation")
            BugRecorder.shared.recordStateChange(
                feature: "canvas.cursor",
                key: "selects",
                oldState: String(oldValue),
                newState: String(selects),
                cause: info.cause,
                detail: info.detail
            )
            updateGroupHover(at: window?.mouseLocationOutsideOfEventStream ?? .zero)
        }
    }
    /// The layout Re-organize uses, chosen on the selection's bar.
    var tidyLayout = CanvasModel.Tidy.row
    /// A press on the selection under way: where it started, the card or
    /// zone under it, where the cards were, and whether it has moved.
    var groupDrag: (point: CGPoint, id: UUID, origins: [UUID: CGPoint], moved: Bool)?
    /// Where a marquee that started over a card began, in document points.
    var cardMarquee: CGPoint?
    /// The canvas sets the cursor (`updateGroupHover`), the panes' own
    /// cursors off.
    var ownsCursor = false {
        didSet {
            if ownsCursor != oldValue {
                BugRecorder.shared.recordStateChange(
                    feature: "canvas.cursor",
                    key: "ownsCursor",
                    oldState: String(oldValue),
                    newState: String(ownsCursor),
                    cause: .view,
                    detail: "updateGroupHover"
                )
            }
        }
    }
    /// The cards a drag draws away from their views' frames (`show`).
    private var dragShown: Set<UUID> = []
    /// Cards whose panes are moving to a window: gone for good, not for Undo.
    private var moving: Set<UUID> = []
    private var zoneResizeStart: CanvasZoneSnapshot?
    private(set) var membership = (panes: CanvasPaneZones(), model: CanvasModel())
    private var zoneFiles: [UUID: CanvasZoneFile] = [:]
    /// What each pane outside its project's domains said it works on
    /// (`lostty +ticket working`), kept in its zone folder across launches.
    lazy var featureClaims: [UUID: [String]] = zoneStore.claims()
    /// Each pane's name as the owner sees it, where an edition shows one (the Orca side menu).
    var shownNames: [UUID: String] = [:]
    let zoneStore = CanvasZoneStore.standard
    private(set) var tmuxSessions: [TmuxSession] = []
    /// Each tmux session's Claude's name (ClaudeSessionNames).
    private var agentNames: [String: String] = [:]
    /// The zoom the terminals last rendered at.
    var settledZoom: CGFloat = 1
    /// The zoom the hairlines were last sized for.
    private var hairlineZoom: CGFloat = 0
    var settleWork: DispatchWorkItem?
    /// The glide to a card under way (CanvasController+Glide).
    var glide: CanvasGlide?
    /// The canvas was drawn somewhere new (a glide, a pinch): the wex minimap follows.
    var wexShownMoved: (() -> Void)?
    var waits = CanvasWaits()
    /// The view to show when the window first opens (a restored canvas's).
    var pendingView: (center: CGPoint, zoom: CGFloat)?
    var isEmpty: Bool { model.cards.isEmpty && model.zones.isEmpty }
    /// Whether the view was set the first time the window showed.
    private(set) var placed = false
    private var eventMonitor: Any?
    private var cancellables: Set<AnyCancellable> = []
    var sleepTimer: Timer?
    var strainWatch: AnyCancellable?
    var lidWatch: AnyCancellable?

    /// Opens the canvas, making it the first time; an empty canvas gets a
    /// fresh card unless panes are about to move in.
    @discardableResult
    static func show(_ ghostty: Ghostty.App) -> CanvasController {
        let canvas = shared ?? CanvasController(ghostty)
        shared = canvas
        canvas.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        return canvas
    }

    /// Lostty's terminals live on the canvas, never in a window of their
    /// own: a new window is a new card, with the canvas brought forward.
    @discardableResult
    static func newWindow(_ ghostty: Ghostty.App, config: Ghostty.SurfaceConfiguration? = nil, folder: String? = nil)
        -> (card: CardController, config: Ghostty.SurfaceConfiguration?) {
        show(ghostty).newCard(baseConfig: config, folder: folder)
    }

    /// Panes that once made a window of their own: a card of them.
    @discardableResult
    static func newWindow(_ ghostty: Ghostty.App, tree: SplitTree<Ghostty.SurfaceView>) -> CardController {
        let canvas = show(ghostty)
        let card = canvas.addCard(tree: tree, focused: tree.root?.leftmostLeaf())
        canvas.focus(card)
        return card
    }

    init(_ ghostty: Ghostty.App) {
        self.ghostty = ghostty
        let window = CanvasWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Canvas"
        // wex: the side menu and the canvas run up under a see-through title bar.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.tabbingMode = .disallowed
        // Saved with the app's own state (CanvasRestorableState): window
        // restoration skips hidden windows, and a hidden canvas still holds
        // running terminals.
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 320)
        super.init(window: window)
        window.delegate = self
        // Plain AppKit, not in an NSHostingView: AppKit then hit tests the
        // cards for an accessibility app, and each answers as it's zoomed.
        window.contentView = WexCanvasContent(surface: surface, canvas: self)
        if !window.setFrameUsingName("LosttyCanvas") { window.center() }
        window.setFrameAutosaveName("LosttyCanvas")
        observe()
        // A window dragged onto the title bar moves onto the canvas.
        CanvasDrop.shared.start()
        surface.dockState.canvas = self
        orcaStartBoard()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// A key nothing on the canvas takes is dropped, not beeped at.
    override func noResponder(for eventSelector: Selector) {
        guard eventSelector != #selector(NSResponder.keyDown(with:)) else { return }
        super.noResponder(for: eventSelector)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        placeIfNeeded()
        updateVisibility()
    }

    /// The first time the window shows (by ⌃⌘K, or a pane brought forward):
    /// lay out, then show the restored view or the middle.
    private func placeIfNeeded() {
        guard !placed, window?.isVisible == true else { return }
        placed = true
        window?.contentView?.layoutSubtreeIfNeeded()
        let view = pendingView ?? wexFirstView
        pendingView = nil
        scrollView.magnification = CanvasZoom.clamped(view.zoom)
        center(on: view.center)
        settleZoom()
    }

    private func observe() {
        let document = scrollView.document
        document.clicked = { [weak self, weak document] adding in
            self?.canvasClicked(at: document?.start)
            self?.marqueeBegan(adding: adding)
        }
        document.marquees = { [weak self] event in
            event.modifierFlags.contains(.shift) || self?.drawsZone == true || self?.selects == true
        }
        document.doubleClicked = { [weak self] in
            guard let self, !drawsZone else { return }
            self.withCursorCause(.click, "canvasDoubleClick") { self.selects.toggle() }
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        document.dragged = { [weak self] rect in self?.marqueeMoved(to: rect) }
        document.dragEnded = { [weak self] in self?.marqueeEnded() }
        document.selectedAll = { [weak self] in self?.selectAllCards() }
        document.deselected = { [weak self] in
            self?.selection = []
            self?.withCursorCause(.view, "deselected") {
                self?.drawsZone = false
                self?.selects = false
            }
        }
        surface.zones.canvas = self
        surface.kin.canvas = self
        document.typed = { [weak self] key in self?.shortcut(key) ?? false }
        document.nudged = { [weak self] delta in self?.nudgeSelection(by: delta) ?? false }
        surface.addMenu.chose = { [weak self] item in self?.add(item) }
        surface.addMenu.choseAgent = { [weak self] recipe in self?.newAgent(recipe) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(canvasMoved), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        surface.shownMoved = { [weak self] in
            self?.updateVisibility()
            self?.updateHairlines()
            self?.wexShownMoved?()
        }
        scrollView.userMoves = { [weak self] in self?.stopGlide(keep: true) }
        scrollView.focusedPane = { [weak self] in self?.focusedCard?.focusedSurface }
        // Focus follows the window's first responder: whichever card holds
        // it is the focused card.
        window?.publisher(for: \.firstResponder)
            .sink { [weak self] responder in self?.firstResponderChanged(responder) }
            .store(in: &cancellables)
        ClaudeRuntime.shared.$awaiting
            .sink { [weak self] awaiting in
                self?.waits.update(awaiting: awaiting, now: Date())
                self?.surface.updateArrows()
            }
            .store(in: &cancellables)
        NotificationPreferences.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.surface.updateArrows() }
            .store(in: &cancellables)
        // Titles change without the canvas moving: while any terminal waits, its arrow reads its title again each second.
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in
                guard let self, !self.waits.order.isEmpty else { return }
                self.surface.updateArrows()
            }
            .store(in: &cancellables)
        surface.arrowTargets = { [weak self] in self?.arrowTargets() ?? [] }
        surface.arrowsReached = { [weak self] panes in self?.flashArrival(panes) }
        surface.arrows.state.open = { [weak self] pane in self?.goToWaiting(pane) }
        surface.trailState.open = { [weak self] card in self?.zoom(toCard: card) }
        ClaudeRuntime.shared.$phases
            .map { Set($0.keys) }
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.deliverSoon()
                self?.readAgentNames()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .losttySessionsChanged)
            .sink { [weak self] _ in self?.tmuxSessionsDidChange() }
            .store(in: &cancellables)
        PaneSleep.shared.$phases
            .map { $0.mapValues(\.agent.name) }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                for card in self?.cards ?? [] { card.applyTitleToWindow() }
            }
            .store(in: &cancellables)
        watchForSleep()
        // A terminal has no use for pinches, so pinching anywhere but over a
        // visual card's page (which zooms the page) zooms the canvas. (Scrolling over a pane, which pans the canvas, is the
        // pane's to pass on: a scroll-wheel monitor would turn off AppKit's
        // smooth, off-main-thread scrolling.)
        // A click on the tickets panel focuses it first, wherever it lands
        // (its rows and fields take the click themselves). A click on a card
        // changes the selection first, and a press on a group of selected
        // cards drags them all.
        let events: NSEvent.EventTypeMask = [.magnify, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved, .keyDown]
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            guard let self, event.window === window else { return event }
            // Wex's page popup, open over the canvas, keeps its clicks, moves and pinches to itself.
            if orcaPopupTakes(event) { return event }
            // A click lands where the canvas is drawn: a pan's momentum, a
            // glide or a pinch drawn elsewhere scrolls there first.
            if event.type == .leftMouseDown || event.type == .rightMouseDown, scrollView.drawn != nil {
                stopGlide(keep: true)
                scrollView.settleDrawn()
            }
            if event.type == .leftMouseDown { scrollView.clickEndsPan() }
            switch event.type {
            case .magnify:
                if orcaPageZooms(event) { return event }
                stopGlide(keep: true)
                scrollView.magnify(with: event)
                return nil
            case .leftMouseDown:
                endGroupDrag()
                wakeClicked(event)
                if drawsZone, hit(at: event.locationInWindow) !== scrollView.document {
                    self.withCursorCause(.click, "clickOffBareCanvas") { self.drawsZone = false }
                }
                if cardMarqueeBegan(event) || groupPressed(event) || selectionClicked(event) { return nil }
                // Zoomed, a click on a card's controls finds only the card
                // (CardTerminalHost): at 100% the same click finds them.
                if scrollView.magnification != 1, CanvasZoom.nearActual.contains(scrollView.magnification),
                   hit(at: event.locationInWindow) is CanvasStacked {
                    scrollView.zoomToActual(around: event.locationInWindow)
                    settleZoom()
                }
                zoomClicked(event)
                ticketClicked(event)
                agentViewClicked(event)
                return event
            case .rightMouseDown:
                ticketClicked(event)
                return event
            case .leftMouseDragged, .leftMouseUp:
                return cardMarqueeDragged(event) || groupDragged(event) ? nil : event
            case .keyDown:
                return event.keyCode == 53 && cancelMove() ? nil : event
            default:
                updateGroupHover(at: event.locationInWindow)
                orcaTetherHover(at: event.locationInWindow)
                return event
            }
        }
    }

    // MARK: Cards

    /// A new card with one fresh terminal, in the middle of the view; in a
    /// zone, starting in its folder. With no `baseConfig` to start from, it
    /// goes in the zone under the pointer, else the zone you were last in
    /// while that's in view, else the one in the middle of the view, which
    /// grows to hold it. `config` is what it started with.
    @discardableResult
    /// `folder`, when given, wins over the zone's: a terminal asked for in a
    /// folder starts there wherever its card lands.
    func newCard(baseConfig: Ghostty.SurfaceConfiguration? = nil, folder: String? = nil)
        -> (card: CardController, config: Ghostty.SurfaceConfiguration?) {
        let visible = scrollView.documentVisibleRect
        if pointerZone == nil, let spot = outsideSpot, visible.contains(spot) { return newCardOutside() }
        guard baseConfig == nil, let zone = model.newCardZone(last: pointerZone ?? lastZone, in: visible),
              let zoneFrame = model.zone(zone)?.frame else {
            let frame = model.placement(in: visible)
            return newCard(at: frame, zone: model.zone(for: frame), baseConfig: baseConfig, folder: folder)
        }
        let frame = model.placement(in: visible.intersection(zoneFrame))
        if model.growZone(zone, toHold: frame) { zonesDidChange() }
        return newCard(at: frame, zone: model.zone(for: frame) ?? zone, baseConfig: nil)
    }

    /// ⌘N: a new card outside every zone, in the home folder: where you last clicked on empty canvas
    /// while that's in view, else the middle of the view, moved clear of the zones.
    @discardableResult
    func newCardOutside() -> (card: CardController, config: Ghostty.SurfaceConfiguration?) {
        let visible = scrollView.documentVisibleRect
        let spot = outsideSpot.flatMap { visible.contains($0) ? $0 : nil } ?? CGPoint(x: visible.midX, y: visible.midY)
        let size = CanvasModel.newCardSize
        let frame = model.placement(size: size, in: CGRect(x: spot.x - size.width / 2, y: spot.y - size.height / 2,
                                                             width: size.width, height: size.height))
        return newCard(at: model.clearOfZones(frame), zone: nil, baseConfig: nil, folder: NSHomeDirectory())
    }

    /// ⌘T on a card: a new card beside it, as big, its zone growing to
    /// hold it when full, starting where its focused pane is
    /// (`baseConfig`), or in its zone's folder, or in the folder of
    /// `other`'s zone when it lands outside every zone. `folder`, when
    /// given, wins over the zone's.
    @discardableResult
    func newCard(beside other: CardController, baseConfig: Ghostty.SurfaceConfiguration?, folder: String? = nil)
        -> (card: CardController, config: Ghostty.SurfaceConfiguration?) {
        var frame = model.placement(beside: other.id) ?? model.placement(in: scrollView.documentVisibleRect)
        // It grows by that much itself once its own agent is asked something.
        frame.size.height -= other.sidebar.grownForTasks
        if let home = model.card(other.id).flatMap({ model.zone(for: $0.frame) }), model.growZone(home, toHold: frame) {
            zonesDidChange()
        }
        return newCard(at: frame, zone: model.startZone(beside: other.id, at: frame), baseConfig: baseConfig, folder: folder)
    }

    /// Where a new agent's card goes in zone `id`: its first free spot; else
    /// the zone grows down, pushing what's below (wex); else in its middle,
    /// the zone growing to hold it if it can.
    func newCardSpot(in id: UUID) -> CGRect {
        let size = WexCanvas.agentCardSize
        guard let zone = model.zone(id) else { return model.placement(size: size, in: scrollView.documentVisibleRect) }
        if let spot = model.wexFreeSpot(in: zone, size: size) { return spot }
        var grown = model
        if let spot = grown.wexGrowDown(id, toHold: size) {
            let moved = grown.cards.filter { model.card($0.id)?.frame != $0.frame }
            model = grown
            for card in moved { setFrame(card.frame, of: card.id) }
            zonesDidChange()
            return spot
        }
        let frame = model.placement(size: size, in: zone.frame)
        if model.growZone(id, toHold: frame) { zonesDidChange() }
        return frame
    }

    func newCard(
        at frame: CGRect, zone: UUID?, baseConfig: Ghostty.SurfaceConfiguration?, folder: String? = nil
    ) -> (card: CardController, config: Ghostty.SurfaceConfiguration?) {
        var config = baseConfig
        // With no folder to start in (a zone without one), home: never the
        // folder of whichever terminal had focus.
        let start = folder ?? zone.flatMap({ model.startFolder(ofZone: $0) })
        if let start = start.flatMap({ Self.isFolder($0) ? $0 : nil }) ?? (config == nil ? NSHomeDirectory() : nil) {
            config = config ?? Ghostty.SurfaceConfiguration()
            config?.workingDirectory = start
        }
        let card = CardController(ghostty, canvas: self, baseConfig: config)
        add(card, frame: frame)
        focus(card)
        return (card, config)
    }

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// A card holding `tree`: panes moved in from a window, or restored.
    @discardableResult
    func addCard(
        tree: SplitTree<Ghostty.SurfaceView>, frame: CGRect? = nil, focused: Ghostty.SurfaceView? = nil
    ) -> CardController {
        let card = CardController(ghostty, canvas: self, tree: tree)
        if let focused, tree.contains(focused) {
            card.focusedSurface = focused
            card.sidebar.focusedSurfaceID = focused.id
        }
        add(card, frame: frame ?? model.placement(size: Self.cardSize(for: tree), in: scrollView.documentVisibleRect))
        return card
    }

    /// Big enough for `tree`'s panes as they were last laid out, plus a header.
    static func cardSize(for tree: SplitTree<Ghostty.SurfaceView>) -> CGSize {
        let panes = tree.viewBounds()
        guard panes.width > 0, panes.height > 0 else { return CanvasModel.newCardSize }
        return CGSize(width: panes.width, height: panes.height + CardView.chromeHeight)
    }

    private func add(_ card: CardController, frame: CGRect) {
        cards.append(card)
        model.add(card.id, frame: frame)
        let view = CardView(card: card, canvas: self)
        views[card.id] = view
        scrollView.document.addSubview(view)
        restack()
        if let placed = model.card(card.id)?.frame { view.frame = placed }
        updateVisibility()
        saveSoon()
        for surface in card.surfaceTree { surface.canvasZoomDidSettle(settledZoom) }
        showTicketKeys()
        zoneMembershipDidChange()
    }

    /// Whether a click at `point` (in the window) is on the + menu or a
    /// notification, over the cards.
    func floats(at point: NSPoint) -> Bool {
        surface.floats(at: point) || orcaPopupCovers(point)
    }

    func card(holding surface: Ghostty.SurfaceView) -> CardController? {
        cards.first { $0.surfaceTree.contains(surface) }
    }

    private func add(_ item: CanvasAddMenuView.Item) {
        withCursorCause(.click, "addMenu") { drawsZone = false }
        switch item {
        case .terminal:
            let made = newCard()
            NewWindowChoice.ask(made.card, config: made.config)
        case .agent: surface.addMenu.openAgents()
        case .zone: startDrawingZone()
        case .race: showRaceSheet()
        }
    }

    /// The canvas's one-letter keys, while nothing has the keyboard: the
    /// + menu's items' (T, A, Z, R), M, which opens the tickets panel, and
    /// D, which brings the dock out or puts it away. True when `key` was
    /// one.
    private func shortcut(_ key: String) -> Bool {
        if key == "d" {
            surface.dockState.shown.toggle()
            return true
        }
        if key == "m" {
            showTickets()
            return true
        }
        guard let item = CanvasAddMenuView.Item.allCases.first(where: { $0.key == key }) else { return false }
        add(item)
        return true
    }

    /// Where ⌘T and ⌘N start from: the focused card, or with none (a click
    /// between the cards, a tickets panel) the last one, while it's open.
    /// None while the pointer is over another zone than that card's: the
    /// new card goes in the zone you point at.
    var workingCard: CardController? {
        let card = focusedCard ?? lastFocusedCard.flatMap { last in cards.contains { $0 === last } ? last : nil }
        guard let pointer = pointerZone else { return card }
        let home = card.flatMap { model.card($0.id) }.flatMap { model.zone(for: $0.frame) }
        return pointer == home ? card : nil
    }

    /// The zone under the pointer while it's over the canvas in front.
    private var pointerZone: UUID? {
        guard let window, window.isKeyWindow else { return nil }
        let point = scrollView.document.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard scrollView.documentVisibleRect.contains(point) else { return nil }
        return model.zone(for: CGRect(origin: point, size: .zero))
    }

    /// The project a card outside every zone still works in: its pane's folder is in that project
    /// zone's folder (a worktree in it counts). Nil inside a zone, or for a folder of no project.
    func outsideProject(of card: CardController) -> String? {
        guard let frame = model.card(card.id)?.frame, model.zone(for: frame) == nil,
              let pwd = (card.focusedSurface ?? card.surfaceTree.first { _ in true })?.pwd else { return nil }
        let here = URL(fileURLWithPath: pwd).resolvingSymlinksInPath().path + "/"
        for zone in model.zones where zone.parent == nil {
            guard let folder = model.startFolder(ofZone: zone.id) else { continue }
            if here.hasPrefix(URL(fileURLWithPath: folder).resolvingSymlinksInPath().path + "/") { return zone.name }
        }
        return nil
    }

    /// A new card beside `card`, in your home folder: a fresh start for one that left its project.
    func startFresh(beside card: CardController) {
        let made = newCard(beside: card, baseConfig: nil, folder: NSHomeDirectory())
        NewWindowChoice.ask(made.card, config: made.config)
    }

    /// Keyboard focus to `card`'s focused pane.
    func focus(_ card: CardController) {
        guard let surface = card.focusedSurface ?? card.surfaceTree.first else { return }
        card.focusSurface(surface)
    }

    private func firstResponderChanged(_ responder: NSResponder?) {
        guard let surface = responder as? Ghostty.SurfaceView, let card = card(holding: surface) else { return }
        card.focusedSurfaceDidChange(to: surface)
        // Orca: Ghostty moves the keyboard to the pane a beat after the card takes a click; while the
        // Wex view covers the pane, its box gets it back.
        if let panel = views[card.id]?.agentView, panel.model.showing {
            DispatchQueue.main.async { panel.takeFocus() }
        }
    }

    /// A click on a card's Wex view makes the card the active one, through the pane under it; the
    /// view keeps the click for its own buttons and text.
    private func agentViewClicked(_ event: NSEvent) {
        guard !floats(at: event.locationInWindow) else { return }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        guard let id = model.card(at: point), let panel = views[id]?.agentView, panel.model.showing,
              panel.covers(event.locationInWindow),
              let card = cards.first(where: { $0.id == id }),
              focusedCard !== card || (window?.firstResponder as? NSView)?.isDescendant(of: panel) != true,
              let surface = card.focusedSurface ?? card.surfaceTree.first else { return }
        window?.makeFirstResponder(surface)
    }

    /// A click on the canvas itself, between the cards, lets go of the
    /// focused card: no pane has the keyboard, and scrolling pans the canvas
    /// over every pane. A click in another zone than the last card's makes
    /// it the zone the next new card goes in.
    private func canvasClicked(at point: CGPoint? = nil) {
        if let point, let zone = model.zone(for: CGRect(origin: point, size: .zero)), zone != lastZone {
            lastZone = zone
            lastFocusedCard = nil
        }
        // Outside every zone: the next new card goes here, not into the zone you were last in.
        outsideSpot = nil
        if let point, model.zone(for: CGRect(origin: point, size: .zero)) == nil {
            outsideSpot = point
            lastZone = nil
            lastFocusedCard = nil
        }
        for panel in ticketPanels.values { panel.isFocusedCard = false }
        guard let previous = focusedCard else {
            // Out of a ticket's field, too.
            window?.makeFirstResponder(scrollView.document)
            return
        }
        focusedCard = nil
        window?.makeFirstResponder(scrollView.document)
        letGo(of: previous)
    }

    /// `previous` is no longer the focused card: its panes, the title bar's
    /// pill and its look follow.
    private func letGo(of previous: CardController) {
        previous.syncFocusToSurfaceTree()
        sidebar.focusedSurfaceID = nil
        for view in views.values { view.isFocusedCard = false }
        surface.kin.refresh()
        BugRecorder.shared.recordFocus(
            kind: "cardBlur",
            windowNumber: window?.windowNumber,
            windowTitle: window?.title,
            targetDescription: previous.id.uuidString
        )
    }

    /// A card's pane is taking keyboard focus: the card is the focused one
    /// from now on (before its pane is, so the pane never blinks unfocused),
    /// in front.
    func cardWillFocus(_ card: CardController) {
        lastZone = model.card(card.id).flatMap { model.zone(for: $0.frame) }
        outsideSpot = nil
        let previous = focusedCard
        focusedCard = card
        lastFocusedCard = card
        guard previous !== card else { return }
        previous?.syncFocusToSurfaceTree()
        bringToFront(card.id)
    }

    /// A card's pane took keyboard focus: the window's title, pill and the
    /// cards' shadows follow it.
    func cardDidFocus(_ card: CardController) {
        card.syncFocusToSurfaceTree()
        card.applyTitleToWindow()
        sidebar.focusedSurfaceID = card.focusedSurface?.id
        for (id, view) in views { view.isFocusedCard = id == card.id }
        for panel in ticketPanels.values { panel.isFocusedCard = false }
        orcaUpdateTether()
        surface.kin.refresh()
        BugRecorder.shared.recordFocus(
            kind: "cardFocus",
            windowNumber: window?.windowNumber,
            windowTitle: window?.title,
            targetDescription: card.focusedSurface?.id.uuidString ?? card.id.uuidString
        )
        BugRecorder.shared.sampleFocusedPaneOutput(in: window, force: true)
    }

    func bringToFront(_ id: UUID) {
        model.bringToFront(id)
        restack()
    }

    /// The cards' views in `model`'s order, over the zones and under
    /// their labels.
    private func restack() {
        for (index, entry) in model.cards.enumerated() { view(entry.id)?.stackIndex = index }
        scrollView.document.restack()
    }

    /// The view of card `id`, of either kind.
    func view(_ id: UUID) -> (NSView & CanvasStacked)? {
        if let card = views[id] { return card }
        return ticketPanels[id] ?? editionItems[id]
    }

    /// The front-most terminal card.
    var frontCard: CardController? {
        model.cards.reversed().lazy.compactMap { entry in self.cards.first { $0.id == entry.id } }.first
    }

    /// Moving or resizing, live.
    /// Zones `ids` moved by `delta` with their domains, unless that breaks
    /// the rules (CanvasModel.shiftZones).
    func shiftZones(_ ids: Set<UUID>, by delta: CGSize) -> Bool {
        model.shiftZones(ids, by: delta)
    }

    func setFrame(_ frame: CGRect, of id: UUID) {
        model.setFrame(frame, of: id)
        if dragShown.contains(id) { placeDragged() }
        if let frame = model.card(id)?.frame { view(id)?.frame = frame }
        if selection.contains(id) { updateSelectionOutline() }
    }

    /// A drag moved card `id` to `frame`: the model has it there now, and
    /// its view is drawn there (`show`).
    func dragFrame(_ frame: CGRect, of id: UUID) {
        model.setFrame(frame, of: id)
        if let frame = model.card(id)?.frame { show(id, at: frame) }
    }

    /// Card `id` drawn at `frame` while a drag goes on, by a layer
    /// transform: moving a view every frame makes AppKit redo every view's
    /// tracking areas and cursor rects. Its view takes the frame once the
    /// drag settles (`placeDragged`).
    private func show(_ id: UUID, at frame: CGRect) {
        guard let view = view(id) else { return }
        dragShown.insert(id)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.layer?.setAffineTransform(
            CGAffineTransform(translationX: frame.minX - view.frame.minX, y: frame.minY - view.frame.minY))
        CATransaction.commit()
        surface.kin.refreshNow()
    }

    /// The cards a drag drew elsewhere take their frames from the model.
    private func placeDragged() {
        guard !dragShown.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for id in dragShown {
            guard let view = view(id) else { continue }
            view.layer?.setAffineTransform(.identity)
            if let frame = model.card(id)?.frame { view.frame = frame }
        }
        CATransaction.commit()
        dragShown = []
    }

    func cardFrameDidSettle() {
        placeDragged()
        relistTickets()
        updateVisibility()
        saveSoon()
        zoneMembershipDidChange()
    }

    /// The zones' views follow `model.zones`, and Zone from Selection
    /// whether it can make one. Membership waits for a resize to settle.
    func zonesDidChange(settled: Bool = true) {
        surface.zones.show(model.zones)
        relistTickets()
        updateSelectionBar()
        saveSoon()
        if settled { zoneMembershipDidChange() }
        deliverSoon()
    }

    /// Adds a zone at `frame`, a domain of `parent` or a project, unless
    /// it breaks the rules.
    func addZone(_ frame: CGRect, parent: UUID?) {
        let before = model.zoneSnapshot()
        guard model.addZone(model.newZone(frame, parent: parent)) else { return }
        registerZoneUndo("New Zone", before)
        zonesDidChange()
    }

    func addZones(_ saved: [CanvasZone]) {
        model.addZones(saved)
        membership.panes = CanvasPaneZones()
        zonesDidChange()
    }

    func zoneFromSelection() {
        guard let around = model.zoneAround(selection) else { return }
        addZone(around.frame, parent: around.parent)
    }

    func startDrawingZone() {
        canvasClicked()
        selection = []
        withCursorCause(.click, "startDrawingZone") { drawsZone = true }
    }

    /// Zone `id` and everything in it drawn `delta` from where they are,
    /// while its label is dragged, when the move keeps the rules; true then.
    /// The model moves only once the drag ends (`moveZone`).
    func previewZoneMove(_ id: UUID, by delta: CGSize) -> Bool {
        var moved = model
        guard let cards = moved.moveZone(id, by: delta) else { return false }
        surface.zones.show(moved.zones)
        for card in cards { if let frame = moved.card(card)?.frame { show(card, at: frame) } }
        updateSelectionOutline(in: moved)
        return true
    }

    /// Moves zone `id` by `delta` with everything in it, or puts it back
    /// where it was when the move breaks the rules.
    func moveZone(_ id: UUID, by delta: CGSize) {
        let held = model.members(of: id)
        let before = model.zoneSnapshot(cards: held)
        if delta != .zero, model.moveZone(id, by: delta) != nil { registerZoneUndo("Move Zone", before) }
        placeDragged()
        for card in held { if let frame = model.card(card)?.frame { view(card)?.frame = frame } }
        zonesDidChange()
        updateSelectionOutline()
        cardFrameDidSettle()
    }

    /// Resizing, live: a frame that breaks the rules leaves it as it was.
    func setZoneFrame(_ frame: CGRect, of id: UUID) {
        guard model.setZoneFrame(frame, of: id) else { return }
        zonesDidChange(settled: false)
    }

    /// A zone resize began, or ended: one Undo for the whole drag.
    func holdZoneResize(_ holding: Bool) {
        if holding {
            zoneResizeStart = model.zoneSnapshot()
            return
        }
        if let start = zoneResizeStart, start.zones != model.zones { registerZoneUndo("Resize Zone", start) }
        zoneResizeStart = nil
        cardFrameDidSettle()
    }

    /// Removes zone `id` and its domains; the cards stay, and the tickets
    /// made in them are in no zone, keeping their keys.
    func removeZone(_ id: UUID) {
        let zones = model.zones
        let gone = model.removeZone(id)
        guard !gone.isEmpty else { return }
        var before = model.zoneSnapshot(tickets: tickets.filter { $0.zone.map(gone.contains) == true })
        before.zones = zones
        registerZoneUndo("Remove Zone", before)
        setTickets(tickets.map { $0.leaving(gone) })
        zonesDidChange()
    }

    /// Undo `action` puts the zones back as `before` had them, and Redo
    /// puts them back as they are now. A zone change is often noticed
    /// late, so it stays undoable for at least a minute unless
    /// `undo-timeout = 0` turns undo off.
    func registerZoneUndo(_ action: String, _ before: CanvasZoneSnapshot) {
        guard let manager = (NSApp.delegate as? AppDelegate)?.undoManager else { return }
        let timeout = ghostty.config.undoTimeout
        manager.setActionName(action)
        manager.registerUndo(withTarget: self, expiresAfter: timeout == .zero ? .zero : max(timeout, .seconds(60))) { canvas in
            canvas.restoreZones(before, action)
        }
    }

    /// Orca's Templates: the zones and cards as `after` lays them out, one Undo, and the canvas
    /// glides to show what moved.
    func applyArrangement(_ after: CanvasZoneSnapshot, _ action: String) {
        let before = model.zoneSnapshot(cards: Set(after.frames.keys))
        registerZoneUndo(action, before)
        model.restore(after)
        for card in after.frames.keys { if let frame = model.card(card)?.frame { view(card)?.frame = frame } }
        zonesDidChange()
        updateSelectionOutline()
        cardFrameDidSettle()
        let moved = after.zones.filter { zone in before.zones.first { $0.id == zone.id }?.frame != zone.frame }.map(\.frame)
            + Array(after.frames.values)
        guard let first = moved.first else { return }
        let rect = moved.dropFirst().reduce(first) { $0.union($1) }
        zoomToFit(rect.insetBy(dx: -CanvasModel.fitMargin, dy: -CanvasModel.fitMargin), atMost: 1)
    }

    private func restoreZones(_ snapshot: CanvasZoneSnapshot, _ action: String) {
        let now = model.zoneSnapshot(
            cards: Set(snapshot.frames.keys), tickets: tickets.filter { $0.key.map(snapshot.ticketZones.keys.contains) == true })
        registerZoneUndo(action, now)
        model.restore(snapshot)
        for card in snapshot.frames.keys { if let frame = model.card(card)?.frame { view(card)?.frame = frame } }
        setTickets(snapshot.restoring(tickets))
        zonesDidChange()
        updateSelectionOutline()
        cardFrameDidSettle()
    }

    /// A pane picked as a project's manager is told its brief once, with
    /// its next prompt; its zone file starts with it from then on.
    func updateZone(_ id: UUID, _ change: (inout CanvasZone) -> Void) {
        let manager = model.zone(id)?.manager
        guard model.updateZone(id, change) else { return }
        zonesDidChange()
        if let picked = model.zone(id)?.manager, picked != manager,
           let brief = model.managerBrief(id, panes: membership.panes, sessions: paneSessions()) {
            zoneStore.appendSay(picked, OrcaHarness.managerBrief(brief))
        }
    }

    func zoomToZone(_ id: UUID) {
        guard let frame = model.zone(id)?.frame else { return }
        zoomToFit(frame.insetBy(dx: -CanvasModel.fitMargin, dy: -CanvasModel.fitMargin))
    }

    /// The terminals in project `id` and its domains, in card order, for
    /// its Manager menu: each pane with its card's title, and its domain's
    /// name.
    func projectTerminals(of id: UUID) -> [TicketBoardSettings.Terminal] {
        cards.flatMap { card in
            let panes = Array(card.surfaceTree)
            return panes.enumerated().compactMap { index, pane -> TicketBoardSettings.Terminal? in
                guard let zone = membership.panes.zones[pane.id], model.projectZone(zone) == id else { return nil }
                let split = panes.count > 1 ? " · pane \(index + 1)" : ""
                let domain = zone == id ? "" : " (\(model.zone(zone)?.name ?? ""))"
                let name = agentName(of: pane.id) ?? card.title + split
                return TicketBoardSettings.Terminal(pane: pane.id, title: name + domain)
            }
        }
    }

    /// The names of the panes in feature `domain`, in card order: each
    /// one's agent, else its card's title, once. Where its tickets go.
    func featureTerminals(_ domain: UUID) -> [String] {
        let names = cards.flatMap { card in
            card.surfaceTree.filter { membership.panes.zones[$0.id] == domain }.map { agentName(of: $0.id) ?? card.title }
        }
        return names.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// A card's panes changed. With none left the card goes, kept a while
    /// for Undo; when Undo gives it its panes back, it returns where it was.
    func cardTreeDidChange(_ card: CardController, from old: SplitTree<Ghostty.SurfaceView>, to new: SplitTree<Ghostty.SurfaceView>) {
        if new.isEmpty {
            retire(card)
        } else if old.isEmpty, let index = retired.firstIndex(where: { $0.card === card }) {
            let frame = retired.remove(at: index).frame
            add(card, frame: frame)
            focus(card)
        }
        OrcaStack.keepOneShown(card)
        updateVisibility()
        views[card.id]?.panesChanged()
        saveSoon()
        for surface in card.surfaceTree { surface.canvasZoomDidSettle(settledZoom) }
        zoneMembershipDidChange()
    }

    /// Works out each pane's zone again (zones spec §5, §9). A pane in a
    /// zone has its zone file, kept current. A pane that moved in or out
    /// is told with its next prompt, and a card that left its project, a
    /// zone still on the canvas, shows a notice. A pane new to the canvas didn't move.
    func zoneMembershipDidChange() {
        let now = model.paneZones(cards.map { ($0.id, $0.surfaceTree.map(\.id)) })
        let before = membership
        membership = (now, model)
        surface.kin.refresh()
        CanvasAttention.shared.canvasChanged(now, model: model)
        for card in model.cards {
            views[card.id]?.zoneTint = model.zone(for: card.frame).flatMap { model.zone($0) }?.color.tint
        }

        for pane in zoneFiles.keys where now.zones[pane] == nil {
            zoneStore.removeZone(pane)
            zoneFiles[pane] = nil
            featureClaims[pane] = nil
        }
        for pane in before.panes.panes.subtracting(now.panes) { zoneStore.removeSay(pane) }
        writeZoneFiles()

        var noticed: Set<UUID> = []
        for move in before.panes.moves(to: now) {
            let left = move.from.flatMap { before.model.zoneTitle($0) }
            if let note = move.to.flatMap(model.zoneMovedIn) ?? left.map(CanvasModel.zoneMovedOut) {
                zoneStore.replaceSay(move.pane, [note, move.to.flatMap { zoneRulesNote($0, pane: move.pane) }]
                    .compactMap { $0 }.joined(separator: "\n"))
            }
            guard let left, model.leftProject(move, before: before.model),
                  let card = cards.first(where: { $0.surfaceTree.contains { $0.id == move.pane } }),
                  noticed.insert(card.id).inserted else { continue }
            noticeLeft(card, zone: left, id: move.from.flatMap(before.model.projectZone),
                       now: move.to.flatMap(model.zoneTitle))
        }
        relistTickets()
        deliverSoon()
    }

    /// Card `card` left zone `zone` (project `id`; now in zone `now`): one
    /// bubble for all the cards that left it, going to the latest.
    private func noticeLeft(_ card: CardController, zone: String, id: UUID?, now: String?) {
        let kind = LosttyNotification.Kind.zoneLeft(zone)
        let name = CanvasModel.noticeTitle(card.title)
        let group = (LosttyNotifications.shared.current(kind)?.group ?? []).filter { $0 != name } + [name]
        LosttyNotifications.shared.post(LosttyNotification(
            kind: kind,
            title: group.count == 1 ? "\(name) left \(zone)" : "\(group.count) cards left \(zone)",
            detail: group.count == 1
                ? now.map { "Now in \($0)." } ?? "It's in no zone now."
                : group.joined(separator: ", "),
            open: { [weak self] in self?.goTo(card.id) },
            group: group,
            zone: id))
    }

    /// Brings the canvas forward, zoomed to card `id`.
    func goTo(_ id: UUID) {
        window?.makeKeyAndOrderFront(nil)
        zoom(toCard: id)
    }

    /// The name of the Claude running in pane `pane`, as its agents call
    /// it, where one runs, or the one sleeping there.
    func agentName(of pane: UUID) -> String? {
        let sessions = TmuxOwnership.showing(pane, ownedBy: ProcessInfo.processInfo.processIdentifier, in: tmuxSessions)
        if let name = sessions.lazy.compactMap({ self.agentNames[$0.name] }).first ?? PaneSleep.shared.phase(pane)?.agent.name {
            return name
        }
        // Codex and Gemini have no session name of their own: their tmux
        // session's, as the phone lists it.
        guard let agent = PaneAgentModels.shared.agents[pane], agent != .claude else { return nil }
        return sessions.first?.name
    }

    /// `pane`'s title: its own; when that is only its folder, the one tmux
    /// holds, else its agent's own name. Reattaching after a restart reports
    /// the folder first and counts on tmux to push the title after, which
    /// can get lost.
    func title(of pane: Ghostty.SurfaceView) -> String {
        guard Self.isFolderTitle(pane.title, pwd: pane.pwd) else { return pane.title }
        let held = TmuxOwnership.showing(pane.id, ownedBy: ProcessInfo.processInfo.processIdentifier, in: tmuxSessions)
            .lazy.compactMap(\.paneTitle).first { !Self.isFolderTitle($0, pwd: pane.pwd) && $0 != ProcessInfo.processInfo.hostName }
        return held ?? agentName(of: pane.id) ?? pane.title
    }

    /// A title that says no more than the folder: empty, the folder, or a path.
    nonisolated static func isFolderTitle(_ title: String, pwd: String?) -> Bool {
        let title = title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty || title == pwd || title.hasPrefix("/") || title.hasPrefix("~")
    }

    /// Reads Claude's session names again, off the main thread; the cards
    /// show the ones that changed.
    private func readAgentNames() {
        Task { @MainActor [weak self] in
            let names = await Task.detached(priority: .utility) { ClaudeSessionNames.read() }.value
            guard let self, names != agentNames else { return }
            agentNames = names
            for card in cards { card.applyTitleToWindow() }
            relistTickets()
        }
    }

    /// The tmux session showing each pane in a zone, where one does.
    func paneSessions() -> [UUID: String] {
        let pid = ProcessInfo.processInfo.processIdentifier
        return membership.panes.zones.keys.reduce(into: [UUID: String]()) { names, pane in
            names[pane] = TmuxOwnership.showing(pane, ownedBy: pid, in: tmuxSessions).first?.name
        }
    }

    /// The rules a pane moved into zone `id` follows from now on, for its job.
    private func zoneRulesNote(_ id: UUID, pane: UUID) -> String? {
        let profile = ZoneRules.Profile.of(OrcaRowTitles.shared.rows[pane.uuidString]?.job)
        return ZoneRules.shared.text(for: profile, in: id, parent: model.zone(id)?.parent).map {
            "The owner's rules for \(profile.rawValue) terminals here. Follow them:\n\($0)"
        }
    }

    /// Whether pane `pane` sits in a zone the owner muted.
    func isMuted(pane: UUID) -> Bool { model.isMuted(membership.panes.zones[pane]) }

    /// Each pane in a zone has its zone file, written when it changed. A
    /// pane whose project's features changed is told with its next prompt,
    /// which brings the other agents' features.
    func writeZoneFiles() {
        let panes = membership.panes
        let sessions = paneSessions()
        let rules = Set(panes.zones.values).reduce(into: [UUID: [String: String]]()) {
            $0[$1] = ZoneRules.shared.texts(in: $1, parent: model.zone($1)?.parent)
        }
        for (pane, zone) in panes.zones {
            guard var file = model.zoneFile(
                zone, pane: pane, panes: panes, sessions: sessions, claims: featureClaims, tickets: tickets).map({ model.orcaZoneFile($0, pane: pane, zone: zone) })
            else { continue }
            file.shown = file.members.isEmpty ? [:] : sessions.reduce(into: [:]) { shown, entry in
                if file.members.contains(entry.value), let name = shownNames[entry.key] { shown[entry.value] = name }
            }
            file.rules = rules[zone] ?? [:]
            guard zoneFiles[pane] != file else { continue }
            zoneStore.writeZone(pane, file)
            if let old = zoneFiles[pane], old.features != file.features {
                zoneStore.appendSay(pane, "The features in zone \(file.zone) changed.")
            }
            zoneFiles[pane] = file
        }
        writeOrcaTicketFiles()
    }

    /// Lists Lostty's tmux sessions again, off the main thread, and brings
    /// the zone files' members up to date.
    private func tmuxSessionsDidChange() {
        Task { @MainActor [weak self] in
            let sessions = await Task.detached(priority: .utility) { TmuxClient().sessions() }.value
            guard let self else { return }
            tmuxSessions = sessions
            for card in cards { card.applyTitleToWindow() }
            readAgentNames()
            readPaneFacts()
            zoneMembershipDidChange()
        }
    }

    /// Pane `pane`'s agent tried to message `target`, outside its zone, and
    /// the hook kept the message inside (zones spec §3, §7): a notice with
    /// Allow Once and the zone's settings, until dismissed.
    func messageKeptInside(pane: UUID, target: String) {
        guard let zone = membership.panes.zones[pane], let project = model.projectZone(zone),
              let name = model.zone(project)?.name,
              let card = cards.first(where: { $0.surfaceTree.contains { $0.id == pane } }) else { return }
        let kind = LosttyNotification.Kind.keptInside(pane: pane)
        LosttyNotifications.shared.post(LosttyNotification(
            kind: kind,
            title: "Kept inside \(name)",
            detail: "\(CanvasModel.noticeTitle(card.title)) tried to message \(target), outside the zone.",
            actionTitle: "Allow Once",
            action: { [weak self] in
                self?.allowOnce(from: pane, to: target)
                LosttyNotifications.shared.dismiss(kind: kind)
            },
            secondaryTitle: "Zone Settings",
            secondaryAction: { [weak self] in self?.showZoneSettings(project) },
            open: { [weak self, id = card.id] in self?.goTo(id) },
            zone: project))
    }

    /// Allow Once: the message kept inside goes to `target`'s terminal on
    /// the canvas, and the sender hears it went. With no message kept, or
    /// no such terminal here, the sender may retry once instead.
    private func allowOnce(from pane: UUID, to target: String) {
        let receiver = cards.lazy.flatMap(\.surfaceTree).first { self.agentName(of: $0.id) == target }?.id
        if let receiver, let held = zoneStore.takeHeld(pane, to: target) {
            let from = held.from ?? agentName(of: pane) ?? "another agent"
            tell(receiver, "Message from \(from): \(held.message)")
            zoneStore.appendSay(pane, "The owner allowed your message to \(target), and Wex delivered it. Don't resend it.")
            return
        }
        zoneStore.writeAllow(pane, target: target)
        zoneStore.appendSay(pane, "You may retry your message to \(target) once.")
    }

    /// Pane `pane`'s Claude's name and topic as its card's header shows
    /// them, while it's on the canvas.
    func headerTitle(ofPane pane: UUID) -> (agent: String?, topic: String)? {
        guard let card = cards.first(where: { $0.surfaceTree.contains { $0.id == pane } }),
              let surface = card.surfaceTree.first(where: { $0.id == pane }) else { return nil }
        return (agentName(of: pane), PaneName.of(surface, canvas: self))
    }

    /// The project zone pane `pane` is in, if any.
    func projectZone(ofPane pane: UUID) -> UUID? {
        membership.panes.zones[pane].flatMap(model.projectZone)
    }

    private func showZoneSettings(_ id: UUID) {
        window?.makeKeyAndOrderFront(nil)
        zoomToZone(id)
        surface.zones.showSettings(id)
    }

    private func retire(_ card: CardController) {
        guard let frame = model.card(card.id)?.frame else { return }
        model.remove(card.id)
        selection.remove(card.id)
        cards.removeAll { $0 === card }
        views.removeValue(forKey: card.id)?.removeFromSuperview()
        if !moving.contains(card.id) {
            retired.append((card, frame))
            if retired.count > Self.retiredLimit { retired.removeFirst() }
        }
        guard focusedCard === card else { return }
        focusedCard = nil
        // The keyboard goes to the front card in view in the same zone; the
        // canvas stays where it is. With none, nothing has it, and the next
        // new card goes in that zone.
        let inView = model.cardsInView(scrollView.shownRect)
        let home = model.zone(for: frame)
        let next = model.cards.reversed().lazy
            .filter { inView.contains($0.id) && self.model.zone(for: $0.frame) == home }
            .compactMap { entry in self.cards.first { $0.id == entry.id } }
            .first
        guard let next, let surface = next.focusedSurface ?? next.surfaceTree.first else {
            sidebar.focusedSurfaceID = nil
            if window?.isKeyWindow == true { window?.makeFirstResponder(scrollView.document) }
            return
        }
        cardWillFocus(next)
        cardDidFocus(next)
        // A card closing while you work elsewhere never pulls the canvas forward.
        if window?.isKeyWindow == true { Ghostty.moveFocus(to: surface) }
    }

    /// Shows the canvas and glides just enough to bring `card` into view,
    /// where a glide under way won't show it already.
    func reveal(_ card: CardController) {
        if window?.isVisible != true { showWindow(nil) }
        guard let frame = model.card(card.id)?.frame else { return }
        let target = glide?.to ?? currentView
        let shown = CanvasZoom.view(showing: frame, from: target, size: scrollView.contentView.frame.size)
        if shown != target { glide(to: shown) }
    }

    // MARK: Tickets

    /// M: a panel opens in the middle of the view, or the one in
    /// the zone there (or outside every zone, as there) comes forward where
    /// it is, at 100% (where its rows take clicks), its list taking the
    /// keyboard.
    func showTickets() {
        let spot = model.placement(size: TicketBoardView.newSize, in: scrollView.documentVisibleRect)
        let zone = model.zone(for: spot)
        let there = model.cards.last { ticketPanels[$0.id] != nil && model.zone(for: $0.frame) == zone }
        let id = there?.id ?? openTickets(frame: spot, draft: parkedDraft).board.id
        if there == nil { parkedDraft = nil }
        ticketWillFocus(id)
        window?.makeFirstResponder(ticketPanels[id])
        guard let frame = model.card(id)?.frame else { return }
        if scrollView.magnification != 1 || !scrollView.documentVisibleRect.contains(frame) { zoom(toCard: id) }
    }

    /// A panel's card at `frame`: in front, or back at `stack` when
    /// restored.
    @discardableResult
    func openTickets(frame: CGRect, stack: Int? = nil, draft: CanvasTicket? = nil) -> TicketBoardView {
        let board = TicketBoard(canvas: self, draft: draft)
        if let stack {
            model.insert(board.id, frame: frame, at: stack)
        } else {
            model.add(board.id, frame: frame)
        }
        board.list.moveToEnd(last: false)
        let view = TicketBoardView(board: board, canvas: self)
        ticketPanels[board.id] = view
        scrollView.document.addSubview(view)
        if let placed = model.card(board.id)?.frame { view.frame = placed }
        restack()
        saveSoon()
        return view
    }

    /// The red button, ⌘W or Close Tickets: panel `id` goes, the tickets
    /// stay, and its sheet waits for the next panel opened. Its Undo goes
    /// with it.
    func closeTickets(_ id: UUID) {
        guard let view = ticketPanels.removeValue(forKey: id) else { return }
        if (window?.firstResponder as? NSView)?.isDescendant(of: view) ?? false {
            window?.makeFirstResponder(scrollView.document)
        }
        if let draft = view.board.draft { parkedDraft = draft }
        (NSApp.delegate as? AppDelegate)?.undoManager.removeAllActions(withTarget: view.board)
        model.remove(id)
        selection.remove(id)
        view.removeFromSuperview()
        saveSoon()
    }

    /// An edition's card `view` at `frame`, in front. It replaces the view
    /// card `id` had: one left behind couldn't be moved or closed.
    func addEditionItem(_ view: NSView & CanvasStacked, id: UUID, frame: CGRect) {
        editionItems[id]?.removeFromSuperview()
        editionItems[id] = view
        model.add(id, frame: frame)
        scrollView.document.addSubview(view)
        if let placed = model.card(id)?.frame { view.frame = placed }
        restack()
    }

    func removeEditionItem(_ id: UUID) {
        guard let view = editionItems.removeValue(forKey: id) else { return }
        if (window?.firstResponder as? NSView)?.isDescendant(of: view) ?? false {
            window?.makeFirstResponder(scrollView.document)
        }
        model.remove(id)
        selection.remove(id)
        view.removeFromSuperview()
    }

    func setTickets(_ new: [CanvasTicket]) {
        guard new != tickets else { return }
        relistTickets()
        orcaTicketsChanged(from: tickets, to: new)
        tickets = new
        saveSoon()
        writeZoneFiles()
        showTicketKeys()
        deliverSoon()
    }

    func relistTickets() {
        for panel in ticketPanels.values { panel.board.objectWillChange.send() }
    }

    /// A panel was clicked or took the keyboard: it comes to the front,
    /// looks focused, and no other card is. Keys go to its list, unless one
    /// of its fields has them.
    func ticketWillFocus(_ id: UUID) {
        guard let view = ticketPanels[id] else { return }
        bringToFront(id)
        for (other, panel) in ticketPanels { panel.isFocusedCard = other == id }
        let previous = focusedCard
        focusedCard = nil
        // Otherwise a pane keeps the keyboard, and keys type into it.
        if !((window?.firstResponder as? NSView)?.isDescendant(of: view) ?? false) { window?.makeFirstResponder(view) }
        if let previous { letGo(of: previous) }
    }

    /// The selected item under a press at `point` (in the window), which
    /// drags the whole selection: a selected card anywhere on its panes or
    /// title bar (not its resize handles, window buttons or rename pencil,
    /// nor while it's renamed), or a selected zone on its label or between
    /// its cards. Nil over anything that floats over the canvas.
    func groupItem(at point: NSPoint) -> UUID? {
        guard !selection.isEmpty else { return nil }
        let inDocument = scrollView.document.convert(point, from: nil)
        guard scrollView.documentVisibleRect.contains(inDocument) else { return nil }
        let hit = hit(at: point)
        if let label = hit?.zoneLabel { return selectedZones.contains(label.id) ? label.id : nil }
        guard !surface.floats(at: point) else { return nil }
        if let id = model.card(at: inDocument) {
            guard selection.contains(id), views[id]?.isRenaming != true else { return nil }
            return hit is CardEdgeHandle || hit is CardWindowButtons || hit is CardRenameButton ? nil : id
        }
        guard hit === scrollView.document else { return nil }
        return model.zones.last { selectedZones.contains($0.id) && $0.frame.contains(inDocument) }?.id
    }

    /// In select mode a drag that starts over a card draws the marquee, as one
    /// between the cards does: not on its resize edges, window buttons or
    /// rename pencil, nor while it's renamed.
    func cardMarquees(at point: NSPoint) -> Bool {
        guard selects, !drawsZone, !surface.floats(at: point) else { return false }
        let inDocument = scrollView.document.convert(point, from: nil)
        guard scrollView.documentVisibleRect.contains(inDocument), let id = model.card(at: inDocument),
              views[id]?.isRenaming != true else { return false }
        let hit = hit(at: point)
        return !(hit is CardEdgeHandle || hit is CardWindowButtons || hit is CardRenameButton)
    }

    private func cardMarqueeBegan(_ event: NSEvent) -> Bool {
        // A marquee whose release never came ends here.
        if cardMarquee != nil {
            cardMarquee = nil
            marqueeEnded()
        }
        guard event.clickCount == 1, cardMarquees(at: event.locationInWindow) else { return false }
        cardMarquee = scrollView.document.convert(event.locationInWindow, from: nil)
        // As a marquee between the cards does: the focused card lets go, and the canvas takes the keys.
        canvasClicked()
        marqueeBegan(adding: event.modifierFlags.contains(.shift))
        return true
    }

    private func cardMarqueeDragged(_ event: NSEvent) -> Bool {
        guard let start = cardMarquee else { return false }
        if event.type == .leftMouseUp {
            cardMarquee = nil
            marqueeEnded()
            updateGroupHover(at: event.locationInWindow)
            return true
        }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        marqueeMoved(to: CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                                width: abs(point.x - start.x), height: abs(point.y - start.y)))
        return true
    }

    /// A press on a selected item: a drag moves the whole selection; let go
    /// without moving, the selection goes and a card pressed takes focus.
    private func groupPressed(_ event: NSEvent) -> Bool {
        guard !event.modifierFlags.contains(.shift), let id = groupItem(at: event.locationInWindow) else { return false }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        groupDrag = (point, id, beginMove(id), false)
        return true
    }

    /// A drag of the selection whose release never came (the window lost
    /// focus mid-drag) ends where it is, so a later drag doesn't carry it on.
    private func endGroupDrag() {
        guard let drag = groupDrag else { return }
        groupDrag = nil
        if drag.moved { endMove() } else { moveUnderWay = false }
    }

    private func groupDragged(_ event: NSEvent) -> Bool {
        guard var drag = groupDrag else { return false }
        if event.type == .leftMouseUp {
            groupDrag = nil
            if drag.moved {
                endMove()
            } else {
                moveUnderWay = false
                selection = []
                if ticketPanels[drag.id] != nil {
                    ticketWillFocus(drag.id)
                } else if let card = cards.first(where: { $0.id == drag.id }) {
                    focus(card)
                }
            }
            updateGroupHover(at: event.locationInWindow)
            return true
        }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        let delta = CGSize(width: point.x - drag.point.x, height: point.y - drag.point.y)
        guard drag.moved || hypot(delta.width, delta.height) * scrollView.magnification >= Self.clickWobble else { return true }
        drag.moved = true
        groupDrag = drag
        NSCursor.closedHand.setIfNeeded()
        move(drag.origins, by: delta)
        dragPan(drag.origins, from: drag.point, at: event.locationInWindow)
        return true
    }

    /// The view under `point`, in the window. The canvas sits in a flipped
    /// view (WexCanvasContent), so a window point is turned to that view's
    /// before the hit test: untouched, it lands mirrored top to bottom.
    func hit(at point: NSPoint) -> NSView? {
        surface.hitTest(surface.superview?.convert(point, from: nil) ?? point)
    }

    /// While New Zone waits, a crosshair with New Zone's icon where a drag
    /// draws the zone; else an open hand over a selected item, which drags
    /// the selection; the arrow over the bare canvas (a pan shows the
    /// closed hand only while it drags); the panes' own cursors elsewhere.
    func updateGroupHover(at point: NSPoint) {
        let bare = hit(at: point) === scrollView.document
        let draws = drawsZone && bare
        let marquees = cardMarquees(at: point)
        let group = !drawsZone && !marquees && groupItem(at: point) != nil
        let over = bare || group || marquees
        if over != ownsCursor {
            ownsCursor = over
            CursorTrace.log.notice("canvas \(over ? "takes the pointer from the cards" : "gives the pointer back to the cards", privacy: .public)")
            if over {
                window?.disableCursorRects()
            } else {
                window?.enableCursorRects()
                window?.resetCursorRects()
                CursorTrace.reason = "the pointer left the canvas's own spots"
                NSCursor.arrow.set()
            }
        }
        if draws {
            CursorTrace.reason = "New Zone waits for a drag on the bare canvas"
            Self.zoneCursor.setIfNeeded()
        } else if group {
            CursorTrace.reason = "over a selected item, so a drag moves the selection"
            if groupDrag == nil { NSCursor.openHand.setIfNeeded() }
        } else if bare || marquees, selects {
            CursorTrace.reason = "select mode is on (a double click on the bare canvas toggles it)"
            Self.selectCursor.setIfNeeded()
        } else if bare, groupDrag == nil {
            CursorTrace.reason = "over the bare canvas"
            NSCursor.arrow.setIfNeeded()
        } else if over, groupDrag == nil {
            NSCursor.openHand.setIfNeeded()
        }
        CursorTrace.reason = nil
    }

    /// Select mode's pointer: the arrow, in the selection's color with a
    /// dark edge, and a dashed box at its end, the marquee's shape.
    static let selectCursor: NSCursor = {
        let image = NSImage(size: NSSize(width: 30, height: 32), flipped: true) { _ in
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: 2, y: 2))
            for (x, y) in [(2, 19), (6.5, 15), (9.5, 22), (12.5, 20.7), (9.5, 14), (15, 14)] {
                arrow.line(to: NSPoint(x: x, y: y))
            }
            arrow.close()
            arrow.lineJoinStyle = .round
            CanvasSelectionView.color.setFill()
            arrow.fill()
            CanvasSelectionView.ink.setStroke()
            arrow.lineWidth = 1.5
            arrow.stroke()
            let box = NSBezierPath(roundedRect: NSRect(x: 15, y: 19, width: 13, height: 10), xRadius: 2, yRadius: 2)
            for (color, width) in [(CanvasSelectionView.ink, CGFloat(4)), (CanvasSelectionView.color, 2)] {
                color.setStroke()
                box.lineWidth = width
                box.setLineDash(width > 2 ? [] : [3, 2], count: width > 2 ? 0 : 2, phase: 0)
                box.stroke()
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 2, y: 2))
    }()

    /// The crosshair with New Zone's icon on a white tag at its bottom right.
    static let zoneCursor: NSCursor = {
        let cross = NSCursor.crosshair
        let base = cross.image
        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
            .applying(.init(paletteColors: [.black]))
        guard let badge = NSImage(systemSymbolName: CanvasAddMenuView.Item.zone.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return cross }
        let tag = NSRect(x: base.size.width - 6, y: base.size.height - 6,
                         width: badge.size.width + 4, height: badge.size.height + 4)
        let size = NSSize(width: tag.maxX + 1, height: tag.maxY + 1)
        let image = NSImage(size: size, flipped: true) { _ in
            base.draw(in: NSRect(origin: .zero, size: base.size), from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: nil)
            let plate = NSBezierPath(roundedRect: tag, xRadius: 3, yRadius: 3)
            NSColor.white.setFill()
            plate.fill()
            NSColor.black.withAlphaComponent(0.5).setStroke()
            plate.lineWidth = 0.5
            plate.stroke()
            badge.draw(in: tag.insetBy(dx: 2, dy: 2), from: .zero, operation: .sourceOver,
                       fraction: 1, respectFlipped: true, hints: nil)
            return true
        }
        return NSCursor(image: image, hotSpot: cross.hotSpot)
    }()

    /// A click on a card: with ⇧ on its title bar, or anywhere on it while
    /// something is selected, it goes in or out of the selection, and the
    /// click goes no further; otherwise a click on a card not selected lets
    /// go of the selection.
    private func selectionClicked(_ event: NSEvent) -> Bool {
        let adding = event.modifierFlags.contains(.shift)
        guard adding || !selection.isEmpty, !surface.floats(at: event.locationInWindow) else { return false }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        guard scrollView.documentVisibleRect.contains(point), let id = model.card(at: point),
              let frame = model.card(id)?.frame else { return false }
        guard adding else {
            if !selection.contains(id) { selection = [] }
            return false
        }
        // Orca: a stack's header is a row per terminal.
        let header = cards.first { $0.id == id }.map(OrcaStack.headerHeight(of:)) ?? CardView.headerHeight
        guard !selection.isEmpty || point.y < frame.minY + header else { return false }
        toggleSelection(id)
        return true
    }

    /// A double click on a terminal's card while the canvas is zoomed
    /// glides to it at 100%. One click only makes it the active card.
    private func zoomClicked(_ event: NSEvent) {
        guard event.clickCount == 2, scrollView.magnification != 1, !surface.floats(at: event.locationInWindow) else { return }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        guard scrollView.documentVisibleRect.contains(point), let id = model.card(at: point),
              let card = cards.first(where: { $0.id == id }) else { return }
        zoom(to: card)
    }

    /// A click in the canvas's view on a panel, not on what floats over it.
    private func ticketClicked(_ event: NSEvent) {
        guard !surface.floats(at: event.locationInWindow) else { return }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        guard scrollView.documentVisibleRect.contains(point), let id = model.card(at: point), ticketPanels[id] != nil else { return }
        ticketWillFocus(id)
    }

    func ticketZone(of id: UUID) -> UUID? {
        model.card(id).flatMap { model.zone(for: $0.frame) }
    }

    /// The key the next ticket made in `zone` gets, with its project's
    /// prefix; `take` hands it out.
    func nextTicketKey(in zone: UUID?, take: Bool = false) -> String {
        CanvasTicket.nextKey(
            prefix: model.ticketPrefix(ofZone: zone), after: tickets.compactMap(\.key), defaults: .standard, take: take)
    }

    // MARK: View

    @objc private func canvasMoved() {
        updateVisibility()
        saveSoon()
        updateHairlines()
        guard scrollView.magnification != settledZoom else { return }
        // While the zoom moves the panes keep their pixels (the compositor
        // scales them) and their grid; they re-render once it settles.
        for card in cards {
            for surface in card.surfaceTree where !surface.canvasZoomInFlight { surface.canvasZoomInFlight = true }
        }
        scheduleSettle()
    }

    /// The selection rings and the active card's ring: as thin on screen
    /// at every zoom, mid-pinch too. (wex's zone edges scale with the zoom.)
    private func updateHairlines() {
        let zoom = scrollView.shownZoom
        guard zoom != hairlineZoom else { return }
        hairlineZoom = zoom
        for id in selection { view(id)?.updateRing() }
        surface.kin.refreshNow()
    }

    func center(on point: CGPoint) {
        stopGlide()
        let size = scrollView.contentView.bounds.size
        scrollView.contentView.scroll(to: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// ⌃⌘0: every card in view, zoomed no closer than `atMost`.
    func zoomToFit(atMost cap: CGFloat = CanvasZoom.maximum) {
        guard let rect = model.fitRect else { return }
        zoomToFit(rect, atMost: cap)
    }

    /// `rect` in view, zoomed no closer than `atMost`.
    func zoomToFit(_ rect: CGRect, atMost cap: CGFloat = CanvasZoom.maximum) {
        let size = scrollView.contentView.frame.size
        let fit = min(size.width / rect.width, size.height / rect.height)
        glide(to: CanvasView(center: CGPoint(x: rect.midX, y: rect.midY), zoom: min(fit, cap)))
    }

    /// ⌃⌘1, double-clicking a header, the green button: glides to `card`
    /// centered at `zoom` (100%).
    func zoom(to card: CardController, zoom: CGFloat = 1) {
        self.zoom(toCard: card.id, zoom: zoom)
    }

    /// The same for card `id`, of either kind.
    func zoom(toCard id: UUID, zoom: CGFloat = 1) {
        guard let frame = model.card(id)?.frame else { return }
        glide(to: CanvasView(center: CGPoint(x: frame.midX, y: frame.midY), zoom: zoom))
    }

    /// The zoom stopped changing: the terminals re-render at it.
    func settleZoom() {
        settleWork?.cancel()
        settledZoom = scrollView.magnification
        for card in cards {
            for surface in card.surfaceTree { surface.canvasZoomDidSettle(settledZoom) }
        }
        updateVisibility()
        saveSoon()
    }

    /// Which cards draw: only those near the view, and none while the
    /// canvas is hidden or covered.
    func updateVisibility() {
        let shown = TestDoor.showing(window) && !MacStrainWatch.shared.lidShut
        let inView = model.cardsInView(scrollView.shownRect)
        for card in cards {
            views[card.id]?.mode = shown && inView.contains(card.id) ? .live : .hidden
        }
    }

    /// The app saves its restorable state (and the canvas with it) soon.
    func saveSoon() {
        NSApp.invalidateRestorableState()
        LastSessionStore.shared.noteChange()
    }

    // MARK: NSWindowDelegate

    /// Closing the canvas hides it; its terminals keep running.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        updateVisibility()
        saveSoon()
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        placeIfNeeded()
        // Only the focused card restores keyboard focus to its pane.
        focusedCard?.windowDidBecomeKey(notification)
        for card in cards where card !== focusedCard { card.syncFocusToSurfaceTree() }
    }

    func windowDidResignKey(_ notification: Notification) {
        endGroupDrag()
        for card in cards { card.windowDidResignKey(notification) }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        placeIfNeeded()
        updateVisibility()
    }

    func windowDidResize(_ notification: Notification) {
        updateVisibility()
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (NSApp.delegate as? AppDelegate)?.undoManager
    }
}

extension NSCursor {
    /// Sets the cursor unless it's the one shown: with a customized pointer
    /// (Accessibility's pointer size or colors) each set draws the cursor
    /// again, about 3 ms, and these run on every mouse move.
    func setIfNeeded() {
        if NSCursor.current != self { set() }
    }
}
#endif
