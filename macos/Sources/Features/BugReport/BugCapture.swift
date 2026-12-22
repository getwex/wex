#if os(macOS)
import AppKit
import CoreGraphics
import Foundation

/// A single clickable/interactive element discovered in the accessibility tree
/// or AppKit view hierarchy, expressed in the screenshot's top-left coordinates.
struct BugHitElement: Codable, Equatable {
    var index: Int
    var source: String
    var role: String
    var subrole: String?
    var label: String?
    var identifier: String?
    var className: String?
    var viewKind: BugViewKind
    var isEnabled: Bool?
    var actions: [String]
    /// Hit frame in screenshot logical coordinates (origin at window top-left).
    var frameTopLeft: BugRect
    /// Original AppKit screen coordinates (origin at primary screen bottom-left).
    var screenFrame: BugRect
    /// Class name of the NSView returned by `hitTest` at this element's center.
    var centerHitClassName: String?
    /// High-level view kind returned by `hitTest` at this element's center.
    var centerHitViewKind: BugViewKind?
    /// True if `hitTest` at the element's center did not hit this view or its descendants (viewTree only).
    var hitTestMismatch: Bool?
}

/// Window, screen, zoom, and scale context at the moment of bug capture.
struct BugCaptureMetadata: Codable, Equatable {
    var formatVersion: Int
    var capturedAt: TimeInterval
    var capturedAtISO8601: String
    var bundleIdentifier: String?
    var appVersion: String?
    var osVersion: String
    var windowNumber: Int
    var windowTitle: String
    var windowClassName: String
    var windowFrame: BugRect
    var windowContentFrame: BugRect
    var screenName: String?
    var screenFrame: BugRect?
    var screenVisibleFrame: BugRect?
    var backingScaleFactor: Double
    var screenshotPixelWidth: Int
    var screenshotPixelHeight: Int
    var isCanvasWindow: Bool
    var canvasZoom: Double?
    var canvasMagnification: Double?
    var canvasVisibleRect: BugRect?
    var hitFrameCount: Int
    var recorderEntryCount: Int
    var hasWindowSnapshot: Bool
}

/// Output of one "Report UI bug" capture.
struct BugCaptureResult {
    var folderURL: URL
    var screenshotURL: URL?
    var metadataURL: URL
    var hitFramesURL: URL
    var recorderURL: URL
    var windowSnapshotURL: URL?
    var reportHTMLURL: URL?
    var metadata: BugCaptureMetadata
    var hitElements: [BugHitElement]
    var recordSnapshot: BugRecordSnapshot
}

/// Captures everything needed to diagnose and replay a UI bug into one folder:
/// screenshot, clickable hit frames, zoom/window/screen/scale metadata,
/// the recorder's 30-second rolling log, and `WindowSnapshot`.
@MainActor
enum BugCapture {
    static let maxAccessibilityDepth = 24
    static let maxAccessibilityElements = 1_500

    private static let clickableRoles: Set<String> = [
        NSAccessibility.Role.button.rawValue,
        NSAccessibility.Role.radioButton.rawValue,
        NSAccessibility.Role.checkBox.rawValue,
        NSAccessibility.Role.popUpButton.rawValue,
        NSAccessibility.Role.menuButton.rawValue,
        NSAccessibility.Role.link.rawValue,
        "AXTab",
        NSAccessibility.Role.tabGroup.rawValue,
        NSAccessibility.Role.row.rawValue,
        NSAccessibility.Role.cell.rawValue,
        NSAccessibility.Role.slider.rawValue,
        NSAccessibility.Role.textField.rawValue,
        "AXSearchField",
        NSAccessibility.Role.textArea.rawValue,
        "AXSegmentedControl",
        NSAccessibility.Role.disclosureTriangle.rawValue,
        NSAccessibility.Role.menuItem.rawValue,
        NSAccessibility.Role.incrementor.rawValue,
    ]

    private static let interactiveActions: Set<String> = [
        NSAccessibility.Action.press.rawValue,
        NSAccessibility.Action.showMenu.rawValue,
        NSAccessibility.Action.confirm.rawValue,
        NSAccessibility.Action.pick.rawValue,
    ]

    static func defaultReportsDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Wex", isDirectory: true)
            .appendingPathComponent("BugReports", isDirectory: true)
    }

    /// Converts an AppKit screen-space rect (bottom-left origin) into window
    /// top-left coordinates (matching a 1x screenshot of the window).
    static func screenRectToWindowTopLeft(_ screenRect: CGRect, windowFrame: CGRect) -> BugRect {
        BugRect(
            x: Double(screenRect.origin.x - windowFrame.origin.x),
            y: Double(windowFrame.maxY - screenRect.maxY),
            width: Double(screenRect.width),
            height: Double(screenRect.height)
        )
    }

    /// Captures the target window (or key/main/first visible window) into a new folder.
    @discardableResult
    static func capture(
        window explicitWindow: NSWindow? = nil,
        outputRoot: URL? = nil,
        recorder: BugRecorder = .shared,
        includeWindowSnapshot: Bool = true
    ) throws -> BugCaptureResult {
        guard let window = explicitWindow ?? targetWindow() else {
            throw NSError(
                domain: "WexBugCapture",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No Wex window is available to capture."]
            )
        }

        let root = outputRoot ?? defaultReportsDirectory()
        let folderName = makeFolderName()
        let folderURL = root.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let recordSnapshot = recorder.snapshot(includeLiveFocusedOutput: true)
        let hitElements = collectHitElements(in: window)
        let windowSnapshot = includeWindowSnapshot ? WindowSnapshot.capture() : nil
        let screenshot = captureScreenshot(of: window)

        var screenshotURL: URL?
        var pixelWidth = Int((window.frame.width * window.backingScaleFactor).rounded())
        var pixelHeight = Int((window.frame.height * window.backingScaleFactor).rounded())
        if let screenshot {
            let url = folderURL.appendingPathComponent("screenshot.png")
            try screenshot.data.write(to: url, options: .atomic)
            screenshotURL = url
            pixelWidth = screenshot.pixelWidth
            pixelHeight = screenshot.pixelHeight
        }

        let canvasController = (window.windowController as? CanvasController)
            ?? (CanvasController.shared?.window === window ? CanvasController.shared : nil)
        let screen = window.screen ?? NSScreen.main

        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        let metadata = BugCaptureMetadata(
            formatVersion: 1,
            capturedAt: now.timeIntervalSince1970,
            capturedAtISO8601: iso.string(from: now),
            bundleIdentifier: Bundle.main.bundleIdentifier,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            windowNumber: window.windowNumber,
            windowTitle: window.title,
            windowClassName: String(describing: type(of: window)),
            windowFrame: BugRect(window.frame),
            windowContentFrame: BugRect(window.contentLayoutRect),
            screenName: screen?.localizedName,
            screenFrame: screen.map { BugRect($0.frame) },
            screenVisibleFrame: screen.map { BugRect($0.visibleFrame) },
            backingScaleFactor: Double(window.backingScaleFactor),
            screenshotPixelWidth: pixelWidth,
            screenshotPixelHeight: pixelHeight,
            isCanvasWindow: canvasController != nil,
            canvasZoom: canvasController.map { Double($0.scrollView.shownZoom) },
            canvasMagnification: canvasController.map { Double($0.scrollView.magnification) },
            canvasVisibleRect: canvasController.map { BugRect($0.scrollView.documentVisibleRect) },
            hitFrameCount: hitElements.count,
            recorderEntryCount: recordSnapshot.entries.count,
            hasWindowSnapshot: windowSnapshot != nil
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let metadataURL = folderURL.appendingPathComponent("metadata.json")
        try encoder.encode(metadata).write(to: metadataURL, options: .atomic)

        let hitFramesURL = folderURL.appendingPathComponent("hit-frames.json")
        try encoder.encode(hitElements).write(to: hitFramesURL, options: .atomic)

        let recorderURL = folderURL.appendingPathComponent("recorder.json")
        try encoder.encode(recordSnapshot).write(to: recorderURL, options: .atomic)

        var windowSnapshotURL: URL?
        if let windowSnapshot {
            let url = folderURL.appendingPathComponent("window-snapshot.json")
            try encoder.encode(windowSnapshot).write(to: url, options: .atomic)
            windowSnapshotURL = url
        }

        let reportHTMLURL = try BugReportHTML.writeReport(
            to: folderURL,
            metadata: metadata,
            hitElements: hitElements,
            recorder: recordSnapshot,
            screenshotPNGData: screenshot?.data
        )

        return BugCaptureResult(
            folderURL: folderURL,
            screenshotURL: screenshotURL,
            metadataURL: metadataURL,
            hitFramesURL: hitFramesURL,
            recorderURL: recorderURL,
            windowSnapshotURL: windowSnapshotURL,
            reportHTMLURL: reportHTMLURL,
            metadata: metadata,
            hitElements: hitElements,
            recordSnapshot: recordSnapshot
        )
    }

    static func targetWindow() -> NSWindow? {
        if let key = NSApp.keyWindow, key.isVisible { return key }
        if let main = NSApp.mainWindow, main.isVisible { return main }
        if let canvas = CanvasController.shared?.window, canvas.isVisible { return canvas }
        return NSApp.orderedWindows.first(where: { $0.isVisible && !$0.isMiniaturized })
            ?? NSApp.windows.first
    }

    // MARK: - Screenshot Capture

    static func captureScreenshot(of window: NSWindow) -> (data: Data, pixelWidth: Int, pixelHeight: Int)? {
        if window.windowNumber > 0,
           let cgImage = CGWindowListCreateImage(
               .null,
               .optionIncludingWindow,
               CGWindowID(window.windowNumber),
               [.boundsIgnoreFraming, .bestResolution]
           ) {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let png = rep.representation(using: .png, properties: [:]) {
                return (png, cgImage.width, cgImage.height)
            }
        }

        // Fallback for offscreen or test windows: render the root view hierarchy.
        guard let root = window.contentView?.superview ?? window.contentView,
              root.bounds.width > 0, root.bounds.height > 0,
              let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
            return nil
        }
        root.cacheDisplay(in: root.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return (png, rep.pixelsWide, rep.pixelsHigh)
    }

    // MARK: - Hit Frame Collection (Accessibility + View Tree)

    static func collectHitElements(in window: NSWindow) -> [BugHitElement] {
        var elements: [BugHitElement] = []
        let windowFrame = window.frame
        let rootView = window.contentView?.superview ?? window.contentView

        // 1. Accessibility tree (captures SwiftUI buttons, tabs, rows, toggles inside NSHostingView).
        var visitedAX = Set<ObjectIdentifier>()
        func walkAX(_ obj: AnyObject, depth: Int) {
            guard depth <= maxAccessibilityDepth, elements.count < maxAccessibilityElements else { return }
            let oid = ObjectIdentifier(obj)
            guard visitedAX.insert(oid).inserted else { return }

            if let ax = obj as? NSAccessibilityProtocol {
                let role = ax.accessibilityRole()?.rawValue ?? ""
                let subrole = ax.accessibilitySubrole()?.rawValue
                var actions: [String] = []
                if let nsObj = obj as? NSObject {
                    if nsObj.responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformPress)) {
                        actions.append(NSAccessibility.Action.press.rawValue)
                    }
                    if nsObj.responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformShowMenu)) {
                        actions.append(NSAccessibility.Action.showMenu.rawValue)
                    }
                    if nsObj.responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformConfirm)) {
                        actions.append(NSAccessibility.Action.confirm.rawValue)
                    }
                    if nsObj.responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformPick)) {
                        actions.append(NSAccessibility.Action.pick.rawValue)
                    }
                }
                let isClickable = clickableRoles.contains(role)
                    || (role == NSAccessibility.Role.staticText.rawValue && !actions.isEmpty)

                let screenFrame = ax.accessibilityFrame()
                if isClickable, screenFrame.width > 0, screenFrame.height > 0 {
                    let topLeft = screenRectToWindowTopLeft(screenFrame, windowFrame: windowFrame)
                    let centerInWindow = NSPoint(
                        x: topLeft.x + topLeft.width / 2,
                        y: windowFrame.height - (topLeft.y + topLeft.height / 2)
                    )
                    let centerHit = rootView.flatMap { probeHitView(at: centerInWindow, root: $0) }
                    let rawLabel = ax.accessibilityLabel() ?? ax.accessibilityTitle()
                    let label = rawLabel.flatMap { $0.isEmpty ? nil : BugRecorder.truncate($0, maxLength: 120) }
                    let rawIdentifier = ax.accessibilityIdentifier()
                    let identifier = rawIdentifier.flatMap { $0.isEmpty ? nil : BugRecorder.truncate($0, maxLength: 80) }
                    let viewKind: BugViewKind = (obj as? NSView).map(BugRecorder.classifyViewKind)
                        ?? centerHit?.viewKind
                        ?? .other

                    elements.append(BugHitElement(
                        index: elements.count,
                        source: "accessibility",
                        role: role.isEmpty ? "AXElement" : role,
                        subrole: subrole,
                        label: label,
                        identifier: identifier,
                        className: String(describing: type(of: obj)),
                        viewKind: viewKind,
                        isEnabled: ax.isAccessibilityEnabled(),
                        actions: actions,
                        frameTopLeft: topLeft,
                        screenFrame: BugRect(screenFrame),
                        centerHitClassName: centerHit?.className,
                        centerHitViewKind: centerHit?.viewKind,
                        hitTestMismatch: nil
                    ))
                }

                if let children = ax.accessibilityChildren() {
                    for child in children {
                        walkAX(child as AnyObject, depth: depth + 1)
                    }
                }
            }
        }
        walkAX(window, depth: 0)

        // 2. AppKit view tree (captures NSControls, gesture views, SurfaceView, CardView, chrome).
        if let rootView {
            func walkView(_ view: NSView) {
                guard !view.isHidden, view.alphaValue > 0.01 else { return }
                let isInteresting = view is NSControl
                    || !view.gestureRecognizers.isEmpty
                    || view is Ghostty.SurfaceView
                    || view is CardView
                    || view.identifier != nil

                if isInteresting {
                    let frameInWindow = view.convert(view.bounds, to: nil)
                    if frameInWindow.width > 1, frameInWindow.height > 1 {
                        let screenFrame = window.convertToScreen(frameInWindow)
                        let topLeft = screenRectToWindowTopLeft(screenFrame, windowFrame: windowFrame)
                        let center = NSPoint(x: frameInWindow.midX, y: frameInWindow.midY)
                        let hit = probeHitView(at: center, root: rootView)
                        let hitMatches = hit.map { $0.view === view || $0.view.isDescendant(of: view) } ?? false

                        let label: String?
                        if let button = view as? NSButton, !button.title.isEmpty {
                            label = BugRecorder.truncate(button.title, maxLength: 120)
                        } else if let axLabel = view.accessibilityLabel(), !axLabel.isEmpty {
                            label = BugRecorder.truncate(axLabel, maxLength: 120)
                        } else {
                            label = nil
                        }

                        elements.append(BugHitElement(
                            index: elements.count,
                            source: "viewTree",
                            role: view.accessibilityRole()?.rawValue ?? String(describing: type(of: view)),
                            subrole: view.accessibilitySubrole()?.rawValue,
                            label: label,
                            identifier: view.identifier?.rawValue.isEmpty == false ? view.identifier?.rawValue : nil,
                            className: String(describing: type(of: view)),
                            viewKind: BugRecorder.classifyViewKind(view),
                            isEnabled: (view as? NSControl)?.isEnabled,
                            actions: [],
                            frameTopLeft: topLeft,
                            screenFrame: BugRect(screenFrame),
                            centerHitClassName: hit?.className,
                            centerHitViewKind: hit?.viewKind,
                            hitTestMismatch: !hitMatches
                        ))
                    }
                }

                for subview in view.subviews {
                    walkView(subview)
                }
            }
            walkView(rootView)
        }

        return elements
    }

    private struct ProbeResult {
        var view: NSView
        var className: String
        var viewKind: BugViewKind
    }

    private static func probeHitView(at windowPoint: NSPoint, root: NSView) -> ProbeResult? {
        let hitPoint = root.superview?.convert(windowPoint, from: nil) ?? windowPoint
        guard let hit = root.hitTest(hitPoint) else { return nil }
        return ProbeResult(
            view: hit,
            className: String(describing: type(of: hit)),
            viewKind: BugRecorder.classifyViewKind(hit)
        )
    }

    private static func makeFolderName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let shortID = String(UUID().uuidString.prefix(6)).lowercased()
        return "bug-\(formatter.string(from: Date()))-\(shortID)"
    }
}
#endif
