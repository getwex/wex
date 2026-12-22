#if os(macOS)
import AppKit
import Carbon
import Foundation
import GhosttyKit

/// Compact 2D point for JSON serialization in bug reports.
struct BugPoint: Codable, Equatable {
    var x: Double
    var y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    init(_ point: CGPoint) {
        self.x = Double(point.x)
        self.y = Double(point.y)
    }
}

/// Compact rectangle for JSON serialization in bug reports.
struct BugRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: CGRect) {
        self.x = Double(rect.origin.x)
        self.y = Double(rect.origin.y)
        self.width = Double(rect.size.width)
        self.height = Double(rect.size.height)
    }
}

/// High-level UI region that received a mouse-down or drag.
enum BugViewKind: String, Codable, Equatable {
    case terminalSurface
    case bottomBar
    case titleBar
    case pill
    case card
    case other
}

/// What a mouse drag resulted in.
enum BugDragOutcome: String, Codable, Equatable {
    case selection
    case pan
    case cardMove
    case nothing
}

/// What caused a recorded state change in a logic-heavy feature.
enum BugStateCause: String, Codable, Equatable {
    case click
    case timer
    case message
    case view
    case unknown
}

/// Metadata about the AppKit view that took a click or drag hit.
struct HitViewInfo: Codable, Equatable {
    var className: String
    var viewKind: BugViewKind
    var identifier: String?
    var accessibilityIdentifier: String?
    var accessibilityLabel: String?
    var accessibilityRole: String?
    var frameInWindow: BugRect
    var frameTopLeft: BugRect
    var ancestors: [String]
}

/// Snapshot of the focused pane's last visible terminal output.
struct BugPaneOutput: Codable, Equatable {
    var surfaceID: String?
    var title: String?
    var pwd: String?
    var text: String
    var capturedAt: TimeInterval
}

/// One recorded entry in the rolling 30-second UI bug recorder.
struct BugRecordEntry: Codable, Equatable {
    var id: UInt64
    var uptime: TimeInterval
    var wallTime: TimeInterval
    var kind: Kind

    enum Kind: Codable, Equatable {
        case click(ClickEvent)
        case drag(DragEvent)
        case gesture(GestureEvent)
        case key(KeyEvent)
        case focus(FocusEvent)
        case output(PaneOutputEvent)
        case state(StateChangeEvent)
    }

    struct ClickEvent: Codable, Equatable {
        var phase: String
        var button: String
        var buttonNumber: Int
        var clickCount: Int
        var modifiers: [String]
        var windowNumber: Int?
        var windowTitle: String?
        var windowPoint: BugPoint
        var windowTopLeftPoint: BugPoint
        var screenPoint: BugPoint
        var hitView: HitViewInfo?
    }

    struct DragEvent: Codable, Equatable {
        var button: String
        var modifiers: [String]
        var windowNumber: Int?
        var windowTitle: String?
        var startWindowPoint: BugPoint
        var startTopLeftPoint: BugPoint
        var startScreenPoint: BugPoint
        var endWindowPoint: BugPoint
        var endTopLeftPoint: BugPoint
        var endScreenPoint: BugPoint
        var distance: Double
        var duration: TimeInterval
        var trailTopLeft: [BugPoint]
        var startHitView: HitViewInfo?
        var endHitView: HitViewInfo?
        var outcome: BugDragOutcome
        var hadSelectionBefore: Bool
        var hasSelectionAfter: Bool
    }

    struct GestureEvent: Codable, Equatable {
        var gestureKind: String
        var phase: String
        var modifiers: [String]
        var windowNumber: Int?
        var windowTopLeftPoint: BugPoint
        var deltaX: Double
        var deltaY: Double
        var magnification: Double
        var eventCount: Int
        var hitView: HitViewInfo?
    }

    struct KeyEvent: Codable, Equatable {
        var keyName: String
        var keyCode: UInt16?
        var modifiers: [String]
        var isRepeat: Bool
        var isSecureInput: Bool
        var windowNumber: Int?
    }

    struct FocusEvent: Codable, Equatable {
        var kind: String
        var windowNumber: Int?
        var windowTitle: String?
        var targetDescription: String?
    }

    struct PaneOutputEvent: Codable, Equatable {
        var surfaceID: String?
        var title: String?
        var text: String
    }

    struct StateChangeEvent: Codable, Equatable {
        var feature: String
        var key: String
        var oldState: String
        var newState: String
        var cause: BugStateCause
        var detail: String?
    }

    private static func hitViewBytes(_ hit: HitViewInfo?) -> Int {
        guard let hit else { return 0 }
        var bytes = 128 + hit.className.utf8.count
        bytes += hit.identifier?.utf8.count ?? 0
        bytes += hit.accessibilityIdentifier?.utf8.count ?? 0
        bytes += hit.accessibilityLabel?.utf8.count ?? 0
        bytes += hit.accessibilityRole?.utf8.count ?? 0
        bytes += hit.ancestors.reduce(0) { $0 + $1.utf8.count + 16 }
        return bytes
    }

    /// Conservative in-memory byte estimate used to enforce the rolling memory cap.
    var approxBytes: Int {
        var bytes = 128
        switch kind {
        case .click(let e):
            bytes += e.phase.utf8.count + e.button.utf8.count
            bytes += e.windowTitle?.utf8.count ?? 0
            bytes += e.modifiers.reduce(0) { $0 + $1.utf8.count + 16 }
            bytes += Self.hitViewBytes(e.hitView)
        case .drag(let e):
            bytes += e.button.utf8.count + (e.windowTitle?.utf8.count ?? 0)
            bytes += e.modifiers.reduce(0) { $0 + $1.utf8.count + 16 }
            bytes += e.trailTopLeft.count * 16
            bytes += Self.hitViewBytes(e.startHitView)
            bytes += Self.hitViewBytes(e.endHitView)
        case .gesture(let e):
            bytes += e.gestureKind.utf8.count + e.phase.utf8.count
            bytes += e.modifiers.reduce(0) { $0 + $1.utf8.count + 16 }
            bytes += Self.hitViewBytes(e.hitView)
        case .key(let e):
            bytes += e.keyName.utf8.count
            bytes += e.modifiers.reduce(0) { $0 + $1.utf8.count + 16 }
        case .focus(let e):
            bytes += e.kind.utf8.count
            bytes += e.windowTitle?.utf8.count ?? 0
            bytes += e.targetDescription?.utf8.count ?? 0
        case .output(let e):
            bytes += e.surfaceID?.utf8.count ?? 0
            bytes += e.title?.utf8.count ?? 0
            bytes += e.text.utf8.count
        case .state(let e):
            bytes += e.feature.utf8.count + e.key.utf8.count
            bytes += e.oldState.utf8.count + e.newState.utf8.count
            bytes += e.detail?.utf8.count ?? 0
        }
        return bytes
    }
}

/// Exportable snapshot of the last 30 seconds of recorded UI activity.
struct BugRecordSnapshot: Codable, Equatable {
    var capturedAt: TimeInterval
    var uptime: TimeInterval
    var windowSeconds: TimeInterval
    var approxBytes: Int
    var entries: [BugRecordEntry]
    var focusedPaneOutput: BugPaneOutput?
}

/// Rolling 30-second UI activity recorder with a strict 1-2 MB memory budget
/// and zero background polling timers.
@MainActor
final class BugRecorder {
    static let shared = BugRecorder()

    /// Default rolling retention window (30 seconds).
    static let defaultWindowSeconds: TimeInterval = 30.0
    /// Default memory cap (~1.5 MB, within the 1-2 MB budget).
    static let defaultMaxBytes: Int = 1_500_000
    /// Upper bound on entry count to bound array overhead.
    static let defaultMaxEntries: Int = 2_000
    /// Maximum UTF-8 bytes captured per focused-pane output sample.
    static let defaultMaxOutputBytes: Int = 8_192
    /// Minimum spacing between passive focused-pane output samples.
    static let defaultMinOutputInterval: TimeInterval = 1.0
    /// Minimum pointer travel (in points) for a mouse-down/up to count as a drag.
    static let dragDistanceThreshold: Double = 3.0
    /// Maximum sampled trail points stored per drag.
    static let maxDragTrailPoints: Int = 24
    /// Minimum interval between coalesced continuous gesture flushes.
    static let gestureCoalesceInterval: TimeInterval = 0.15

    let windowSeconds: TimeInterval
    let maxBytes: Int
    let maxEntries: Int
    let maxOutputBytes: Int
    let minOutputInterval: TimeInterval

    private let uptimeClock: () -> TimeInterval
    private let wallClock: () -> TimeInterval

    private var storage: [BugRecordEntry] = []
    private var sizes: [Int] = []
    private var head: Int = 0
    private(set) var approxBytes: Int = 0
    private var nextID: UInt64 = 1

    private var lastOutputUptime: TimeInterval = -.infinity
    private var lastOutputHash: Int?
    private var lastOutputSurfaceID: String?

    private struct ActiveDrag {
        var button: String
        var modifiers: [String]
        var windowNumber: Int?
        var windowTitle: String?
        var startUptime: TimeInterval
        var startWindowPoint: CGPoint
        var startTopLeftPoint: CGPoint
        var startScreenPoint: CGPoint
        var lastWindowPoint: CGPoint
        var lastTopLeftPoint: CGPoint
        var lastScreenPoint: CGPoint
        var maxDistance: Double
        var trailTopLeft: [BugPoint]
        var startHitView: HitViewInfo?
        weak var surfaceView: Ghostty.SurfaceView?
        weak var cardView: CardView?
        var hadSelectionBefore: Bool
        var selectionHashBefore: Int?
        var canvasOriginBefore: CGPoint?
        var cardOriginBefore: CGPoint?
    }

    private struct PendingGesture {
        var gestureKind: String
        var modifiers: [String]
        var windowNumber: Int?
        var windowTopLeftPoint: BugPoint
        var deltaX: Double
        var deltaY: Double
        var magnification: Double
        var eventCount: Int
        var hitView: HitViewInfo?
        var firstUptime: TimeInterval
    }

    private var activeDrag: ActiveDrag?
    private var pendingGesture: PendingGesture?

    private var isStarted = false
    private var eventMonitors: [Any] = []
    private var notificationObservers: [NSObjectProtocol] = []

    init(
        windowSeconds: TimeInterval = BugRecorder.defaultWindowSeconds,
        maxBytes: Int = BugRecorder.defaultMaxBytes,
        maxEntries: Int = BugRecorder.defaultMaxEntries,
        maxOutputBytes: Int = BugRecorder.defaultMaxOutputBytes,
        minOutputInterval: TimeInterval = BugRecorder.defaultMinOutputInterval,
        uptimeClock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.windowSeconds = windowSeconds
        self.maxBytes = maxBytes
        self.maxEntries = maxEntries
        self.maxOutputBytes = maxOutputBytes
        self.minOutputInterval = minOutputInterval
        self.uptimeClock = uptimeClock
        self.wallClock = wallClock
    }

    /// Number of active entries currently retained in the rolling buffer.
    var count: Int { storage.count - head }

    /// Installs local event monitors and focus notification observers.
    /// Does not start any timers or poll any cards.
    func start() {
        guard !isStarted else { return }
        isStarted = true

        let mouseMask: NSEvent.EventTypeMask = [
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseUp, .rightMouseUp, .otherMouseUp
        ]
        if let mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseMask, handler: { [weak self] event in
            self?.handleMouseEvent(event)
            return event
        }) {
            eventMonitors.append(mouseMonitor)
        }

        let gestureMask: NSEvent.EventTypeMask = [.scrollWheel, .magnify, .smartMagnify, .swipe]
        if let gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: gestureMask, handler: { [weak self] event in
            self?.handleGestureEvent(event)
            return event
        }) {
            eventMonitors.append(gestureMonitor)
        }

        if let keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            self?.handleKeyEvent(event)
            return event
        }) {
            eventMonitors.append(keyMonitor)
        }

        let center = NotificationCenter.default
        let focusNotifications: [(Notification.Name, String)] = [
            (NSWindow.didBecomeKeyNotification, "windowBecomeKey"),
            (NSWindow.didResignKeyNotification, "windowResignKey"),
            (NSWindow.didBecomeMainNotification, "windowBecomeMain"),
            (NSApplication.didBecomeActiveNotification, "appBecomeActive"),
            (NSApplication.didResignActiveNotification, "appResignActive"),
        ]

        for (name, kind) in focusNotifications {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    let window = note.object as? NSWindow
                    self?.recordFocus(
                        kind: kind,
                        windowNumber: window?.windowNumber,
                        windowTitle: window?.title,
                        targetDescription: window.map { String(describing: type(of: $0)) }
                    )
                    if kind == "windowBecomeKey" {
                        self?.sampleFocusedPaneOutput(in: window, force: true)
                    }
                }
            }
            notificationObservers.append(token)
        }
    }

    /// Removes all installed monitors and observers.
    func stop() {
        guard isStarted else { return }
        isStarted = false
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitors.removeAll()
        let center = NotificationCenter.default
        for observer in notificationObservers {
            center.removeObserver(observer)
        }
        notificationObservers.removeAll()
    }

    /// Clears all buffered entries.
    func reset() {
        storage.removeAll(keepingCapacity: false)
        sizes.removeAll(keepingCapacity: false)
        head = 0
        approxBytes = 0
        activeDrag = nil
        pendingGesture = nil
        lastOutputUptime = -.infinity
        lastOutputHash = nil
        lastOutputSurfaceID = nil
    }

    // MARK: - Recording API

    func record(_ kind: BugRecordEntry.Kind) {
        let now = uptimeClock()
        let entry = BugRecordEntry(
            id: nextID,
            uptime: now,
            wallTime: wallClock(),
            kind: kind
        )
        nextID += 1
        append(entry, now: now)
    }

    func recordFocus(
        kind: String,
        windowNumber: Int? = nil,
        windowTitle: String? = nil,
        targetDescription: String? = nil
    ) {
        record(.focus(.init(
            kind: kind,
            windowNumber: windowNumber,
            windowTitle: windowTitle.map { Self.truncate($0, maxLength: 160) },
            targetDescription: targetDescription.map { Self.truncate($0, maxLength: 160) }
        )))
    }

    /// Logs a state transition in a logic-heavy feature with its old state,
    /// new state, and cause (click, timer, message, view, or unknown).
    func recordStateChange(
        feature: String,
        key: String,
        oldState: String,
        newState: String,
        cause: BugStateCause,
        detail: String? = nil
    ) {
        guard oldState != newState else { return }
        record(.state(.init(
            feature: Self.truncate(feature, maxLength: 80),
            key: Self.truncate(key, maxLength: 80),
            oldState: Self.truncate(oldState, maxLength: 120),
            newState: Self.truncate(newState, maxLength: 120),
            cause: cause,
            detail: detail.map { Self.truncate($0, maxLength: 160) }
        )))
    }

    /// Records a key event using only its key name (never typed characters).
    /// When secure input is active, even the key name and key code are redacted.
    /// So is any key that types text: tmux hides a password prompt from Lostty.
    func recordKey(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        isRepeat: Bool,
        isSecureInput: Bool,
        windowNumber: Int?
    ) {
        let modifiers = Self.modifierNames(modifierFlags)
        if isSecureInput {
            record(.key(.init(
                keyName: "<redacted:secure-input>",
                keyCode: nil,
                modifiers: modifiers,
                isRepeat: isRepeat,
                isSecureInput: true,
                windowNumber: windowNumber
            )))
            return
        }

        let types = modifierFlags.isDisjoint(with: [.command, .control]) && !BugKeyName.isControl(keyCode)
        record(.key(.init(
            keyName: types ? BugKeyName.typed : BugKeyName.name(for: keyCode),
            keyCode: types ? nil : keyCode,
            modifiers: modifiers,
            isRepeat: isRepeat,
            isSecureInput: false,
            windowNumber: windowNumber
        )))
    }

    /// Records a focused pane's latest terminal output if non-empty and changed.
    func recordPaneOutput(surfaceID: String?, title: String?, text: String, force: Bool = false) {
        let now = uptimeClock()
        if !force, now - lastOutputUptime < minOutputInterval {
            return
        }
        let capped = Self.tailUTF8(text, maxBytes: maxOutputBytes)
        guard !capped.isEmpty else { return }

        let hash = capped.hashValue
        if !force, hash == lastOutputHash, surfaceID == lastOutputSurfaceID {
            return
        }

        lastOutputUptime = now
        lastOutputHash = hash
        lastOutputSurfaceID = surfaceID

        record(.output(.init(
            surfaceID: surfaceID,
            title: title.map { Self.truncate($0, maxLength: 160) },
            text: capped
        )))
    }

    /// Determines what a drag became from before/after terminal selection, canvas pan, and card position.
    static func classifyDragOutcome(
        hadSelectionBefore: Bool,
        selectionHashBefore: Int?,
        hasSelectionAfter: Bool,
        selectionHashAfter: Int?,
        canvasOriginBefore: CGPoint?,
        canvasOriginAfter: CGPoint?,
        cardOriginBefore: CGPoint?,
        cardOriginAfter: CGPoint?
    ) -> BugDragOutcome {
        if hasSelectionAfter && (!hadSelectionBefore || selectionHashAfter != selectionHashBefore) {
            return .selection
        }
        if let before = canvasOriginBefore, let after = canvasOriginAfter,
           hypot(after.x - before.x, after.y - before.y) >= 1.0 {
            return .pan
        }
        if let before = cardOriginBefore, let after = cardOriginAfter,
           hypot(after.x - before.x, after.y - before.y) >= 1.0 {
            return .cardMove
        }
        return .nothing
    }

    /// Returns a pruned snapshot of the rolling 30-second buffer and the
    /// currently focused pane's terminal output.
    func snapshot(includeLiveFocusedOutput: Bool = true) -> BugRecordSnapshot {
        flushPendingGesture(phase: "snapshot")
        let now = uptimeClock()
        prune(now: now)
        let focusedOutput = includeLiveFocusedOutput ? readLiveFocusedPaneOutput(in: NSApp.keyWindow) : nil
        return BugRecordSnapshot(
            capturedAt: wallClock(),
            uptime: now,
            windowSeconds: windowSeconds,
            approxBytes: approxBytes,
            entries: Array(storage[head...]),
            focusedPaneOutput: focusedOutput
        )
    }

    // MARK: - AppKit Event Handlers

    private func handleMouseEvent(_ event: NSEvent) {
        let window = event.window
        let windowPoint = event.locationInWindow
        let windowHeight = window?.frame.height ?? 0
        let windowTopLeft = CGPoint(x: windowPoint.x, y: windowHeight - windowPoint.y)
        let screenPoint = window.map { $0.convertPoint(toScreen: windowPoint) } ?? NSEvent.mouseLocation

        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let button: String = switch event.type {
            case .leftMouseDown: "left"
            case .rightMouseDown: "right"
            default: "other"
            }
            let hitResult = window.flatMap { Self.hitTest(at: windowPoint, in: $0) }
            let hitInfo = hitResult?.info
            let modifiers = Self.modifierNames(event.modifierFlags)
            let windowTitle = window.map { Self.truncate($0.title, maxLength: 160) }

            record(.click(.init(
                phase: "down",
                button: button,
                buttonNumber: event.buttonNumber,
                clickCount: event.clickCount,
                modifiers: modifiers,
                windowNumber: window?.windowNumber,
                windowTitle: windowTitle,
                windowPoint: BugPoint(windowPoint),
                windowTopLeftPoint: BugPoint(windowTopLeft),
                screenPoint: BugPoint(screenPoint),
                hitView: hitInfo
            )))

            let surfaceView = hitResult?.view.flatMap(Self.enclosingSurfaceView)
            let cardView = hitResult?.view.flatMap(Self.enclosingCardView)
            let (hadSel, selHash) = Self.selectionState(of: surfaceView)

            activeDrag = ActiveDrag(
                button: button,
                modifiers: modifiers,
                windowNumber: window?.windowNumber,
                windowTitle: windowTitle,
                startUptime: uptimeClock(),
                startWindowPoint: windowPoint,
                startTopLeftPoint: windowTopLeft,
                startScreenPoint: screenPoint,
                lastWindowPoint: windowPoint,
                lastTopLeftPoint: windowTopLeft,
                lastScreenPoint: screenPoint,
                maxDistance: 0,
                trailTopLeft: [BugPoint(windowTopLeft)],
                startHitView: hitInfo,
                surfaceView: surfaceView,
                cardView: cardView,
                hadSelectionBefore: hadSel,
                selectionHashBefore: selHash,
                canvasOriginBefore: CanvasController.shared?.scrollView.contentView.bounds.origin,
                cardOriginBefore: cardView?.frame.origin
            )

            sampleFocusedPaneOutput(in: window, force: false)

        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            guard var drag = activeDrag else { return }
            let dist = hypot(Double(windowPoint.x - drag.startWindowPoint.x),
                             Double(windowPoint.y - drag.startWindowPoint.y))
            drag.maxDistance = max(drag.maxDistance, dist)
            drag.lastWindowPoint = windowPoint
            drag.lastTopLeftPoint = windowTopLeft
            drag.lastScreenPoint = screenPoint
            if drag.trailTopLeft.count < Self.maxDragTrailPoints {
                if let last = drag.trailTopLeft.last {
                    let step = hypot(Double(windowTopLeft.x) - last.x, Double(windowTopLeft.y) - last.y)
                    if step >= 8.0 {
                        drag.trailTopLeft.append(BugPoint(windowTopLeft))
                    }
                }
            }
            activeDrag = drag

        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let button: String = switch event.type {
            case .leftMouseUp: "left"
            case .rightMouseUp: "right"
            default: "other"
            }
            let hitInfo = window.flatMap { Self.hitTest(at: windowPoint, in: $0)?.info }

            record(.click(.init(
                phase: "up",
                button: button,
                buttonNumber: event.buttonNumber,
                clickCount: event.clickCount,
                modifiers: Self.modifierNames(event.modifierFlags),
                windowNumber: window?.windowNumber,
                windowTitle: window.map { Self.truncate($0.title, maxLength: 160) },
                windowPoint: BugPoint(windowPoint),
                windowTopLeftPoint: BugPoint(windowTopLeft),
                screenPoint: BugPoint(screenPoint),
                hitView: hitInfo
            )))

            if let drag = activeDrag {
                activeDrag = nil
                let finalDist = max(
                    drag.maxDistance,
                    hypot(Double(windowPoint.x - drag.startWindowPoint.x),
                          Double(windowPoint.y - drag.startWindowPoint.y))
                )
                if finalDist >= Self.dragDistanceThreshold {
                    var trail = drag.trailTopLeft
                    let endTopLeft = BugPoint(windowTopLeft)
                    if trail.last != endTopLeft {
                        if trail.count >= Self.maxDragTrailPoints {
                            trail[trail.count - 1] = endTopLeft
                        } else {
                            trail.append(endTopLeft)
                        }
                    }
                    let (hasSelAfter, selHashAfter) = Self.selectionState(of: drag.surfaceView)
                    let outcome = Self.classifyDragOutcome(
                        hadSelectionBefore: drag.hadSelectionBefore,
                        selectionHashBefore: drag.selectionHashBefore,
                        hasSelectionAfter: hasSelAfter,
                        selectionHashAfter: selHashAfter,
                        canvasOriginBefore: drag.canvasOriginBefore,
                        canvasOriginAfter: CanvasController.shared?.scrollView.contentView.bounds.origin,
                        cardOriginBefore: drag.cardOriginBefore,
                        cardOriginAfter: drag.cardView?.frame.origin
                    )
                    record(.drag(.init(
                        button: drag.button,
                        modifiers: drag.modifiers,
                        windowNumber: drag.windowNumber,
                        windowTitle: drag.windowTitle,
                        startWindowPoint: BugPoint(drag.startWindowPoint),
                        startTopLeftPoint: BugPoint(drag.startTopLeftPoint),
                        startScreenPoint: BugPoint(drag.startScreenPoint),
                        endWindowPoint: BugPoint(windowPoint),
                        endTopLeftPoint: endTopLeft,
                        endScreenPoint: BugPoint(screenPoint),
                        distance: finalDist,
                        duration: max(0, uptimeClock() - drag.startUptime),
                        trailTopLeft: trail,
                        startHitView: drag.startHitView,
                        endHitView: hitInfo,
                        outcome: outcome,
                        hadSelectionBefore: drag.hadSelectionBefore,
                        hasSelectionAfter: hasSelAfter
                    )))
                }
            }

        default:
            break
        }
    }

    private func handleGestureEvent(_ event: NSEvent) {
        let window = event.window
        let windowPoint = event.locationInWindow
        let windowHeight = window?.frame.height ?? 0
        let topLeft = BugPoint(x: Double(windowPoint.x), y: Double(windowHeight - windowPoint.y))
        let modifiers = Self.modifierNames(event.modifierFlags)
        let now = uptimeClock()

        let kind: String
        let dx: Double
        let dy: Double
        let mag: Double
        switch event.type {
        case .scrollWheel:
            kind = "scroll"
            dx = Double(event.scrollingDeltaX)
            dy = Double(event.scrollingDeltaY)
            mag = 0
        case .magnify:
            kind = "magnify"
            dx = 0
            dy = 0
            mag = Double(event.magnification)
        case .smartMagnify:
            kind = "smartMagnify"
            dx = 0
            dy = 0
            mag = 0
        case .swipe:
            kind = "swipe"
            dx = Double(event.deltaX)
            dy = Double(event.deltaY)
            mag = 0
        default:
            return
        }

        let phaseName = Self.gesturePhaseName(phase: event.phase, momentum: event.momentumPhase)

        // Discrete events (smartMagnify, swipe, mouse wheel clicks) record immediately.
        if event.type == .smartMagnify || event.type == .swipe || (event.phase.isEmpty && event.momentumPhase.isEmpty) {
            flushPendingGesture(phase: "changed")
            let hitInfo = window.flatMap { Self.hitTest(at: windowPoint, in: $0)?.info }
            record(.gesture(.init(
                gestureKind: kind,
                phase: phaseName,
                modifiers: modifiers,
                windowNumber: window?.windowNumber,
                windowTopLeftPoint: topLeft,
                deltaX: dx,
                deltaY: dy,
                magnification: mag,
                eventCount: 1,
                hitView: hitInfo
            )))
            return
        }

        // Coalesce continuous trackpad streams to stay within memory budget.
        if var pending = pendingGesture,
           pending.gestureKind == kind,
           pending.windowNumber == window?.windowNumber {
            pending.deltaX += dx
            pending.deltaY += dy
            pending.magnification += mag
            pending.eventCount += 1
            pending.windowTopLeftPoint = topLeft
            pendingGesture = pending

            let isTerminal = event.phase == .ended || event.phase == .cancelled
                || event.momentumPhase == .ended || event.momentumPhase == .cancelled
            if isTerminal || (now - pending.firstUptime) >= Self.gestureCoalesceInterval {
                flushPendingGesture(phase: phaseName)
            }
        } else {
            flushPendingGesture(phase: "changed")
            let hitInfo = window.flatMap { Self.hitTest(at: windowPoint, in: $0)?.info }
            pendingGesture = PendingGesture(
                gestureKind: kind,
                modifiers: modifiers,
                windowNumber: window?.windowNumber,
                windowTopLeftPoint: topLeft,
                deltaX: dx,
                deltaY: dy,
                magnification: mag,
                eventCount: 1,
                hitView: hitInfo,
                firstUptime: now
            )
            if event.phase == .began || event.phase == .ended || event.phase == .cancelled {
                flushPendingGesture(phase: phaseName)
            }
        }
    }

    private func flushPendingGesture(phase: String) {
        guard let pending = pendingGesture else { return }
        pendingGesture = nil
        record(.gesture(.init(
            gestureKind: pending.gestureKind,
            phase: phase,
            modifiers: pending.modifiers,
            windowNumber: pending.windowNumber,
            windowTopLeftPoint: pending.windowTopLeftPoint,
            deltaX: pending.deltaX,
            deltaY: pending.deltaY,
            magnification: pending.magnification,
            eventCount: pending.eventCount,
            hitView: pending.hitView
        )))
    }

    private static func gesturePhaseName(phase: NSEvent.Phase, momentum: NSEvent.Phase) -> String {
        if phase == .began { return "began" }
        if phase == .ended { return "ended" }
        if phase == .cancelled { return "cancelled" }
        if phase == .changed { return "changed" }
        if momentum == .began { return "momentumBegan" }
        if momentum == .ended { return "momentumEnded" }
        if momentum == .cancelled { return "momentumCancelled" }
        if momentum == .changed { return "momentumChanged" }
        return "discrete"
    }

    private func handleKeyEvent(_ event: NSEvent) {
        let secure = SecureInput.shared.enabled || IsSecureEventInputEnabled()
        recordKey(
            keyCode: event.keyCode,
            modifierFlags: event.modifierFlags,
            isRepeat: event.isARepeat,
            isSecureInput: secure,
            windowNumber: event.window?.windowNumber
        )

        if !secure, event.keyCode == UInt16(kVK_Return) || event.keyCode == UInt16(kVK_ANSI_KeypadEnter) {
            sampleFocusedPaneOutput(in: event.window, force: false)
        }
    }

    // MARK: - Focused Pane Output (no polling)

    func sampleFocusedPaneOutput(in window: NSWindow?, force: Bool) {
        guard !(SecureInput.shared.enabled || IsSecureEventInputEnabled()) else { return }
        guard let output = readLiveFocusedPaneOutput(in: window) else { return }
        recordPaneOutput(
            surfaceID: output.surfaceID,
            title: output.title,
            text: output.text,
            force: force
        )
    }

    private func readLiveFocusedPaneOutput(in window: NSWindow?) -> BugPaneOutput? {
        guard !(SecureInput.shared.enabled || IsSecureEventInputEnabled()) else { return nil }
        guard let surfaceView = Self.focusedSurface(in: window),
              let text = Self.readViewportText(from: surfaceView, maxBytes: maxOutputBytes) else {
            return nil
        }
        return BugPaneOutput(
            surfaceID: surfaceView.id.uuidString,
            title: Self.truncate(surfaceView.title, maxLength: 160),
            pwd: surfaceView.pwd.map { Self.truncate($0, maxLength: 240) },
            text: text,
            capturedAt: wallClock()
        )
    }

    private static func focusedSurface(in window: NSWindow?) -> Ghostty.SurfaceView? {
        if let surface = window?.firstResponder as? Ghostty.SurfaceView {
            return surface
        }
        if let controller = window?.windowController as? TerminalController {
            return controller.focusedSurface
        }
        if let canvas = window?.windowController as? CanvasController {
            return canvas.focusedCard?.focusedSurface
        }
        return CanvasController.shared?.focusedCard?.focusedSurface
            ?? TerminalController.preferredParent?.focusedSurface
    }

    private static func readViewportText(from surfaceView: Ghostty.SurfaceView, maxBytes: Int) -> String? {
        guard let surface = surfaceView.surface else { return nil }
        let corner = { (coord: ghostty_point_coord_e) in
            ghostty_point_s(tag: GHOSTTY_POINT_VIEWPORT, coord: coord, x: 0, y: 0)
        }
        var text = ghostty_text_s()
        let selection = ghostty_selection_s(
            top_left: corner(GHOSTTY_POINT_COORD_TOP_LEFT),
            bottom_right: corner(GHOSTTY_POINT_COORD_BOTTOM_RIGHT),
            rectangle: false
        )
        guard ghostty_surface_read_text(surface, selection, &text) else { return nil }
        defer { ghostty_surface_free_text(surface, &text) }
        guard let ptr = text.text else { return nil }
        let raw = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        return tailUTF8(raw, maxBytes: maxBytes)
    }

    private static func selectionState(of surfaceView: Ghostty.SurfaceView?) -> (Bool, Int?) {
        guard let surface = surfaceView?.surface else { return (false, nil) }
        guard ghostty_surface_has_selection(surface) else { return (false, nil) }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(surface, &text) else { return (true, nil) }
        defer { ghostty_surface_free_text(surface, &text) }
        guard let ptr = text.text else { return (true, nil) }
        return (true, String(cString: ptr).hashValue)
    }

    // MARK: - Hit Testing & View Classification

    private struct HitResult {
        var view: NSView?
        var info: HitViewInfo
    }

    private static func hitTest(at windowPoint: NSPoint, in window: NSWindow) -> HitResult? {
        guard let root = window.contentView?.superview ?? window.contentView else { return nil }
        let hitPoint = root.superview?.convert(windowPoint, from: nil) ?? windowPoint
        guard let hit = root.hitTest(hitPoint) else { return nil }
        return HitResult(view: hit, info: describeView(hit, windowHeight: window.frame.height))
    }

    static func hitTestInfo(at windowPoint: NSPoint, in window: NSWindow) -> HitViewInfo? {
        hitTest(at: windowPoint, in: window)?.info
    }

    static func enclosingSurfaceView(from view: NSView) -> Ghostty.SurfaceView? {
        var cursor: NSView? = view
        while let current = cursor {
            if let surface = current as? Ghostty.SurfaceView { return surface }
            cursor = current.superview
        }
        return nil
    }

    static func enclosingCardView(from view: NSView) -> CardView? {
        var cursor: NSView? = view
        while let current = cursor {
            if let card = current as? CardView { return card }
            cursor = current.superview
        }
        return nil
    }

    /// Classifies a hit view into terminalSurface, bottomBar, titleBar, pill, card, or other.
    static func classifyViewKind(_ view: NSView) -> BugViewKind {
        var cursor: NSView? = view
        var sawCard = false
        while let current = cursor {
            if current is Ghostty.SurfaceView { return .terminalSurface }
            let name = String(describing: type(of: current))
            let id = current.identifier?.rawValue ?? ""
            let axID = current.accessibilityIdentifier()
            let combined = "\(name) \(id) \(axID)".lowercased()

            if combined.contains("bottombar") || combined.contains("usagebar") || combined.contains("statusbar") {
                return .bottomBar
            }
            if combined.contains("titlebar") || combined.contains("cardheader") || combined.contains("headerview") {
                return .titleBar
            }
            if combined.contains("pill") || combined.contains("tierbadge") {
                return .pill
            }
            if current is CardView {
                sawCard = true
            }
            cursor = current.superview
        }

        if let card = enclosingCardView(from: view) {
            let rectInCard = view.convert(view.bounds, to: card)
            if rectInCard.maxY <= ClaudeUsageBar.height + 4 {
                return .bottomBar
            }
            if rectInCard.minY >= card.bounds.height - CardView.headerHeight - 4 {
                return .titleBar
            }
            return .card
        }

        return sawCard ? .card : .other
    }

    static func describeView(_ view: NSView, windowHeight: CGFloat) -> HitViewInfo {
        let frameInWindow = view.convert(view.bounds, to: nil)
        let frameTopLeft = CGRect(
            x: frameInWindow.origin.x,
            y: windowHeight - frameInWindow.maxY,
            width: frameInWindow.width,
            height: frameInWindow.height
        )

        var ancestors: [String] = []
        var cursor = view.superview
        while let current = cursor, ancestors.count < 6 {
            let name = String(describing: type(of: current))
            if let id = current.identifier?.rawValue, !id.isEmpty {
                ancestors.append("\(name)#\(truncate(id, maxLength: 48))")
            } else {
                ancestors.append(name)
            }
            cursor = current.superview
        }

        let axID = view.accessibilityIdentifier()
        let axLabel = view.accessibilityLabel()
        let axRole = view.accessibilityRole()?.rawValue

        return HitViewInfo(
            className: String(describing: type(of: view)),
            viewKind: classifyViewKind(view),
            identifier: view.identifier?.rawValue.nilIfEmpty.map { truncate($0, maxLength: 80) },
            accessibilityIdentifier: axID.nilIfEmpty.map { truncate($0, maxLength: 80) },
            accessibilityLabel: axLabel?.nilIfEmpty.map { truncate($0, maxLength: 120) },
            accessibilityRole: axRole?.nilIfEmpty,
            frameInWindow: BugRect(frameInWindow),
            frameTopLeft: BugRect(frameTopLeft),
            ancestors: ancestors
        )
    }

    // MARK: - Rolling Buffer Internals

    private func append(_ entry: BugRecordEntry, now: TimeInterval) {
        let size = entry.approxBytes
        storage.append(entry)
        sizes.append(size)
        approxBytes += size
        prune(now: now)
    }

    private func prune(now: TimeInterval) {
        let cutoff = now - windowSeconds
        while head < storage.count {
            let tooOld = storage[head].uptime < cutoff
            let overCount = (storage.count - head) > maxEntries
            let overBytes = approxBytes > maxBytes && (storage.count - head) > 1
            if tooOld || overCount || overBytes {
                approxBytes = max(0, approxBytes - sizes[head])
                head += 1
            } else {
                break
            }
        }

        if head > 256 && head * 2 >= storage.count {
            storage.removeFirst(head)
            sizes.removeFirst(head)
            head = 0
        }
    }

    // MARK: - Helpers

    static func modifierNames(_ flags: NSEvent.ModifierFlags) -> [String] {
        var result: [String] = []
        if flags.contains(.command) { result.append("cmd") }
        if flags.contains(.shift) { result.append("shift") }
        if flags.contains(.option) { result.append("opt") }
        if flags.contains(.control) { result.append("ctrl") }
        if flags.contains(.function) { result.append("fn") }
        return result
    }

    static func truncate(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength, maxLength > 1 else { return text }
        return String(text.prefix(maxLength - 1)) + "…"
    }

    static func tailUTF8(_ text: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        let utf8 = text.utf8
        guard utf8.count > maxBytes else { return text }
        let suffix = utf8.suffix(maxBytes)
        return String(decoding: suffix, as: UTF8.self)
    }
}

/// Maps macOS virtual key codes to readable key names without ever inspecting
/// typed characters.
enum BugKeyName {
    private static let table: [UInt16: String] = [
        UInt16(kVK_ANSI_A): "a",
        UInt16(kVK_ANSI_B): "b",
        UInt16(kVK_ANSI_C): "c",
        UInt16(kVK_ANSI_D): "d",
        UInt16(kVK_ANSI_E): "e",
        UInt16(kVK_ANSI_F): "f",
        UInt16(kVK_ANSI_G): "g",
        UInt16(kVK_ANSI_H): "h",
        UInt16(kVK_ANSI_I): "i",
        UInt16(kVK_ANSI_J): "j",
        UInt16(kVK_ANSI_K): "k",
        UInt16(kVK_ANSI_L): "l",
        UInt16(kVK_ANSI_M): "m",
        UInt16(kVK_ANSI_N): "n",
        UInt16(kVK_ANSI_O): "o",
        UInt16(kVK_ANSI_P): "p",
        UInt16(kVK_ANSI_Q): "q",
        UInt16(kVK_ANSI_R): "r",
        UInt16(kVK_ANSI_S): "s",
        UInt16(kVK_ANSI_T): "t",
        UInt16(kVK_ANSI_U): "u",
        UInt16(kVK_ANSI_V): "v",
        UInt16(kVK_ANSI_W): "w",
        UInt16(kVK_ANSI_X): "x",
        UInt16(kVK_ANSI_Y): "y",
        UInt16(kVK_ANSI_Z): "z",
        UInt16(kVK_ANSI_0): "0",
        UInt16(kVK_ANSI_1): "1",
        UInt16(kVK_ANSI_2): "2",
        UInt16(kVK_ANSI_3): "3",
        UInt16(kVK_ANSI_4): "4",
        UInt16(kVK_ANSI_5): "5",
        UInt16(kVK_ANSI_6): "6",
        UInt16(kVK_ANSI_7): "7",
        UInt16(kVK_ANSI_8): "8",
        UInt16(kVK_ANSI_9): "9",
        UInt16(kVK_ANSI_Minus): "minus",
        UInt16(kVK_ANSI_Equal): "equal",
        UInt16(kVK_ANSI_LeftBracket): "leftBracket",
        UInt16(kVK_ANSI_RightBracket): "rightBracket",
        UInt16(kVK_ANSI_Backslash): "backslash",
        UInt16(kVK_ANSI_Semicolon): "semicolon",
        UInt16(kVK_ANSI_Quote): "quote",
        UInt16(kVK_ANSI_Comma): "comma",
        UInt16(kVK_ANSI_Period): "period",
        UInt16(kVK_ANSI_Slash): "slash",
        UInt16(kVK_ANSI_Grave): "grave",
        UInt16(kVK_Return): "return",
        UInt16(kVK_Tab): "tab",
        UInt16(kVK_Space): "space",
        UInt16(kVK_Delete): "delete",
        UInt16(kVK_ForwardDelete): "forwardDelete",
        UInt16(kVK_Escape): "escape",
        UInt16(kVK_LeftArrow): "left",
        UInt16(kVK_RightArrow): "right",
        UInt16(kVK_UpArrow): "up",
        UInt16(kVK_DownArrow): "down",
        UInt16(kVK_Home): "home",
        UInt16(kVK_End): "end",
        UInt16(kVK_PageUp): "pageUp",
        UInt16(kVK_PageDown): "pageDown",
        UInt16(kVK_F1): "f1",
        UInt16(kVK_F2): "f2",
        UInt16(kVK_F3): "f3",
        UInt16(kVK_F4): "f4",
        UInt16(kVK_F5): "f5",
        UInt16(kVK_F6): "f6",
        UInt16(kVK_F7): "f7",
        UInt16(kVK_F8): "f8",
        UInt16(kVK_F9): "f9",
        UInt16(kVK_F10): "f10",
        UInt16(kVK_F11): "f11",
        UInt16(kVK_F12): "f12",
        UInt16(kVK_ANSI_KeypadEnter): "keypadEnter",
    ]

    /// Stands for a key that types text.
    static let typed = "<typed>"

    private static let controls: Set<String> = [
        "return", "tab", "delete", "forwardDelete", "escape", "left", "right", "up", "down",
        "home", "end", "pageUp", "pageDown", "keypadEnter",
        "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12",
    ]

    /// Whether the key types no text, whatever the keyboard layout.
    static func isControl(_ keyCode: UInt16) -> Bool {
        table[keyCode].map(controls.contains) ?? false
    }

    static func name(for keyCode: UInt16) -> String {
        table[keyCode] ?? "key(\(keyCode))"
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
#endif
