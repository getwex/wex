import AppKit
import os

/// Logs each change of the pointer: what it became, the code that set it and
/// the view under it, and each time it hides or shows again. Read it with
/// `log show --last 10m --style compact --predicate 'category == "cursor"'`
/// (or `log stream` with the same predicate, live).
@MainActor
enum CursorTrace {
    static let log = Logger(subsystem: "com.lawliang.lostty", category: "cursor")
    private static var last = ""
    /// Why the canvas chose the pointer it's about to set; the next change logs it.
    static var reason: String?

    static func start() {
        guard !started else { return }
        started = true
        swap(NSCursor.self, #selector(NSCursor.set), #selector(NSCursor.wexTracedSet))
        swap(NSCursor.self, #selector(NSCursor.push), #selector(NSCursor.wexTracedPush))
        for (original, traced) in [
            (#selector(NSCursor.hide), #selector(NSCursor.wexTracedHide)),
            (#selector(NSCursor.unhide), #selector(NSCursor.wexTracedUnhide)),
            (#selector(NSCursor.setHiddenUntilMouseMoves(_:)), #selector(NSCursor.wexTracedSetHiddenUntilMouseMoves(_:))),
        ] {
            swap(object_getClass(NSCursor.self), original, traced)
        }
    }

    private static var started = false

    private static func swap(_ type: AnyClass?, _ original: Selector, _ traced: Selector) {
        guard let type, let a = class_getInstanceMethod(type, original),
              let b = class_getInstanceMethod(type, traced) else { return }
        method_exchangeImplementations(a, b)
    }

    static func set(_ cursor: NSCursor, how: String) {
        let name = name(of: cursor)
        guard name != last else { return }
        last = name
        hiddenUntilMove = false
        let why = reason.map { " because \($0)" } ?? ""
        reason = nil
        log.notice("\(how, privacy: .public) \(name, privacy: .public)\(why, privacy: .public) by \(caller(), privacy: .public) over \(viewUnderPointer(), privacy: .public)")
    }

    private static var hidden = false
    private static var hiddenUntilMove = false

    static func hiddenUntilMouseMoves() {
        guard !hiddenUntilMove else { return }
        hiddenUntilMove = true
        visibility("hide until the mouse moves")
    }

    static func visibility(_ what: String, hides: Bool) {
        guard hides != hidden else { return }
        hidden = hides
        visibility(what)
    }

    private static func visibility(_ what: String) {
        log.notice("\(what, privacy: .public) by \(caller(), privacy: .public) over \(viewUnderPointer(), privacy: .public)")
    }

    static func name(of cursor: NSCursor) -> String {
        let known: [(NSCursor, String)] = [
            (.arrow, "arrow"), (.iBeam, "text"), (.iBeamCursorForVerticalLayout, "vertical text"),
            (.openHand, "open hand (drag)"), (.closedHand, "closed hand (dragging)"),
            (.pointingHand, "pointing hand (link)"), (.crosshair, "crosshair"),
            (.resizeLeftRight, "resize left-right"), (.resizeUpDown, "resize up-down"),
            (.resizeLeft, "resize left"), (.resizeRight, "resize right"),
            (.resizeUp, "resize up"), (.resizeDown, "resize down"),
            (.contextualMenu, "context menu"), (.operationNotAllowed, "not allowed"),
            (.dragCopy, "drag copy"), (.dragLink, "drag link"), (.disappearingItem, "disappearing item"),
            (CanvasController.selectCursor, "select mode (arrow with box)"),
            (CanvasController.zoneCursor, "new zone (crosshair)"),
        ]
        if let match = known.first(where: { $0.0 === cursor }) { return match.1 }
        let size = cursor.image.size
        return "custom \(Int(size.width))x\(Int(size.height)) hotspot \(Int(cursor.hotSpot.x)),\(Int(cursor.hotSpot.y))"
    }

    /// The first frame of the app's own code that led here, demangled.
    private static func caller() -> String {
        let app = Bundle.main.executableURL?.lastPathComponent ?? ""
        for line in Thread.callStackSymbols.dropFirst(3) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count > 3, parts[1] == app else { continue }
            let symbol = parts[3...].dropLast(2).joined(separator: " ")
            if symbol.contains("CursorTrace") || symbol.contains("wexTraced") { continue }
            return demangle(symbol)
        }
        // AppKit on its own: a cursor rect or tracking area of the view under the pointer.
        return "AppKit (a view's cursor rect or tracking area)"
    }

    private typealias Demangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
    private static let swiftDemangle: Demangle? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle")
        .map { unsafeBitCast($0, to: Demangle.self) }

    private static func demangle(_ symbol: String) -> String {
        guard let swiftDemangle, let out = symbol.withCString({ swiftDemangle($0, strlen($0), nil, nil, 0) }) else { return symbol }
        defer { free(out) }
        // Keep it short: no module prefixes or argument types.
        let full = String(cString: out)
        let head = full.components(separatedBy: " in ").last ?? full
        return head.replacingOccurrences(of: "Wex.", with: "").replacingOccurrences(of: "Ghostty.", with: "")
            .components(separatedBy: "(").first ?? head
    }

    /// The view under the pointer and the two above it, front first.
    private static func viewUnderPointer() -> String {
        let mouse = NSEvent.mouseLocation
        let number = NSWindow.windowNumber(at: mouse, belowWindowWithWindowNumber: 0)
        guard let window = NSApp.window(withWindowNumber: number), let frame = window.contentView?.superview else {
            return "another app's window"
        }
        var chain: [String] = []
        var view = frame.hitTest(window.convertPoint(fromScreen: mouse))
        while let current = view, chain.count < 3 {
            chain.append("\(type(of: current))")
            view = current.superview
        }
        return chain.isEmpty ? "no view" : chain.joined(separator: " in ")
    }
}

extension NSCursor {
    @objc func wexTracedSet() {
        if Thread.isMainThread { MainActor.assumeIsolated { CursorTrace.set(self, how: "set") } }
        wexTracedSet()
    }

    @objc func wexTracedPush() {
        if Thread.isMainThread { MainActor.assumeIsolated { CursorTrace.set(self, how: "push") } }
        wexTracedPush()
    }

    @objc class func wexTracedHide() {
        if Thread.isMainThread { MainActor.assumeIsolated { CursorTrace.visibility("hide", hides: true) } }
        wexTracedHide()
    }

    @objc class func wexTracedUnhide() {
        if Thread.isMainThread { MainActor.assumeIsolated { CursorTrace.visibility("show", hides: false) } }
        wexTracedUnhide()
    }

    @objc class func wexTracedSetHiddenUntilMouseMoves(_ flag: Bool) {
        if flag, Thread.isMainThread { MainActor.assumeIsolated { CursorTrace.hiddenUntilMouseMoves() } }
        wexTracedSetHiddenUntilMouseMoves(flag)
    }
}
