#if os(macOS)
import AppKit
import UserNotifications

/// What a test copy would otherwise show outside its own window, over the owner's: menus, notices,
/// other apps it opens, a menu bar icon, a bouncing Dock icon. A menu is held instead of shown, and
/// the door presses its items (`menu`); a notice is kept, unposted (`notices`); what it would open in
/// another app is listed, unopened (`opened`); the rest never happens.
@MainActor
enum TestDoorPopups {
    static func start() {
        holdMenus()
        keepNotices()
        keepOtherAppsClosed()
        hideStatusItems()
        noBounce()
    }

    // MARK: Menus

    /// The menu the app last popped up, open as far as the app knows, with the view it opened on.
    private static var held: (menu: NSMenu, view: NSView?)?

    /// Every pop-up menu is held, not shown: a menu window floats over every app's windows, and,
    /// open, takes the owner's next click and keys. Context menus, `popUp(positioning:)`, pop-up
    /// buttons and SwiftUI menus and pickers all open through AppKit's menu impl, whose pop-up calls
    /// these are.
    private static func holdMenus() {
        guard let impl = NSClassFromString("NSCocoaMenuImpl") else { return }
        func swap(_ name: String, _ block: Any) {
            guard let method = class_getInstanceMethod(impl, NSSelectorFromString(name)) else {
                NSLog("TestDoor: no \(name): pop-up menus may show")
                return
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        func menu(of impl: NSObject) -> NSMenu? { impl.value(forKey: "menu") as? NSMenu }
        typealias Context = @convention(block) (NSObject, NSMenu, AnyObject?, NSEvent?, NSView?, NSFont?, Bool, AnyObject?) -> Void
        let context: Context = { _, menu, _, _, view, _, _, _ in MainActor.assumeIsolated { hold(menu, in: view) } }
        swap("_popUpContextMenu:context:event:forView:withFont:async:completionBlock:", context)
        typealias Positioning = @convention(block) (NSObject, NSMenuItem?, UInt, CGPoint, NSView?, UInt, AnyObject?, Bool, AnyObject?) -> Bool
        let positioning: Positioning = { impl, _, _, _, view, _, _, _, _ in
            MainActor.assumeIsolated { menu(of: impl).map { hold($0, in: view) } }
            return false
        }
        swap("_popUpMenuPositioningItem:atCocoaIndex:atLocation:inView:withPrivateFlags:appearance:async:completionBlock:", positioning)
        typealias Positioned = @convention(block) (NSObject, NSMenuItem?, UInt, CGPoint, NSView?, UInt, AnyObject?) -> Bool
        let positioned: Positioned = { impl, _, _, _, view, _, _ in
            MainActor.assumeIsolated { menu(of: impl).map { hold($0, in: view) } }
            return false
        }
        swap("_popUpMenuPositioningItem:atCocoaIndex:atLocation:inView:withPrivateFlags:appearance:", positioned)
        typealias PositionedThen = @convention(block) (NSObject, NSMenuItem?, UInt, CGPoint, NSView?, UInt, AnyObject?, AnyObject?) -> Void
        let positionedThen: PositionedThen = { impl, _, _, _, view, _, _, _ in
            MainActor.assumeIsolated { menu(of: impl).map { hold($0, in: view) } }
        }
        swap("_popUpMenuPositioningItem:atCocoaIndex:atLocation:inView:withPrivateFlags:appearance:completionBlock:", positionedThen)
        // Pop-up buttons, each variant: the menu, then where, then the view.
        typealias Button = @convention(block) (NSObject, NSMenu, CGPoint, Double, NSView?) -> Void
        let button: Button = { _, menu, _, _, view in MainActor.assumeIsolated { hold(menu, in: view) } }
        for name in [
            "popUpMenu:atLocation:width:forView:withSelectedItem:withFont:",
            "popUpMenu:atLocation:width:forView:withSelectedItem:withFont:withFlags:withOptions:",
            "popUpMenu:atLocation:width:view:selectedItemIndexProvider:font:flags:options:",
            "popUpMenu:atLocation:width:view:selectedItemIndexProvider:font:positioningRect:flags:options:",
            "popUpMenu:atLocation:width:view:selectedItemIndexProvider:font:positioningRect:flags:options:completionBlock:",
        ] { swap(name, button) }
        typealias Relative = @convention(block) (NSObject, CGRect, NSView?, UInt, UInt, AnyObject?) -> Bool
        let relative: Relative = { impl, _, view, _, _, _ in
            MainActor.assumeIsolated { menu(of: impl).map { hold($0, in: view) } }
            return false
        }
        swap("_popUpMenuRelativeToRect:inView:preferredEdge:flags:options:", relative)
        // Any other way a menu opens shows on the owner's screen: the log says how it came.
        NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            guard let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated {
                guard !inMenuBar(menu) else { return }
                NSLog("TestDoor: a menu showed on screen: \(titles(menu)): \(Thread.callStackSymbols.prefix(40).joined(separator: " | "))")
            }
        }
    }

    private static func inMenuBar(_ menu: NSMenu) -> Bool {
        var top = menu
        while let parent = top.supermenu { top = parent }
        return top === NSApp.mainMenu
    }

    /// `menu` stays open, for the door's `menu` commands.
    private static func hold(_ menu: NSMenu, in view: NSView?) {
        closeMenu()
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        menu.delegate?.menuWillOpen?(menu)
        held = (menu, view)
        NSLog("TestDoor: held a menu instead of showing it: \(titles(menu))")
    }

    /// The held menu closes, as a click outside it or escape closes a menu; whether one was open.
    @discardableResult
    static func closeMenu() -> Bool {
        guard let (menu, _) = held else { return false }
        held = nil
        menu.delegate?.menuDidClose?(menu)
        return true
    }

    /// The held menu's items, as `Title`, `Title [on]`, `Title [off]` (disabled), `Title >` (a submenu).
    static func listMenu() -> String? {
        held.map { titles($0.menu) }
    }

    private static func titles(_ menu: NSMenu) -> String {
        menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }.map { item in
            item.title + (item.state == .on ? " [on]" : "") + (item.isEnabled ? "" : " [off]")
                + (item.hasSubmenu ? " >" : "")
        }.joined(separator: " | ")
    }

    /// Presses the held menu's item titled `title`, in a submenu too; the reason it couldn't, or nil.
    static func pressMenu(_ title: String) -> String? {
        guard let (menu, view) = held else { return "no menu open" }
        guard let item = find(title, in: menu) else { return "no item among \(titles(menu))" }
        guard item.isEnabled else { return "it is disabled" }
        guard !item.hasSubmenu, let owner = item.menu else { return "it opens a submenu: press an item in it" }
        let index = owner.index(of: item)
        closeMenu()
        if item.target == nil, let action = item.action, let view {
            // Nothing is key in a window kept back: the action goes up from the view the menu opened on.
            NSApp.sendAction(action, to: target(for: action, from: view), from: item)
        } else {
            owner.performActionForItem(at: index)
        }
        return nil
    }

    private static func find(_ title: String, in menu: NSMenu) -> NSMenuItem? {
        let items = menu.items.filter { !$0.isSeparatorItem && !$0.isHidden }
        if let item = items.first(where: { $0.title == title }) { return item }
        for item in items {
            if let sub = item.submenu {
                sub.delegate?.menuNeedsUpdate?(sub)
                sub.update()
                if let found = find(title, in: sub) { return found }
            }
        }
        return nil
    }

    private static func target(for action: Selector, from view: NSView) -> Any? {
        var responder: NSResponder? = view
        while let current = responder {
            if current.responds(to: action) { return current }
            responder = current.nextResponder
        }
        let window = view.window
        return [window?.delegate, NSApp, NSApp.delegate].compactMap { $0 as AnyObject? }
            .first { $0.responds(to: action) }
    }

    // MARK: Notices

    /// The notices the app posted, kept here, never shown: title, then body.
    private(set) static var notices: [String] = []

    /// Notification Center never hears from a test copy: asking leave would show the owner a
    /// prompt, and a notice a banner. It is always granted leave, and its notices are kept.
    private static func keepNotices() {
        let center = UNUserNotificationCenter.self
        if let method = class_getInstanceMethod(center, NSSelectorFromString("requestAuthorizationWithOptions:completionHandler:")) {
            let granted: @convention(block) (AnyObject, UInt, @escaping @convention(block) (Bool, Error?) -> Void) -> Void = { _, _, done in
                done(true, nil)
            }
            method_setImplementation(method, imp_implementationWithBlock(granted))
        }
        if let method = class_getInstanceMethod(center, NSSelectorFromString("addNotificationRequest:withCompletionHandler:")) {
            let kept: @convention(block) (AnyObject, UNNotificationRequest, (@convention(block) (Error?) -> Void)?) -> Void = { _, request, done in
                let line = [request.content.title, request.content.body].filter { !$0.isEmpty }.joined(separator: ": ")
                DispatchQueue.main.async { notices.append(line) }
                NSLog("TestDoor: kept a notice from Notification Center: \(line)")
                done?(nil)
            }
            method_setImplementation(method, imp_implementationWithBlock(kept))
        }
    }

    // MARK: Other apps

    /// What the app asked another app to open (a URL, a file, an app), in order; nothing opened.
    private(set) static var opened: [String] = []

    /// Another app opened from a test copy (TextEdit for the config, Finder, the browser, System
    /// Settings) comes up on the owner's screen: it's listed instead, and the caller told it failed.
    private static func keepOtherAppsClosed() {
        let workspace = NSWorkspace.self
        func swap(_ name: String, _ block: Any) {
            guard let method = class_getInstanceMethod(workspace, NSSelectorFromString(name)) else { return }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        func keep(_ what: String) {
            NSLog("TestDoor: kept another app from opening \(what)")
            DispatchQueue.main.async { opened.append(what) }
        }
        let refused = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        typealias Ran = @convention(block) (NSRunningApplication?, Error?) -> Void
        let url: @convention(block) (NSWorkspace, URL) -> Bool = { _, url in keep(url.absoluteString); return false }
        swap("openURL:", url)
        let configured: @convention(block) (NSWorkspace, URL, AnyObject?, Ran?) -> Void = { _, url, _, done in
            keep(url.absoluteString)
            done?(nil, refused)
        }
        swap("openURL:configuration:completionHandler:", configured)
        let with: @convention(block) (NSWorkspace, [URL], URL, AnyObject?, Ran?) -> Void = { _, urls, app, _, done in
            keep(urls.map(\.absoluteString).joined(separator: " ") + " in " + app.lastPathComponent)
            done?(nil, refused)
        }
        swap("openURLs:withApplicationAtURL:configuration:completionHandler:", with)
        let app: @convention(block) (NSWorkspace, URL, AnyObject?, Ran?) -> Void = { _, app, _, done in
            keep(app.path)
            done?(nil, refused)
        }
        swap("openApplicationAtURL:configuration:completionHandler:", app)
        let path: @convention(block) (NSWorkspace, String) -> Bool = { _, path in keep(path); return false }
        swap("openFile:", path)
        swap("launchApplication:", path)
        let pathIn: @convention(block) (NSWorkspace, String, String?) -> Bool = { _, path, app in
            keep(path + (app.map { " in " + $0 } ?? ""))
            return false
        }
        swap("openFile:withApplication:", pathIn)
        swap("selectFile:inFileViewerRootedAtPath:", pathIn)
        let reveal: @convention(block) (NSWorkspace, [URL]) -> Void = { _, urls in
            keep("Finder: " + urls.map(\.path).joined(separator: " "))
        }
        swap("activateFileViewerSelectingURLs:", reveal)
    }

    // MARK: Menu bar and Dock

    /// A status item would put the test copy's icon in the owner's menu bar.
    private static func hideStatusItems() {
        let selector = #selector(NSStatusBar.statusItem(withLength:))
        guard let method = class_getInstanceMethod(NSStatusBar.self, selector) else { return }
        typealias Make = @convention(c) (NSStatusBar, Selector, CGFloat) -> NSStatusItem
        let original = unsafeBitCast(method_getImplementation(method), to: Make.self)
        let hidden: @convention(block) (NSStatusBar, CGFloat) -> NSStatusItem = { bar, length in
            let item = original(bar, selector, length)
            item.isVisible = false
            return item
        }
        method_setImplementation(method, imp_implementationWithBlock(hidden))
    }

    /// A bell or a notice would bounce the test copy's icon in the owner's Dock.
    private static func noBounce() {
        let selector = #selector(NSApplication.requestUserAttention(_:))
        guard let method = class_getInstanceMethod(NSApplication.self, selector) else { return }
        let never: @convention(block) (NSApplication, UInt) -> Int = { _, _ in 0 }
        method_setImplementation(method, imp_implementationWithBlock(never))
    }
}
#endif
