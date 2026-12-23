import AppKit

/// How an agent tests a Debug Wex without taking the owner's focus. With
/// `WEX_TEST_DOOR` set to a path, the app never comes to the front by itself,
/// keeps drawing while other windows cover it, and takes input written to that
/// path (a FIFO), one command a line, which it feeds to its own window. The
/// owner's cursor, keyboard and front app never move. Release builds ignore it.
///
/// Commands; points are from the window's top-left, as a 1x screenshot of it:
///
///     move X Y            the pointer moves there (hover)
///     click X Y [right|shift]   a click
///     clicks N            the click count of the presses after it: 2 for a double click's second
///     down X Y | drag X Y | up X Y
///     appdown X Y [shift] | appdrag X Y | appup X Y   the same, as the app takes them from the
///                                             mouse: its event monitors see them
///     scroll X Y DY       a scroll, DY lines (positive is up)
///     swipe X Y DY MS     a two-finger swipe of DY points over MS ms, then its momentum
///     key SPEC            a key, such as `escape`, `return`, `cmd+k`, `shift+tab`, `a`
///     appkey SPEC         the same key through NSApp.sendEvent, so the app's event monitors see it
///     type TEXT           each character of TEXT as a key
///     askey               the window acts as the key window of an active app, still behind the others:
///                         a click moves SwiftUI's keyboard focus only in one (a button can fail only there)
///     areas X Y           lists the tracking areas' owners there (answered as an error line)
///     menu [ITEM]         the menu a click opened is held, never shown (TestDoorPopups): this lists
///                         its items (as an error line), or presses ITEM; a click or escape closes it
///     notices             the notices the app posted, kept from Notification Center (as an error line)
///     opened              what it asked another app to open, which stayed closed (as an error line)
///
/// Each command, done, appends `ok <command>` (or `error …`) to `<path>.out`.
enum TestDoor {
    #if DEBUG
    static let path: String? = ProcessInfo.processInfo.environment["WEX_TEST_DOOR"].flatMap { $0.isEmpty ? nil : $0 }
    /// Every Debug build is a test copy (the owner runs installed builds only): it stays behind
    /// the owner's windows, door or not, unless `WEX_FRONT=1` asks for the front.
    static let isDebugCopy = ProcessInfo.processInfo.environment["WEX_FRONT"] != "1"
    #else
    static let path: String? = nil
    static let isDebugCopy = false
    #endif

    static var isOpen: Bool { path != nil }

    /// A Debug test copy or test host: never in front of the owner's windows, and quits without asking.
    static var keepsBack: Bool { isOpen || isDebugCopy }

    /// Whether `window` counts as on screen: always while the door is open,
    /// as the owner's windows cover a test copy.
    static func showing(_ window: NSWindow?) -> Bool {
        guard let window, window.isVisible else { return false }
        return isOpen || window.occlusionState.contains(.visible)
    }

    private static var pending = ""
    private static var reader: FileHandle?

    /// Starts reading the door's commands, when it is open.
    static func start() {
        if keepsBack {
            keepBehind()
            watchFront()
            MainActor.assumeIsolated { TestDoorPopups.start() }
        }
        guard let path else { return }
        lendTrackingAreas()
        if access(path, F_OK) != 0 { mkfifo(path, 0o600) }
        // Read and write, so the FIFO never ends when a writer closes it.
        let fd = open(path, O_RDWR)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        handle.readabilityHandler = { handle in
            guard let text = String(bytes: handle.availableData, encoding: .utf8) else { return }
            DispatchQueue.main.async { take(text) }
        }
        reader = handle
    }

    private static var lentArea = 0

    /// An enter or exit event made here names its tracking area, as one from
    /// the window server does; SwiftUI's hover reads it.
    private static func lendTrackingAreas() {
        let selector = #selector(getter: NSEvent.trackingArea)
        guard let method = class_getInstanceMethod(NSEvent.self, selector) else { return }
        typealias Get = @convention(c) (NSEvent, Selector) -> NSTrackingArea?
        let original = unsafeBitCast(method_getImplementation(method), to: Get.self)
        let lent: @convention(block) (NSEvent) -> NSTrackingArea? = { event in
            (objc_getAssociatedObject(event, &lentArea) as? NSTrackingArea) ?? original(event, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(lent))
    }

    /// The tracking areas the pointer is in, as the door moved it.
    private static var inside: [NSTrackingArea] = []

    /// The pointer moves to `point`: the window server isn't told, so the
    /// door tells each tracking area it enters or leaves, and the views
    /// under it that follow the pointer, itself.
    /// The tracking areas under `point`, front to back as the views nest.
    private static func areas(_ point: NSPoint, in window: NSWindow) -> [NSTrackingArea] {
        guard let root = window.contentView?.superview ?? window.contentView else { return [] }
        var now: [NSTrackingArea] = []
        func walk(_ view: NSView) {
            guard !view.isHidden else { return }
            let local = view.convert(point, from: nil)
            for area in view.trackingAreas {
                let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect
                if rect.contains(local) { now.append(area) }
            }
            for sub in view.subviews { walk(sub) }
        }
        walk(root)
        return now
    }

    private static func hover(_ point: NSPoint, in window: NSWindow) {
        // AppKit sets tracking areas up as a window comes on screen, which one kept in the back
        // never quite does: set them up by hand.
        func refresh(_ view: NSView) {
            view.updateTrackingAreas()
            view.subviews.forEach(refresh)
        }
        if let root = window.contentView?.superview ?? window.contentView { refresh(root) }
        let now = areas(point, in: window)
        let time = ProcessInfo.processInfo.systemUptime
        func tell(_ type: NSEvent.EventType, _ area: NSTrackingArea) {
            guard let event = NSEvent.enterExitEvent(
                with: type, location: point, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) else { return }
            objc_setAssociatedObject(event, &lentArea, area, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            let owner = area.owner as? NSResponder
            if type == .mouseEntered { owner?.mouseEntered(with: event) } else { owner?.mouseExited(with: event) }
        }
        for area in inside where !now.contains(where: { $0 === area }) { tell(.mouseExited, area) }
        for area in now where !inside.contains(where: { $0 === area }) { tell(.mouseEntered, area) }
        inside = now
        guard let moved = NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
        var told: [ObjectIdentifier] = []
        for area in now where area.options.contains(.mouseMoved) {
            guard let owner = area.owner as? NSResponder, !told.contains(ObjectIdentifier(owner)) else { continue }
            told.append(ObjectIdentifier(owner))
            owner.mouseMoved(with: moved)
        }
    }

    /// A window brought to the very front goes just under the owner's front
    /// window instead.
    private static func keepBehind() {
        // The app never activates itself: pressing a terminal asks to.
        let never: @convention(block) (AnyObject) -> Void = { _ in
            NSLog("TestDoor: kept the app from activating: \(Thread.callStackSymbols.dropFirst(2).prefix(4).joined(separator: " | "))")
        }
        for selector in [#selector(NSApplication.activate(ignoringOtherApps:)), NSSelectorFromString("activate")] {
            if let method = class_getInstanceMethod(NSApplication.self, selector) {
                method_setImplementation(method, imp_implementationWithBlock(never))
            }
        }
        if let method = class_getInstanceMethod(NSRunningApplication.self, #selector(NSRunningApplication.activate(options:))) {
            typealias Activate = @convention(c) (NSRunningApplication, Selector, UInt) -> Bool
            let original = unsafeBitCast(method_getImplementation(method), to: Activate.self)
            let notMe: @convention(block) (NSRunningApplication, UInt) -> Bool = { app, options in
                app == NSRunningApplication.current ? false : original(app, #selector(NSRunningApplication.activate(options:)), options)
            }
            method_setImplementation(method, imp_implementationWithBlock(notMe))
        }
        if let method = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.makeKey)) {
            typealias Key = @convention(c) (NSWindow, Selector) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Key.self)
            let quiet: @convention(block) (NSWindow) -> Void = { window in
                if !window.isVisible { original(window, #selector(NSWindow.makeKey)) }
            }
            method_setImplementation(method, imp_implementationWithBlock(quiet))
        }
        let selector = #selector(NSWindow.order(_:relativeTo:))
        guard let method = class_getInstanceMethod(NSWindow.self, selector) else { return }
        typealias Order = @convention(c) (NSWindow, Selector, Int, Int) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Order.self)
        let guarded: @convention(block) (NSWindow, Int, Int) -> Void = { window, place, other in
            if place != NSWindow.OrderingMode.out.rawValue { lower(window) }
            if place == NSWindow.OrderingMode.above.rawValue, other == 0, let (mode, number) = behind(window) {
                original(window, selector, mode.rawValue, number)
            } else {
                original(window, selector, place, other)
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(guarded))

        // A window already showing isn't brought forward, nor made key: in
        // the back, a key window comes to the front.
        typealias Show = @convention(c) (NSWindow, Selector, Any?) -> Void
        for selector in [#selector(NSWindow.makeKeyAndOrderFront(_:)), #selector(NSWindow.orderFront(_:))] {
            guard let method = class_getInstanceMethod(NSWindow.self, selector) else { continue }
            let original = unsafeBitCast(method_getImplementation(method), to: Show.self)
            let back: @convention(block) (NSWindow, Any?) -> Void = { window, sender in
                if !window.isVisible {
                    lower(window)
                    original(window, selector, sender)
                    sendBack(window)
                }
            }
            method_setImplementation(method, imp_implementationWithBlock(back))
        }
        let regardless = #selector(NSWindow.orderFrontRegardless)
        if let method = class_getInstanceMethod(NSWindow.self, regardless) {
            typealias Order = @convention(c) (NSWindow, Selector) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Order.self)
            let back: @convention(block) (NSWindow) -> Void = { window in
                guard !window.isVisible else { return }
                lower(window)
                original(window, regardless)
                sendBack(window)
            }
            method_setImplementation(method, imp_implementationWithBlock(back))
        }
    }

    /// A window above the normal level (an alert run modal, a floating panel, a tooltip) would float
    /// over every app's windows: it comes down to theirs, where it goes behind the owner's.
    private static func lower(_ window: NSWindow) {
        if window.level > .normal { window.level = .normal }
    }

    /// A backstop for what `keepBehind` can't catch, such as a popover's window and the window it
    /// opens from: every 50 ms, any of the app's windows above the owner's front window goes back
    /// under it, parents first.
    private static func watchFront() {
        // Straight from the timer, which also fires while a dialog runs modal.
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated { pushBack() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func pushBack() {
        for window in NSApp.windows where window.isVisible && window.level > .normal { lower(window) }
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return }
        let me = Int(ProcessInfo.processInfo.processIdentifier)
        func number(_ entry: [String: Any]) -> Int { entry[kCGWindowNumber as String] as? Int ?? 0 }
        func pid(_ entry: [String: Any]) -> Int { entry[kCGWindowOwnerPID as String] as? Int ?? 0 }
        let normal = list.filter { ($0[kCGWindowLayer as String] as? Int) == NSWindow.Level.normal.rawValue }
        guard let first = normal.firstIndex(where: { pid($0) != me }), first > 0 else { return }
        let risen = Set(normal.prefix(first).map(number))
        let windows = NSApp.windows.filter { risen.contains($0.windowNumber) }
        for window in windows.filter({ $0.parent == nil }) + windows.filter({ $0.parent != nil }) {
            window.order(.below, relativeTo: number(normal[first]))
        }
    }

    /// A window just shown goes back behind the owner's, unless it rides
    /// on a parent window.
    private static func sendBack(_ window: NSWindow) {
        guard window.parent == nil, let (mode, number) = behind(window) else { return }
        window.order(mode, relativeTo: number)
    }

    /// Where `window` goes instead of the very front: just below the front
    /// window of another app at its level.
    private static func behind(_ window: NSWindow) -> (NSWindow.OrderingMode, Int)? {
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
        let me = Int(ProcessInfo.processInfo.processIdentifier), level = window.level.rawValue
        let same = list.filter { ($0[kCGWindowLayer as String] as? Int) == level }
        func number(_ entry: [String: Any]) -> Int { entry[kCGWindowNumber as String] as? Int ?? 0 }
        func pid(_ entry: [String: Any]) -> Int { entry[kCGWindowOwnerPID as String] as? Int ?? 0 }
        return same.first { pid($0) != me }.map { (.below, number($0)) }
    }

    private static func take(_ text: String) {
        pending += text
        while let end = pending.firstIndex(of: "\n") {
            let line = String(pending[..<end]).trimmingCharacters(in: .whitespaces)
            pending = String(pending[pending.index(after: end)...])
            guard !line.isEmpty else { continue }
            answer(run(line).map { "error \($0): \(line)" } ?? "ok \(line)")
        }
    }

    private static func answer(_ line: String) {
        guard let path, let data = (line + "\n").data(using: .utf8) else { return }
        let out = path + ".out"
        if let handle = FileHandle(forWritingAtPath: out) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            FileManager.default.createFile(atPath: out, contents: data)
        }
    }

    /// After `settings`, commands go to the Settings window until `canvas`.
    private static var onSettings = false

    /// The window commands go to: Settings after `settings`, else the largest one showing.
    private static var window: NSWindow? {
        if onSettings {
            return NSApp.windows.first { $0.isVisible && $0.title == "Wex Settings" }
        }
        return NSApp.windows
            .filter { $0.isVisible && $0.level == .normal }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// The window with a text cursor in it, such as a popup's field, which
    /// keys go to before the main window.
    private static var typing: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.firstResponder is NSTextView }
    }

    /// Runs one command; the reason it couldn't, or nil.
    private static func run(_ line: String) -> String? {
        let words = line.split(separator: " ", maxSplits: 1).map(String.init)
        let verb = words[0], rest = words.count > 1 ? words[1] : ""
        let args = rest.split(separator: " ").map(String.init)
        guard let window else {
            let all = NSApp.windows.map { "\($0.windowNumber) visible=\($0.isVisible) level=\($0.level.rawValue) \(Int($0.frame.width))x\(Int($0.frame.height)) \(type(of: $0))" }
            return "no window among \(all.joined(separator: "; "))"
        }
        let number = { (i: Int) in args.count > i ? Double(args[i]) : nil }
        /// The point, and the window on top there: a popover (a child window) takes its clicks.
        func point() -> (NSPoint, NSWindow)? {
            guard let x = number(0), let y = number(1) else { return nil }
            let screen = NSPoint(x: window.frame.minX + x, y: window.frame.maxY - y)
            let top = (window.childWindows ?? []).last { $0.isVisible && $0.frame.contains(screen) } ?? window
            return (NSPoint(x: screen.x - top.frame.minX, y: screen.y - top.frame.minY), top)
        }
        // A click or escape closes an open menu, as on screen.
        if ["click", "appclick", "down", "appdown"].contains(verb) || (verb == "key" && rest == "escape") {
            if MainActor.assumeIsolated({ TestDoorPopups.closeMenu() }), verb == "key" { return nil }
        }
        switch verb {
        case "settings":
            MainActor.assumeIsolated { SettingsUI.show(activate: false) }
            onSettings = true
        case "canvas":
            onSettings = false
        case "menu":
            return MainActor.assumeIsolated {
                rest.isEmpty ? "items: " + (TestDoorPopups.listMenu() ?? "no menu open") : TestDoorPopups.pressMenu(rest)
            }
        case "opened":
            return "opened: " + MainActor.assumeIsolated { TestDoorPopups.opened.joined(separator: " | ") }
        case "notices":
            return "notices: " + MainActor.assumeIsolated { TestDoorPopups.notices.joined(separator: " | ") }
        case "clicks":
            clicks = Int(args.first ?? "1") ?? 1
        case "move":
            guard let (p, at) = point() else { return "needs X Y" }
            hover(p, in: at)
        case "zoom":
            // zoom Z X Y: the canvas at zoom Z, centered on what's at window point X Y.
            guard let zoom = number(0), let x = number(1), let y = number(2),
                  let canvas = CanvasController.shared, canvas.window === window else { return "needs Z X Y on a canvas" }
            let inWindow = NSPoint(x: x, y: window.frame.height - y)
            let document = canvas.scrollView.documentView.map { $0.convert(inWindow, from: nil) } ?? inWindow
            canvas.glide(to: CanvasView(center: document, zoom: CGFloat(zoom)))
        case "areas":
            guard let (p, at) = point() else { return "needs X Y" }
            return "areas: " + areas(p, in: at).map { "\(type(of: $0.owner!))" }.joined(separator: ", ")
        case "click":
            guard let (p, at) = point() else { return "needs X Y" }
            let right = args.count > 2 && args[2] == "right"
            // The release waits in the queue for a control that tracks the
            // press in a loop of its own; the press goes straight in.
            post(right ? .rightMouseUp : .leftMouseUp, at: p, in: at, flags: args.count > 2 && args[2] == "shift" ? .shift : [])
            press(right ? .rightMouseDown : .leftMouseDown, at: p, in: at)
        case "appclick":
            // A click as the app takes it from the mouse: its event monitors
            // see it, and a view that takes no first click doesn't get it.
            guard let (p, at) = point() else { return "needs X Y" }
            // The release waits in the queue, for a control that tracks the press in a loop.
            post(.leftMouseUp, at: p, in: at)
            eventNumber += 1
            guard let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: at.windowNumber, context: nil, eventNumber: eventNumber, clickCount: clicks,
                pressure: 1) else { return nil }
            NSApp.preventWindowOrdering()
            NSApp.sendEvent(event)
        case "appdown", "appdrag", "appup":
            guard let (p, at) = point() else { return "needs X Y" }
            let flags: NSEvent.ModifierFlags = args.count > 2 && args[2] == "shift" ? .shift : []
            appSend(verb == "appdown" ? .leftMouseDown : verb == "appup" ? .leftMouseUp : .leftMouseDragged,
                    at: p, in: at, flags: flags)
        case "down", "drag", "up":
            guard let (p, at) = point() else { return "needs X Y" }
            press(verb == "down" ? .leftMouseDown : verb == "up" ? .leftMouseUp : .leftMouseDragged, at: p, in: at)
        case "scroll":
            guard let (p, at) = point(), let dy = number(2) else { return "needs X Y DY [DX]" }
            scroll(dy, sideways: number(3) ?? 0, at: p, in: at)
        case "swipe":
            // swipe X Y DY MS [option|command|control]
            guard let (p, at) = point(), let dy = number(2), let ms = number(3) else { return "needs X Y DY MS [mod]" }
            let flags: CGEventFlags = switch args.count > 4 ? args[4] : "" {
            case "option": .maskAlternate
            case "command": .maskCommand
            case "control": .maskControl
            default: []
            }
            swipe(dy, over: ms / 1000, at: p, in: at, flags: flags)
        case "sideswipe":
            guard let (p, at) = point(), let dx = number(2), let ms = number(3) else { return "needs X Y DX MS" }
            swipe(dx, over: ms / 1000, at: p, in: at, sideways: true)
        case "key":
            guard let key = Key(rest) else { return "unknown key" }
            press(key, in: typing ?? window)
        case "appkey":
            // A key as the app takes it from the keyboard, through its event
            // queue: its event monitors see it first, and Undo groups by it.
            guard let key = Key(rest) else { return "unknown key" }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: key.modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: key.characters, charactersIgnoringModifiers: key.bare,
                    isARepeat: false, keyCode: key.code) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
        case "type":
            for character in rest {
                guard let key = Key(String(character)) else { return "can't type \(character)" }
                press(key, in: typing ?? window)
            }
        case "capture":
            let root = rest.isEmpty ? nil : URL(fileURLWithPath: rest, isDirectory: true)
            do {
                let result = try MainActor.assumeIsolated {
                    try BugCapture.capture(window: window, outputRoot: root)
                }
                if let root {
                    try? result.folderURL.path.write(
                        to: root.appendingPathComponent("latest-capture.txt"),
                        atomically: true,
                        encoding: .utf8
                    )
                }
            } catch {
                return "capture failed: \(error.localizedDescription)"
            }
        case "askey":
            actAsKey(window)
        case "responder":
            // What has the keyboard: the view and, for a text box, the view it edits for.
            let responder = window.firstResponder
            let owner = (responder as? NSTextView)?.delegate.map { " for \(type(of: $0))" } ?? ""
            return "responder: " + (responder.map { "\(type(of: $0))" } ?? "none") + owner
        default:
            return "unknown command"
        }
        return nil
    }

    /// The window and the app say they're key and active, as when the owner uses them, while macOS keeps
    /// them in the back: SwiftUI moves the keyboard on a click only in a key window.
    private static func actAsKey(_ window: NSWindow) {
        let number = window.windowNumber
        for selector in [#selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.isMainWindow)] {
            guard let method = class_getInstanceMethod(NSWindow.self, selector) else { continue }
            let yes: @convention(block) (NSWindow) -> Bool = { $0.windowNumber == number }
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
        if let method = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)) {
            let yes: @convention(block) (NSApplication) -> Bool = { _ in true }
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
        if let method = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.keyWindow)) {
            let key: @convention(block) (NSApplication) -> NSWindow? = { $0.window(withWindowNumber: number) }
            method_setImplementation(method, imp_implementationWithBlock(key))
        }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        window.becomeKey()
        window.becomeMain()
    }

    private static var eventNumber = 0
    /// The click count `clicks N` sets for the presses after it: 2 makes
    /// the next press a double click's second.
    private static var clicks = 1

    /// A press, drag or release as the app takes it from the mouse, through
    /// its event monitors; a press is taken as a first click, and the window
    /// stays back.
    private static func appSend(
        _ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, flags: NSEvent.ModifierFlags = []) {
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: clicks,
            pressure: type == .leftMouseUp ? 0 : 1) else { return }
        if type == .leftMouseDown { stayBack(at: point, in: window) }
        NSApp.preventWindowOrdering()
        NSApp.sendEvent(event)
    }

    /// Into the app's own queue, so a control that tracks the mouse in a
    /// loop of its own reads the rest from there.
    private static func post(
        _ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, flags: NSEvent.ModifierFlags = []) {
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: clicks,
            pressure: type == .leftMouseUp || type == .rightMouseUp || type == .mouseMoved ? 0 : 1) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// A press, taken in the back as a drag from a background window is:
    /// every view under it takes a first click and holds the window's
    /// ordering, and the app is told not to bring the window forward.
    private static func press(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) {
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: eventNumber, clickCount: clicks,
            pressure: type == .leftMouseUp ? 0 : 1) else { return }
        stayBack(at: point, in: window)
        NSApp.preventWindowOrdering()
        window.sendEvent(event)
        NSApp.preventWindowOrdering()
    }

    /// Every view under `point` takes a first click without bringing its
    /// window forward.
    private static func stayBack(at point: NSPoint, in window: NSWindow) {
        let yes: @convention(block) (NSView, NSEvent?) -> Bool = { _, _ in true }
        var view = (window.contentView?.superview ?? window.contentView)?.hitTest(point)
        while let current = view {
            for selector in [#selector(NSView.acceptsFirstMouse(for:)), #selector(NSView.shouldDelayWindowOrdering(for:))] {
                if let method = class_getInstanceMethod(type(of: current), selector) {
                    method_setImplementation(method, imp_implementationWithBlock(yes))
                }
            }
            view = current.superview
        }
    }

    private static func scroll(_ lines: Double, sideways: Double, at point: NSPoint, in window: NSWindow) {
        let screen = window.convertPoint(toScreen: point)
        let height = NSScreen.screens.first?.frame.height ?? 0
        guard let cg = CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: Int32(lines), wheel2: Int32(sideways), wheel3: 0) else { return }
        cg.location = CGPoint(x: screen.x, y: height - screen.y)
        // Queued, as a real scroll comes: the app's event monitors see it too.
        guard let event = NSEvent(cgEvent: cg) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// A trackpad's swipe, 120 events a second as it sends them: the fingers,
    /// then a momentum that dies away.
    private static func swipe(
        _ dy: Double, over seconds: Double, at point: NSPoint, in window: NSWindow, flags: CGEventFlags = [],
        sideways: Bool = false) {
        let count = max(2, Int(seconds * 120))
        // The fingers rest first: "may begin".
        var steps = [(0.0, 0, 128)] + (0..<count).map { i in (dy / Double(count), 0, i == 0 ? 1 : 2) }
        steps.append((0, 0, 4))
        var speed = dy / Double(count)
        var momentum: [(Double, Int, Int)] = []
        while abs(speed) >= 0.5 {
            momentum.append((speed, momentum.isEmpty ? 1 : 2, 0))
            speed *= 0.965
        }
        steps += momentum + [(0, 3, 0)]
        let screen = window.convertPoint(toScreen: point)
        let height = NSScreen.screens.first?.frame.height ?? 0
        var next = 0, carry = 0.0
        let start = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "test-door.swipe", qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: 1 / 120)
        timer.setEventHandler {
            // Late or not, every event goes out: a busy app gets them in a heap, as from a real trackpad.
            while next < steps.count, ProcessInfo.processInfo.systemUptime - start >= Double(next) / 120 {
                let (delta, momentumPhase, phase) = steps[next]
                next += 1
                carry += delta
                let whole = carry.rounded(.towardZero)
                carry -= whole
                DispatchQueue.main.async {
                    guard let cg = CGEvent(
                        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                        wheel1: sideways ? 0 : Int32(whole), wheel2: sideways ? Int32(whole) : 0, wheel3: 0) else { return }
                    cg.location = CGPoint(x: screen.x, y: height - screen.y)
                    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase))
                    cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentumPhase))
                    cg.flags = flags
                    // Straight to the view: queued, it goes to the window in front at that spot, another app's.
                    // Hit-tested as the window does, with the scroll as the event at hand.
                    // It's the app's current event, as a real one is, for the hit tests that ask what's coming.
                    guard let event = NSEvent(cgEvent: cg) else { return }
                    let setCurrent = Selector(("_setCurrentEvent:"))
                    if NSApp.responds(to: setCurrent) { NSApp.perform(setCurrent, with: event) }
                    CanvasScrollView.handedScroll = event
                    let view = (window.contentView?.superview ?? window.contentView)?.hitTest(point)
                    CanvasScrollView.handedScroll = nil
                    view?.scrollWheel(with: event)
                }
            }
            if next == steps.count { timer.cancel() }
        }
        timer.resume()
    }

    private static func press(_ key: Key, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: key.modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key.characters, charactersIgnoringModifiers: key.bare,
                isARepeat: false, keyCode: key.code) else { continue }
            // A key equivalent (cmd+…) goes to the window's views, then the menus, as a real one does.
            if type == .keyDown, !key.modifiers.isDisjoint(with: [.command, .control]),
               window.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true { continue }
            window.sendEvent(event)
        }
    }

    /// A key as `key` names it: `cmd+shift+k`, `escape`, `a`.
    struct Key {
        var code: UInt16
        var bare: String
        var characters: String
        var modifiers: NSEvent.ModifierFlags

        init?(_ spec: String) {
            var parts = spec.count > 1 ? spec.split(separator: "+").map(String.init) : [spec]
            guard let name = parts.popLast() else { return nil }
            var flags: NSEvent.ModifierFlags = []
            for part in parts {
                switch part.lowercased() {
                case "cmd", "command": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "opt", "option", "alt": flags.insert(.option)
                case "ctrl", "control": flags.insert(.control)
                default: return nil
                }
            }
            let named: [String: (UInt16, String)] = [
                "escape": (53, "\u{1B}"), "return": (36, "\r"), "enter": (36, "\r"), "tab": (48, "\t"),
                "space": (49, " "), "delete": (51, "\u{7F}"), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"),
                "down": (125, "\u{F701}"), "up": (126, "\u{F700}"),
            ]
            if let (code, text) = named[name.lowercased()] {
                self.init(code: code, bare: text, characters: text, modifiers: flags)
                return
            }
            guard name.count == 1, let character = name.first else { return nil }
            let lower = String(character).lowercased()
            guard let code = Self.codes[lower] ?? Self.shifted[String(character)].flatMap({ Self.codes[$0] }) else { return nil }
            if character.isUppercase || Self.shifted[String(character)] != nil { flags.insert(.shift) }
            let text = flags.contains(.control) || flags.contains(.command) ? lower : String(character)
            let bare = flags.contains(.shift) ? String(character).uppercased() : lower
            self.init(code: code, bare: bare, characters: text, modifiers: flags)
        }

        private init(code: UInt16, bare: String, characters: String, modifiers: NSEvent.ModifierFlags) {
            self.code = code
            self.bare = bare
            self.characters = characters
            self.modifiers = modifiers
        }

        /// ANSI key codes.
        private static let codes: [String: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
            "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
            "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
            ".": 47, "`": 50, " ": 49,
        ]

        /// Shifted characters, by the key they're on.
        private static let shifted: [String: String] = [
            "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
            "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
            "~": "`",
        ]
    }
}
