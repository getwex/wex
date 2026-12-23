#if os(macOS)
import AppKit
import SwiftUI
import WebKit

/// Orca's `::orca-visual`, for the canvas: an agent writes an HTML page and
/// runs `lostty +visual <file>`, which reaches Lostty as the LOSTTY_VISUAL
/// user var, and the page opens in a card beside the agent's. The page
/// runs its own scripts, but reaches no network, reads only its own folder,
/// can't open windows or navigate away, keeps nothing, and has no way to
/// talk to Lostty.
enum OrcaVisual {
    static let userVar = "LOSTTY_VISUAL"
    /// The biggest page Wex opens. `wex +visual` refuses a bigger one (`size_limit` in visual.zig): change both together.
    static let sizeLimit = 5 * 1024 * 1024
    static let newSize = CGSize(width: 760, height: 560)

    /// Blocks every load but `file:` ones (WebKit's content blocker).
    static let rules = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},\
        {"trigger":{"url-filter":"^file:"},"action":{"type":"ignore-previous-rules"}}]
        """

    /// The page at `path` when it's one Lostty opens: an absolute path to a
    /// regular `.html` or `.htm` file, not a link, no bigger than
    /// `sizeLimit`, and not straight in the home folder or `/`, whose read
    /// access would reach everything.
    static func page(_ path: String, home: String = NSHomeDirectory()) -> URL? {
        guard path.hasPrefix("/"), ["html", "htm"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? Int ?? .max) <= sizeLimit else { return nil }
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        let folder = url.deletingLastPathComponent().path
        guard folder != "/", folder != URL(fileURLWithPath: home).resolvingSymlinksInPath().standardizedFileURL.path else { return nil }
        return url
    }

    /// Why the page at `path` doesn't open, in the owner's words, and what to do about it.
    static func trouble(_ path: String) -> (title: String, detail: String) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return ("This page is gone", "Its file was moved or deleted.")
        }
        if let size = attributes[.size] as? Int, size > sizeLimit {
            let megabytes = String(format: "%.1f", Double(size) / 1_048_576)
            return ("This page is too big to open",
                    "It's \(megabytes) MB, and Wex opens pages up to \(sizeLimit / 1_048_576) MB. Ask its agent to move the pictures and videos into files beside it.")
        }
        return ("Wex can't open this page", "It isn't a web page Wex can read.")
    }

    /// Whether the page may go to `url`: only to itself (a reload or an
    /// anchor on it). A frame inside it may also show a file from the page's
    /// own folder, as a page's earlier versions do in their tabs, or the page's
    /// own markup (`srcdoc`, or a blank frame it fills in), as UI design pages do.
    static func allows(_ url: URL?, page: URL, mainFrame: Bool = true) -> Bool {
        if !mainFrame, let url, ["about:srcdoc", "about:blank"].contains(url.absoluteString) { return true }
        guard let url, url.isFileURL else { return false }
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedPage = page.resolvingSymlinksInPath().standardizedFileURL
        if path == resolvedPage.path { return true }
        return !mainFrame && path.hasPrefix(resolvedPage.deletingLastPathComponent().path + "/")
    }

    /// No storage that outlives the card, no script handlers, no windows.
    @MainActor
    static func configuration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController = WKUserContentController()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // The content blocker doesn't see WebRTC. A private setting, so only where WebKit has it.
        if configuration.preferences.responds(to: NSSelectorFromString("_setPeerConnectionEnabled:")) {
            configuration.preferences.setValue(false, forKey: "peerConnectionEnabled")
        }
        return configuration
    }
}

/// A visual card's page view: loads `page` once the network is blocked,
/// and refuses every navigation away from it. Until the page first
/// finishes loading, or `longest` passes, a splash covers it. A pinch
/// zooms the page, and ⌘+, ⌘− and ⌘0 size it as a browser does.
@MainActor
/// A page takes the click that brings Wex forward: a press on its pause button pauses at once.
private final class FirstClickWeb: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A move handed to the view itself (the page popup's window does, as does Mark's layer over
    /// the page) goes to WebKit's own pointer tracking, which runs the page's hover.
    override func mouseMoved(with event: NSEvent) { pointer(#selector(NSResponder.mouseMoved(with:)), event) }
}

extension WKWebView {
    /// Hands `event` to what WebKit follows the pointer with: the owners of its tracking areas, plain
    /// objects rather than responders. It ignores a move, enter or exit sent to the web view itself.
    func pointer(_ selector: Selector, _ event: NSEvent) {
        var owners: [NSObject] = []
        for area in trackingAreas {
            guard let owner = area.owner as? NSObject, owner !== self, !owners.contains(where: { $0 === owner }),
                  owner.responds(to: selector) else { continue }
            owners.append(owner)
            owner.perform(selector, with: event)
        }
    }
}

final class OrcaVisualView: NSView, WKNavigationDelegate {
    let page: URL
    let web: WKWebView
    /// The network blocker is in: until then nothing loads.
    private(set) var isOffline = false
    /// The splash never stays longer than this.
    static let longest: TimeInterval = 10
    private var splash: NSView?
    /// Covers the page while it can't open, saying why.
    private(set) var trouble: NSView?

    init(page: URL) {
        self.page = page
        web = FirstClickWeb(frame: .zero, configuration: OrcaVisual.configuration())
        super.init(frame: .zero)
        web.navigationDelegate = self
        web.autoresizingMask = [.width, .height]
        web.allowsMagnification = true
        // A test copy works behind the owner's windows: its pages keep drawing there.
        let drawsCovered = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if TestDoor.isOpen, web.responds(to: drawsCovered) { web.perform(drawsCovered, with: nil) }
        // WebKit paints white until the page draws: show nothing behind the splash.
        web.setValue(false, forKey: "drawsBackground")
        web.isHidden = true
        addSubview(web)
        let background = (NSApp.delegate as? AppDelegate)?.ghostty.config.backgroundColor ?? .black
        let splash = NSHostingView(rootView: PageSplash(
            name: page.deletingPathExtension().lastPathComponent, background: background
        ))
        splash.frame = bounds
        splash.autoresizingMask = [.width, .height]
        addSubview(splash)
        self.splash = splash
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longest) { [weak self] in
            MainActor.assumeIsolated { self?.liftSplash() }
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "LosttyOrcaVisualOffline", encodedContentRuleList: OrcaVisual.rules
        ) { [weak self] list, _ in
            MainActor.assumeIsolated {
                // Without the blocker the page would reach the network: it isn't loaded.
                guard let self, let list else { return }
                self.web.configuration.userContentController.add(list)
                self.isOffline = true
                self.reload()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func reload() {
        guard isOffline else { return }
        guard let resolved = OrcaVisual.page(page.path) else { return showTrouble() }
        trouble?.removeFromSuperview()
        trouble = nil
        web.loadFileURL(resolved, allowingReadAccessTo: resolved.deletingLastPathComponent())
    }

    private func showTrouble() {
        trouble?.removeFromSuperview()
        let (title, detail) = OrcaVisual.trouble(page.path)
        let background = (NSApp.delegate as? AppDelegate)?.ghostty.config.backgroundColor ?? .black
        let cover = NSHostingView(rootView: PageTrouble(title: title, detail: detail, background: background))
        cover.frame = bounds
        cover.autoresizingMask = [.width, .height]
        addSubview(cover)
        trouble = cover
        liftSplash()
    }

    /// Each time the page finishes loading.
    var loaded: () -> Void = {}

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        liftSplash()
        loaded()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { liftSplash() }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) { liftSplash() }

    /// ⌘+, ⌘− and ⌘0 while the page has focus.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let responder = window?.firstResponder as? NSView, responder.isDescendant(of: web),
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.shift) == .command,
              let key = event.charactersIgnoringModifiers else { return super.performKeyEquivalent(with: event) }
        switch key {
        case "=", "+": web.pageZoom = min(web.pageZoom * 1.1, 5)
        case "-", "_": web.pageZoom = max(web.pageZoom / 1.1, 0.3)
        case "0": web.pageZoom = 1; web.magnification = 1
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    private func liftSplash() {
        web.isHidden = false
        guard let splash else { return }
        self.splash = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            splash.animator().alphaValue = 0
        } completionHandler: {
            splash.removeFromSuperview()
        }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        decisionHandler(OrcaVisual.allows(navigationAction.request.url, page: page, mainFrame: mainFrame) ? .allow : .cancel)
    }
}
/// A visual card's pages, one tab each, in the order they came; the tab
/// strip shows once there are two. Each page keeps its own view (and its
/// scroll), and only the one shown is on screen. `lostty +visual` on a page
/// shows its tab and reloads it; clicking a tab only shows it.
@MainActor
final class OrcaVisualTabs: NSView {
    static let stripHeight: CGFloat = 28

    /// The terminal whose pages these are.
    let pane: UUID?
    private(set) var pages: [URL]
    private(set) var shown: URL
    /// The tabs or the page shown changed.
    var changed: () -> Void = {}
    private var views: [String: OrcaVisualView] = [:]
    private let strip = NSStackView()

    init(pages: [URL], shown: URL, pane: UUID?) {
        self.pages = pages
        self.shown = shown
        self.pane = pane
        super.init(frame: .zero)
        wantsLayer = true
        strip.orientation = .horizontal
        strip.spacing = 2
        strip.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        strip.wantsLayer = true
        strip.layer?.backgroundColor = NSColor(white: 1, alpha: 0.04).cgColor
        addSubview(strip)
        showTabs()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func has(_ page: URL) -> Bool { pages.contains { $0.path == page.path } }

    /// `lostty +visual` on `page`: its tab, added last when it's new, shown
    /// with the page read again.
    func show(_ page: URL) {
        let fresh = !has(page)
        if fresh { pages.append(page) }
        shown = pages.first { $0.path == page.path } ?? page
        if !fresh { views[shown.path]?.reload() }
        showTabs()
        changed()
    }

    func reloadShown() { views[shown.path]?.reload() }

    private func view(for page: URL) -> OrcaVisualView {
        if let view = views[page.path] { return view }
        let view = OrcaVisualView(page: page)
        views[page.path] = view
        addSubview(view, positioned: .below, relativeTo: strip)
        return view
    }

    private func showTabs() {
        let current = view(for: shown)
        for (path, view) in views { view.isHidden = path != shown.path }
        current.isHidden = false
        for button in strip.arrangedSubviews { strip.removeArrangedSubview(button); button.removeFromSuperview() }
        for (index, page) in pages.enumerated() { strip.addArrangedSubview(tab(page, index: index)) }
        strip.isHidden = pages.count < 2
        needsLayout = true
    }

    private func tab(_ page: URL, index: Int) -> NSButton {
        let selected = page.path == shown.path
        let button = NSButton(title: "", target: self, action: #selector(pick(_:)))
        button.tag = index
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.layer?.backgroundColor = selected ? NSColor(white: 1, alpha: 0.1).cgColor : nil
        button.attributedTitle = NSAttributedString(string: "  \(page.deletingPathExtension().lastPathComponent)  ", attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: selected ? .semibold : .regular),
            .foregroundColor: selected ? NSColor.labelColor : NSColor.secondaryLabelColor,
        ])
        button.toolTip = page.path
        let menu = NSMenu()
        let close = NSMenuItem(title: "Close Tab", action: #selector(closeTab(_:)), keyEquivalent: "")
        close.target = self
        close.tag = index
        menu.addItem(close)
        button.menu = menu
        button.heightAnchor.constraint(equalToConstant: Self.stripHeight - 6).isActive = true
        return button
    }

    @objc private func pick(_ sender: NSButton) {
        guard pages.indices.contains(sender.tag) else { return }
        shown = pages[sender.tag]
        showTabs()
        changed()
    }

    @objc private func closeTab(_ sender: NSMenuItem) {
        guard pages.count > 1, pages.indices.contains(sender.tag) else { return }
        let page = pages.remove(at: sender.tag)
        views.removeValue(forKey: page.path)?.removeFromSuperview()
        if page.path == shown.path { shown = pages[min(sender.tag, pages.count - 1)] }
        showTabs()
        changed()
    }

    override func layout() {
        super.layout()
        let top = strip.isHidden ? 0 : Self.stripHeight
        strip.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Self.stripHeight)
        for view in views.values { view.frame = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top)) }
    }
}
#endif
