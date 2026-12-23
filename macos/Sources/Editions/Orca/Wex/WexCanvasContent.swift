import AppKit
import SwiftUI

/// The canvas window's content in wex: the side menu on the left, pushing the canvas, and the
/// canvas beside it. Both run up under the transparent title bar, as in the artifact.
/// Plain AppKit, so the canvas keeps its own hit testing (CanvasController's note on contentView).
final class WexCanvasContent: NSView {
    let surface: NSView
    let sideMenu = WexSideMenuState()
    private let menuHost: NSHostingView<WexSideMenu>
    private let chromeHost: WexChromeHost
    private let askHost: WexAskHost
    private let toastHost: WexToastHost
    /// A page from the side menu, over everything.
    let pagePopup = WexPagePopup()
    /// A zone's settings, over everything.
    let zoneSettings: CanvasZoneSettingsPopup
    /// The card watching each page's agent, by the page's path.
    private var watching: [String: UUID] = [:]
    private let grip = WexGrip()
    private var keys: Any?
    private var clicks: Any?

    private static let widthKey = "WexSideMenuWidth"
    private static let hiddenKey = "WexSideMenuHidden"

    private(set) var menuWidth: CGFloat
    private(set) var menuHidden: Bool

    init(surface: NSView, canvas: CanvasController) {
        self.surface = surface
        let saved = UserDefaults.standard.double(forKey: Self.widthKey)
        menuWidth = saved > 0 && CGFloat(saved) != WexTheme.oldSideMenuWidth ? CGFloat(saved) : WexTheme.sideMenuWidth
        menuHidden = UserDefaults.standard.bool(forKey: Self.hiddenKey)
        sideMenu.canvas = canvas
        menuHost = NSHostingView(rootView: WexSideMenu(state: sideMenu))
        chromeHost = WexChromeHost(rootView: WexChrome(state: sideMenu))
        askHost = WexAskHost(rootView: WexAskPanel(ask: sideMenu.ask, model: sideMenu.model))
        toastHost = WexToastHost(rootView: WexToastView(toast: sideMenu.toast))
        zoneSettings = CanvasZoneSettingsPopup(canvas: canvas, list: sideMenu.model)
        super.init(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
        wantsLayer = true
        layer?.backgroundColor = NSColor(losttyHex: 0x0C0B0E).cgColor
        sideMenu.hidden = menuHidden
        sideMenu.toggle = { [weak self] in self?.toggleMenu() }
        addSubview(surface)
        addSubview(menuHost)
        addSubview(grip)
        addSubview(chromeHost)
        addSubview(toastHost)
        addSubview(askHost)
        addSubview(pagePopup)
        addSubview(zoneSettings)
        zoneSettings.shows = { [weak canvas] zone in canvas?.surface.zones.markSettings(zone) }
        grip.resized = { [weak self] dx, began in self?.resize(by: dx, began: began) }
        let ask = sideMenu.ask
        askHost.ask = ask
        chromeHost.menuHidden = { [weak self] in self?.menuHidden ?? false }
        ask.canvas = canvas
        ask.snapshot = { [weak self] in self?.sideMenu.model.snapshot ?? WexSnapshot() }
        ask.changed = { [weak self] in self?.askChanged() }
        let list = sideMenu.list
        ask.page = { [weak list] in list?.page }
        ask.activate = { [weak list] pane in
            list?.activate(pane: pane)
            list?.reveal = "p" + pane.uuidString
        }
        list.closeAsk = { [weak ask] in ask?.close() }
        // Build on a design page: typed into the terminal the page is listed under, only while an agent runs there,
        // as a shell would run what a file name says.
        pagePopup.sendToMaker = { [weak canvas] listed, text in
            guard let canvas, let pane = WexPages.shared.pane(of: listed),
                  let card = canvas.cards.first(where: { card in card.surfaceTree.contains { $0.id == pane } }),
                  let surface = card.surfaceTree.first(where: { $0.id == pane }), OrcaStack.runsAgent(surface),
                  TicketDelivery.type(text, into: surface) else { return nil }
            return surface.title.isEmpty ? "its terminal" : surface.title
        }
        pagePopup.startTerminal = { [weak canvas] folder, text in canvas?.startClaude(in: folder, saying: text) }
        // Watch on a design page: its page agent's session, in a card of its own.
        pagePopup.watchAgent = { [weak self, weak canvas] page in
            if let open = self?.watching[page.path], canvas?.cards.contains(where: { $0.id == open }) == true {
                self?.pagePopup.closePage()
                canvas?.zoom(toCard: open)
                return
            }
            Task { [weak self, weak canvas] in
                let id = await Task.detached { WexPageAgent.watchSession(page) }.value
                guard let self, let canvas, let id, let binary = Bundle.main.executableURL?.path else { return }
                var config = Ghostty.SurfaceConfiguration()
                config.command = SessionLaunch.attachCommand(binary: binary, sessionID: id)
                let frame = canvas.model.placement(size: WexCanvas.agentCardSize, in: canvas.scrollView.documentVisibleRect)
                let card = canvas.newCard(at: frame, zone: canvas.model.zone(for: frame), baseConfig: config).card
                card.titleOverride = "Page agent"
                if let pane = card.surfaceTree.first(where: { _ in true })?.id {
                    OrcaRowTitles.shared.set("Page agent", for: pane, open: Set(LastSessionStore.openPanes().map(\.uuidString)))
                }
                self.watching[page.path] = card.id
                self.pagePopup.closePage()
            }
        }
        list.openPage = { [weak self] page in
            guard let self else { return }
            ask.close()
            WexPages.shared.opened(page.path)
            self.pagePopup.show(page.url, title: page.title, listed: page.path)
        }
        let toast = sideMenu.toast
        list.toast = { [weak toast] text in toast?.show(text) }
        OrcaCaptain.shared.say = { [weak toast] text in toast?.show(text) }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if mods == [.control, .command], event.charactersIgnoringModifiers?.lowercased() == "s" {
                self.toggleMenu()
                return nil
            }
            if self.zoneSettings.takes(event) { return nil }
            if event.keyCode == 53, self.pagePopup.isOpen {
                if !self.pagePopup.escapeInside() { self.pagePopup.closePage() }
                return nil
            }
            if event.keyCode == 53, list.recipesOpen {
                list.recipesOpen = false
                return nil
            }
            if event.keyCode == 53, ask.isOpen {
                ask.escape()
                return nil
            }
            return event
        }
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            // The agent menu closes on a mouse-down anywhere outside it, and the click goes on.
            if list.recipesOpen, !list.recipesRect.contains(self.menuHost.convert(event.locationInWindow, from: nil)) {
                DispatchQueue.main.async { list.recipesOpen = false }
            }
            guard ask.isOpen else { return event }
            let point = self.askHost.convert(event.locationInWindow, from: nil)
            if ask.scopeMenu, !ask.menuRect.contains(point), !ask.scopeRect.contains(point) { ask.scopeMenu = false }
            if !ask.panelRect.contains(point), !ask.menuRect.contains(point) { ask.close() }
            return event
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(canvasMoved), name: NSView.boundsDidChangeNotification,
            object: canvas.scrollView.contentView)
        canvas.wexShownMoved = { [weak self] in self?.canvasMoved() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        if let keys { NSEvent.removeMonitor(keys) }
        if let clicks { NSEvent.removeMonitor(clicks) }
    }

    /// An empty compact toolbar makes the title bar 40pt tall, the chrome row's height, so AppKit
    /// centers the traffic lights in it as the artifact does (moving the buttons by hand doesn't
    /// hold: AppKit lays them out again).
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, window.toolbar == nil else { return }
        let toolbar = NSToolbar(identifier: "WexCanvas")
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
    }

    @objc private func canvasMoved() { sideMenu.viewport.update(from: sideMenu.canvas) }

    /// The panel opened or closed: it takes the keys while open, the focused terminal after.
    private func askChanged() {
        needsLayout = true
        let ask = sideMenu.ask
        // Before hiding the panel: hiding it would hand the keys to the window first.
        if !ask.isOpen, let responder = window?.firstResponder as? NSView, responder.isDescendant(of: askHost) {
            window?.makeFirstResponder(sideMenu.canvas?.focusedCard?.focusedSurface)
        }
        askHost.isHidden = !ask.visible
    }

    override var isFlipped: Bool { true }

    private var shownWidth: CGFloat { menuHidden ? 0 : menuWidth }

    override func layout() {
        super.layout()
        let w = shownWidth
        menuHost.frame = NSRect(x: 0, y: 0, width: max(w, 0), height: bounds.height)
        menuHost.alphaValue = menuHidden ? 0 : 1
        surface.frame = NSRect(x: w, y: 0, width: max(bounds.width - w, 0), height: bounds.height)
        grip.frame = NSRect(x: w - 3, y: 0, width: 6, height: bounds.height)
        grip.isHidden = menuHidden
        chromeHost.frame = NSRect(x: 0, y: 0, width: 240, height: 40)
        toastHost.frame = surface.frame
        pagePopup.frame = bounds
        zoneSettings.frame = bounds
        let ask = sideMenu.ask
        // The box: 10 in from the menu's left and from its 1pt right border.
        let box = menuWidth - 21
        let full = max(min(640, bounds.width - 10 - 24), box)
        if ask.boxWidth != box { ask.boxWidth = box }
        if ask.fullWidth != full { ask.fullWidth = full }
        askHost.frame = NSRect(x: 10, y: 40, width: full + 40, height: max(bounds.height - 40, 0))
        askHost.isHidden = !ask.visible
        sideMenu.viewport.update(from: sideMenu.canvas)
    }

    /// `wex +visual` from `pane`: the page goes under its terminal's row in the side menu (a
    /// helper's, under its card's main terminal), shown, and scrolled to. Open already, it reloads.
    /// `wex +visual --remove`: a page off the list of the terminal it was listed under, for good.
    func unlistPage(_ path: String, from pane: UUID) {
        // Spelled as a listed page's path is (/private/tmp as /tmp).
        let path = URL(fileURLWithPath: path).standardizedFileURL.path
        let card = sideMenu.canvas?.cards.first { $0.surfaceTree.contains { $0.id == pane } }
        for row in Set((card.map { WexSnapshot.mainPanes(of: $0).map(\.id) } ?? []) + [pane]) {
            WexPages.shared.remove(path, from: row)
        }
    }

    func listPage(_ page: URL, category: WexPages.Category?, from pane: UUID) {
        let card = sideMenu.canvas?.cards.first { $0.surfaceTree.contains { $0.id == pane } }
        let rows = card.map { WexSnapshot.mainPanes(of: $0).map(\.id) } ?? []
        let row = rows.contains(pane) ? pane : rows.first ?? pane
        sideMenu.model.refresh()
        let claims = sideMenu.canvas?.featureClaims
        WexPages.shared.add(page, category: category, pane: row, feature: claims?[pane]?.first ?? claims?[row]?.first)
        let list = sideMenu.list
        list.unfoldZone(of: row)
        list.reveal = "f" + page.path
        if pagePopup.page?.path == page.path {
            WexPages.shared.opened(page.path)
            pagePopup.show(page, title: WexPages.shared.pages(of: row).first { $0.path == page.path }?.title ?? page.lastPathComponent,
                           listed: page.path)
        }
    }

    /// ⌃⌘S and the title bar button: the menu's width goes to 0 over .2s, the canvas takes the room.
    func toggleMenu() {
        menuHidden.toggle()
        if menuHidden { sideMenu.ask.close() }
        sideMenu.hidden = menuHidden
        UserDefaults.standard.set(menuHidden, forKey: Self.hiddenKey)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            // CSS's `ease`.
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
            ctx.allowsImplicitAnimation = true
            let w = shownWidth
            menuHost.animator().frame = NSRect(x: 0, y: 0, width: w, height: bounds.height)
            menuHost.animator().alphaValue = menuHidden ? 0 : 1
            surface.animator().frame = NSRect(x: w, y: 0, width: bounds.width - w, height: bounds.height)
            toastHost.animator().frame = NSRect(x: w, y: 0, width: bounds.width - w, height: bounds.height)
        } completionHandler: { [weak self] in
            self?.needsLayout = true
        }
        needsLayout = true
        grip.isHidden = menuHidden
    }

    private var resizeStart: CGFloat = 0

    /// The grip: 200 to 440 wide, leaving the canvas at least 320; remembered.
    private func resize(by dx: CGFloat, began: Bool) {
        if began { resizeStart = menuWidth }
        let top = min(WexTheme.sideMenuMaxWidth, bounds.width - 320)
        menuWidth = max(WexTheme.sideMenuMinWidth, min(top, resizeStart + dx))
        UserDefaults.standard.set(Double(menuWidth), forKey: Self.widthKey)
        needsLayout = true
    }
}

/// The 6pt strip on the menu's right edge that resizes it.
final class WexGrip: NSView {
    var resized: (CGFloat, Bool) -> Void = { _, _ in }
    private var startX: CGFloat = 0

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    override func mouseDown(with event: NSEvent) {
        startX = event.locationInWindow.x
        resized(0, true)
    }

    override func mouseDragged(with event: NSEvent) {
        resized(event.locationInWindow.x - startX, false)
    }
}

/// What the side menu and the title bar chrome share.
@MainActor
final class WexSideMenuState: ObservableObject {
    weak var canvas: CanvasController? {
        didSet {
            model.canvas = canvas
            model.refresh()
            // Backtick dictation fills the search field while it has the keys.
            VoiceDictation.shared.field = { [weak ask] in ask?.isOpen == true && ask?.focusField == true ? ask : nil }
        }
    }
    let model = WexMenuModel(canvas: nil)
    let ask = WexAskModel()
    let viewport = WexViewport()
    lazy var list = WexListModel(model: model)
    let toast = WexToast()
    @Published var hidden = false
    var toggle: () -> Void = {}
}

/// The title bar's own part, right of the traffic lights: the side menu button, and the wex logo
/// once the menu is hidden, on a dark plate (the artifact's .chrome).
struct WexChrome: View {
    @ObservedObject var state: WexSideMenuState
    @State private var hover = false
    /// The keyboard is on the button: it lights as under the pointer (.tbtn:focus-visible).
    @State private var keyed = false

    /// The button sits at the artifact's x 84 (padding 14, three 12pt lights 8 apart, gap 8 + margin 10),
    /// 12pt right of AppKit's larger lights, which end at x 72 in a compact title bar.
    static let buttonX: CGFloat = 84
    static let logoX: CGFloat = buttonX + 28 + 8 + 4
    /// Report UI Bug sits right of the side menu button while the menu shows (the logo takes
    /// that spot once it's hidden).
    static let reportX: CGFloat = buttonX + 28 + 4

    /// The plate hugs the logo shown (the artifact's flex box): its padding 8 and 1pt border after it.
    static func plateWidth(block: Bool) -> CGFloat {
        logoX + WexLogoView.size(block: block).width + 8 + 1
    }

    @AppStorage("WexLogoBlock") private var block = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The plate's size changes at once (the logo shows or not); its fill and border fade .2s.
            WexChromePlate()
                .fill(Color(losttyHex: 0x17151B).opacity(state.hidden ? 0.85 : 0))
                .overlay(WexChromePlate(edgesOnly: true).stroke(state.hidden ? WexTheme.hairline : .clear, lineWidth: 1))
                .animation(WexAskStyle.ease(0.2), value: state.hidden)
                .frame(width: state.hidden ? Self.plateWidth(block: block) : Self.buttonX + 28 + 8, height: 40)
            Button(action: state.toggle) {
                WexSidebarIcon()
                    .foregroundStyle(hover || keyed || !state.hidden ? WexTheme.textPrimary : WexTheme.textSecondary)
                    .frame(width: 28, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .circular).fill(hover || keyed ? WexTheme.surfaceRaised : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .backport.pointerStyle(.link)
            .modifier(WexKeyFocus(lit: $keyed, action: state.toggle))
            .onHover { hover = $0 }
            .help(state.hidden ? "Show Side Menu (⌃⌘S)" : "Hide Side Menu (⌃⌘S)")
            .accessibilityLabel(state.hidden ? "Show Side Menu" : "Hide Side Menu")
            .offset(x: Self.buttonX, y: 8)
            if !state.hidden {
                WexReportBugButton(canvas: state.canvas)
                    .offset(x: Self.reportX, y: 8)
                    .transition(.opacity)
            }
            ZStack(alignment: .topLeading) {
                if state.hidden {
                    WexLogoView()
                        .frame(height: 40)
                        // Centered it lands 0.5pt below the artifact's.
                        .offset(y: -0.5)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 8)), removal: .identity))
                }
            }
            .offset(x: Self.logoX)
            .animation(WexAskStyle.ease(0.2), value: state.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
    }
}

/// The plate's shape: square but for its bottom right corner (radius 12); the border runs only
/// down its right side and along its bottom.
struct WexChromePlate: Shape {
    var edgesOnly = false

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 12
        var path = Path()
        if edgesOnly {
            let x = rect.maxX - 0.5, y = rect.maxY - 0.5
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: y - r))
            path.addArc(center: CGPoint(x: x - r, y: y - r), radius: r, startAngle: .zero, endAngle: .degrees(90), clockwise: false)
            path.addLine(to: CGPoint(x: rect.minX, y: y))
            return path
        }
        path.move(to: rect.origin)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .zero, endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The artifact's 16×14 side menu icon: a 14×12 rounded frame, radius 2.5, split at x 6, stroked 1.4.
/// Report UI Bug as a button: the same capture as ⌘⌥⇧B. It lights under the pointer, dims while
/// pressed, taps the trackpad, and shows a check for a moment once the report is saved.
struct WexReportBugButton: View {
    weak var canvas: CanvasController?
    @State private var hover = false
    @State private var keyed = false
    @State private var saved = false

    var body: some View {
        Button(action: report) {
            Image(systemName: saved ? "checkmark" : "ladybug")
                .font(.system(size: 13, weight: .regular))
                .contentTransition(.opacity)
                .foregroundStyle(saved ? WexTheme.textPrimary : hover || keyed ? WexTheme.textPrimary : WexTheme.textSecondary)
                .frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .circular).fill(hover || keyed ? WexTheme.surfaceRaised : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(WexReportPressStyle())
        .backport.pointerStyle(.link)
        .modifier(WexKeyFocus(lit: $keyed, action: report))
        .onHover { hover = $0 }
        .animation(WexAskStyle.ease(0.15), value: hover)
        .animation(WexAskStyle.ease(0.2), value: saved)
        .help("Report UI Bug (⌥⇧⌘B)")
        .accessibilityLabel("Report UI Bug")
    }

    private func report() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        guard BugReportUI.captureNow(window: canvas?.window) != nil else { return }
        saved = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { saved = false }
    }
}

/// Dims a little while pressed.
private struct WexReportPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(WexAskStyle.ease(0.1), value: configuration.isPressed)
    }
}

struct WexSidebarIcon: View {
    var body: some View {
        Canvas { ctx, _ in
            var path = Path(roundedRect: CGRect(x: 1, y: 1, width: 14, height: 12), cornerRadius: 2.5, style: .circular)
            path.move(to: CGPoint(x: 6, y: 1))
            path.addLine(to: CGPoint(x: 6, y: 13))
            ctx.stroke(path, with: .foreground, lineWidth: 1.4)
        }
        .frame(width: 16, height: 14)
    }
}

/// The chrome's host: only the button and, with the menu hidden, the plate take clicks; the rest
/// of its strip passes them to the side menu under it.
final class WexChromeHost: NSHostingView<WexChrome> {
    var menuHidden: () -> Bool = { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        let button = NSRect(x: WexChrome.buttonX, y: 8, width: 28, height: 24)
        let report = NSRect(x: WexChrome.reportX, y: 8, width: 28, height: 24)
        let plate = NSRect(x: 0, y: 0, width: WexChrome.plateWidth(block: UserDefaults.standard.bool(forKey: "WexLogoBlock")), height: 40)
        guard button.contains(p) || (!menuHidden() && report.contains(p)) || (menuHidden() && plate.contains(p)) else { return nil }
        return super.hitTest(point)
    }
}

/// The search panel's host: clicks outside the panel and its scope menu pass through.
final class WexAskHost: NSHostingView<WexAskPanel> {
    weak var ask: WexAskModel?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let ask, ask.visible else { return nil }
        let p = convert(point, from: superview)
        guard ask.panelRect.contains(p) || ask.menuRect.contains(p) else { return nil }
        return super.hitTest(point)
    }
}
