#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Orca: a Monitor terminal's card (`wex +job Monitor`) shows the Mac's load over its shell: what's
/// slowing the Mac, and which terminal is behind it.
@MainActor
final class OrcaMonitorPanel: CanvasHostingView<OrcaMonitorView> {
    static let job = "Monitor"

    let place: OrcaMonitorPlace
    /// The bar under it: drag to share the card with the shell.
    let handle = OrcaMonitorHandle()
    /// The space it shares with the shell, as last laid out.
    fileprivate var area: NSRect = .zero

    init(card: CardController) {
        let place = OrcaMonitorPlace(card: card.id)
        self.place = place
        super.init(rootView: OrcaMonitorView(model: .shared, place: place))
        place.changed = { [weak self] in self?.superview?.superview?.needsLayout = true }
        isFocused = { [weak card] in card?.isFocusedCard ?? false }
        handle.dragged = { [weak self] y in
            guard let self else { return }
            self.place.dragged(to: y - area.minY, in: area.height)
        }
        OrcaMonitorModel.shared.add(self, canvas: card.canvas)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// On screen: in a visible window and not panned off the canvas.
    var isShown: Bool {
        guard let window, window.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor else { return false }
        return !visibleRect.isEmpty
    }

    static func isMonitor(_ card: CardController, rows: [String: OrcaRowTitles.Row]? = nil) -> Bool {
        guard let pane = OrcaInstallQueuePanel.main(of: card) else { return false }
        return (rows ?? OrcaRowTitles.shared.rows)[pane.id.uuidString]?.job == job
    }

    /// Lays out `card`'s monitor in the top of `area`, adding or removing `panel`; returns what's left for
    /// the shell.
    static func layOut(_ panel: inout OrcaMonitorPanel?, card: CardController, in content: NSView, area: NSRect) -> NSRect {
        guard isMonitor(card), OrcaMonitorPlace.fits(area) else {
            if let old = panel { OrcaMonitorModel.shared.remove(old) }
            panel?.handle.removeFromSuperview()
            panel?.removeFromSuperview()
            panel = nil
            return area
        }
        let monitor = panel ?? OrcaMonitorPanel(card: card)
        if monitor.superview !== content { content.addSubview(monitor) }
        if monitor.handle.superview !== content { content.addSubview(monitor.handle) }
        panel = monitor
        monitor.area = area
        let height = monitor.place.height(in: area.height)
        monitor.frame = NSRect(x: area.minX, y: area.minY, width: area.width, height: height)
        monitor.handle.frame = NSRect(x: area.minX, y: area.minY + height - 4, width: area.width, height: 8)
        return NSRect(x: area.minX, y: area.minY + height, width: area.width, height: area.height - height)
    }
}

/// How much of its card a panel over the shell takes (the monitor, the install queue), and whether it's
/// folded: kept for each card.
@MainActor
final class OrcaMonitorPlace: ObservableObject {
    static let key = "WexMonitorPlaces"
    static let share = 0.5
    /// The shell keeps at least this much of the card, and the panel this much unless folded.
    static let shellHeight: CGFloat = 120
    static let panelHeight: CGFloat = 140
    /// Folded, only the panel's top row shows.
    static let foldedHeight: CGFloat = 34

    let card: UUID
    private let key: String
    var changed: (() -> Void)?
    @Published var share: Double { didSet { save() } }
    @Published var folded: Bool { didSet { save() } }

    init(card: UUID, key: String = OrcaMonitorPlace.key, share: Double = OrcaMonitorPlace.share) {
        self.card = card
        self.key = key
        let saved = UserDefaults.standard.dictionary(forKey: key)?[card.uuidString] as? [String: Any]
        self.share = saved?["share"] as? Double ?? share
        folded = saved?["folded"] as? Bool ?? false
    }

    /// Whether `area` has room for a panel and the shell.
    static func fits(_ area: NSRect) -> Bool { area.height > shellHeight + foldedHeight && area.width > 360 }

    /// The panel's height in `space`: its share, or its top row when folded.
    func height(in space: CGFloat) -> CGFloat {
        if folded { return Self.foldedHeight }
        let most = max(Self.panelHeight, space - Self.shellHeight)
        return (space * share).rounded().clamped(to: Self.panelHeight...most)
    }

    /// The bar was dragged to `height` in `space`: a new share, or folded when dragged near the top.
    func dragged(to height: CGFloat, in space: CGFloat) {
        let fold = height < Self.panelHeight / 2
        if fold != folded {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            folded = fold
        }
        if !fold, space > 0 { share = Double(height / space) }
    }

    private func save() {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[card.uuidString] = ["share": share, "folded": folded]
        UserDefaults.standard.set(all, forKey: key)
        changed?()
    }
}

/// The bar between a panel and the shell: the up-down cursor, a line that lights on hover, and a
/// drag that moves it.
final class OrcaMonitorHandle: NSView {
    /// Where the drag is now, in the card's content.
    var dragged: ((CGFloat) -> Void)?
    private let line = CALayer()
    private var hovered = false { didSet { update() } }
    private var dragging = false { didSet { update() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(line)
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        line.frame = NSRect(x: bounds.midX - 20, y: bounds.midY - 1.5, width: 40, height: 3)
        line.cornerRadius = 1.5
    }

    private func update() {
        line.backgroundColor = NSColor.white.withAlphaComponent(dragging ? 0.6 : hovered ? 0.4 : 0.14).cgColor
        line.setAffineTransform(dragging ? CGAffineTransform(scaleX: 1.4, y: 1) : .identity)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {
        dragging = true
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let content = superview else { return }
        dragged?(content.convert(event.locationInWindow, from: nil).y)
    }

    override func mouseUp(with event: NSEvent) { dragging = false }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// One Mac reading kept for the last ten minutes: each terminal's memory and processor.
struct OrcaMonitorSample: Equatable {
    var at: Date
    var memory: [UUID: Double]
    var cpu: [UUID: Double]
    var outsideMemory: Double
    var outsideCPU: Double
}

/// A terminal's memory went up fast: the chart's numbered pins.
struct OrcaMonitorJump: Equatable, Identifiable {
    let id: Int
    var at: Date
    var pane: UUID
    /// Gigabytes it grew.
    var grew: Double
    /// Its biggest process then.
    var process: String
}

/// What every Monitor card shows, read once for all of them: every 3 seconds while one is on screen,
/// every 10 while none is (so the last ten minutes stay whole), never while no Monitor card is open or
/// the lid is shut.
@MainActor
final class OrcaMonitorModel: ObservableObject {
    static let shared = OrcaMonitorModel()
    static let shownEvery: TimeInterval = 3
    static let hiddenEvery: TimeInterval = 10
    static let keep: TimeInterval = 10 * 60
    static let outside = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    /// The terminals past the biggest few, together.
    static let others = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    /// The terminals' colors, kept by each terminal while it's open (`color(of:)`).
    static let palette: [Color] = [0x338CED, 0xE76624, 0x00A888, 0xD28E05, 0xE24D8B].map { Color(losttyHex: $0) }
    static let outsideColor = Color(losttyHex: 0x0AAC23)
    static let othersColor = Color(losttyHex: 0x8A8394)

    @Published private(set) var reading: OrcaMonitorReading?
    @Published private(set) var history: [OrcaMonitorSample] = []
    @Published private(set) var jumps: [OrcaMonitorJump] = []
    @Published private(set) var names: [UUID: String] = [:]
    @Published private(set) var gpuHistory: [(at: Date, busy: Double)] = []
    @Published private(set) var thermalHistory: [(at: Date, state: Int)] = []

    private var panels: [ObjectIdentifier: () -> OrcaMonitorPanel?] = [:]
    private weak var canvas: CanvasController?
    private let queue = DispatchQueue(label: "com.lawliang.lostty.monitor", qos: .utility)
    private let sampler = OrcaMonitorSampler(owner: ProcessInfo.processInfo.processIdentifier)
    private var timer: DispatchSourceTimer?
    private var every: TimeInterval = 0
    private var changed: NSObjectProtocol?
    private var occlusion: NSObjectProtocol?
    /// The last reading, shown at once when a hidden card comes back on screen.
    private var latest: OrcaMonitorReading?
    private var slots: [UUID: Int] = [:]
    /// Kept every reading, shown (the published copies) only while a card is on screen.
    private var samples: [OrcaMonitorSample] = []
    private var pins: [OrcaMonitorJump] = []
    private var gpus: [(at: Date, busy: Double)] = []
    private var heats: [(at: Date, state: Int)] = []
    private var jumpCount = 0

    func add(_ panel: OrcaMonitorPanel, canvas: CanvasController?) {
        panels[ObjectIdentifier(panel)] = { [weak panel] in panel }
        if let canvas { self.canvas = canvas }
        if timer == nil { start() }
    }

    func remove(_ panel: OrcaMonitorPanel) {
        panels[ObjectIdentifier(panel)] = nil
        panels = panels.filter { $0.value() != nil }
        if panels.isEmpty { stop() }
    }

    private var anyShown: Bool { panels.values.contains { $0()?.isShown == true } }

    private func start() {
        let sampler = sampler
        changed = NotificationCenter.default.addObserver(forName: .losttySessionsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.queue.async { sampler.panesChanged() } }
        }
        occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.catchUp() }
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in
            let reading = sampler.sample()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.took(reading) } }
        }
        self.timer = timer
        schedule(Self.shownEvery)
        timer.resume()
    }

    private func stop() {
        timer?.cancel()
        timer = nil
        every = 0
        if let changed { NotificationCenter.default.removeObserver(changed) }
        changed = nil
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = nil
        latest = nil
        samples = []
        pins = []
        gpus = []
        heats = []
        reading = nil
        history = []
        jumps = []
        gpuHistory = []
        thermalHistory = []
    }

    private func schedule(_ seconds: TimeInterval) {
        guard seconds != every, let timer else { return }
        every = seconds
        timer.schedule(deadline: .now(), repeating: seconds, leeway: .milliseconds(Int(seconds * 250)))
    }

    private func took(_ next: OrcaMonitorReading?) {
        guard timer != nil else { return }
        // A closed card's panel is gone without a word: the last one gone stops the readings.
        panels = panels.filter { $0.value() != nil }
        if panels.isEmpty {
            stop()
            return
        }
        if MacStrainWatch.shared.lidShut {
            schedule(Self.hiddenEvery)
            return
        }
        let shown = anyShown
        schedule(shown ? Self.shownEvery : Self.hiddenEvery)
        guard let next else { return }
        record(next)
        latest = next
        // The first reading shows even unseen, so a card never opens on "Reading the Mac…" for long.
        if shown || reading == nil { publish(next) }
    }

    /// A card came back on screen: the last reading now, and readings every 3 seconds again.
    private func catchUp() {
        guard timer != nil, anyShown else { return }
        schedule(Self.shownEvery)
        if let latest { publish(latest) }
    }

    private func publish(_ next: OrcaMonitorReading) {
        let named = Dictionary(uniqueKeysWithValues: next.terminals.map { ($0.pane, canvas?.shownNames[$0.pane] ?? "Terminal") })
        if named != names { names = named }
        history = samples
        jumps = pins
        gpuHistory = gpus
        thermalHistory = heats
        reading = next
    }

    private func record(_ next: OrcaMonitorReading) {
        let gb = 1_073_741_824.0
        let cores = Double(max(next.cores, 1))
        let memory = Dictionary(uniqueKeysWithValues: next.terminals.map { ($0.pane, Double($0.memory) / gb) })
        let cpu = Dictionary(uniqueKeysWithValues: next.terminals.map { ($0.pane, $0.cpu / cores) })
        let inWex = memory.values.reduce(0, +)
        let sample = OrcaMonitorSample(
            at: next.at, memory: memory, cpu: cpu,
            outsideMemory: max(0, Double(next.memoryUsed) / gb - inWex),
            outsideCPU: max(0, next.cpu - cpu.values.reduce(0, +)))
        if let last = samples.last { noteJumps(from: last, to: sample, next) }
        let since = next.at.addingTimeInterval(-Self.keep)
        samples = samples.filter { $0.at > since } + [sample]
        pins = pins.filter { $0.at > since }
        gpus = gpus.filter { $0.at > since } + (next.gpu.map { [(next.at, $0)] } ?? [])
        heats = heats.filter { $0.at > since } + [(next.at, next.thermal.rawValue)]
        slots = slots.filter { memory[$0.key] != nil }
        // The biggest few keep their colors; one that joins them takes a free color, or one from a
        // terminal that dropped out of them.
        let top = Set(next.terminals.prefix(Self.palette.count).map(\.pane))
        for terminal in next.terminals.prefix(Self.palette.count) where slots[terminal.pane] == nil {
            let taken = Set(slots.values)
            if let free = Self.palette.indices.first(where: { !taken.contains($0) }) {
                slots[terminal.pane] = free
            } else if let out = slots.first(where: { !top.contains($0.key) }) {
                slots[out.key] = nil
                slots[terminal.pane] = out.value
            }
        }
    }

    /// A terminal that grew half a gigabyte since the last reading: a new pin, or more on its pin from
    /// the last half minute.
    private func noteJumps(from last: OrcaMonitorSample, to sample: OrcaMonitorSample, _ reading: OrcaMonitorReading) {
        for (pane, now) in sample.memory {
            let grew = now - (last.memory[pane] ?? 0)
            guard grew >= 0.5, last.memory[pane] != nil else { continue }
            let process = reading.terminals.first { $0.pane == pane }?.processes.first?.name ?? ""
            if let index = pins.lastIndex(where: { $0.pane == pane && sample.at.timeIntervalSince($0.at) < 30 }) {
                pins[index].grew += grew
            } else {
                jumpCount += 1
                pins.append(.init(id: jumpCount, at: sample.at, pane: pane, grew: grew, process: process))
            }
        }
    }

    /// A terminal's color, the same while it's open: the first free one when it first ranks among the
    /// biggest; gray for the rest.
    func color(of pane: UUID) -> Color {
        if pane == Self.outside { return Self.outsideColor }
        return slots[pane].map { Self.palette[$0] } ?? Self.othersColor
    }

    func name(of pane: UUID) -> String {
        pane == Self.outside ? "Outside Wex" : pane == Self.others ? "Other terminals" : names[pane] ?? "Terminal"
    }

    /// Brings `pane`'s card into view and gives it the keyboard.
    func show(_ pane: UUID) {
        guard let canvas, let card = canvas.cards.first(where: { card in card.surfaceTree.contains { $0.id == pane } }),
              let surface = card.surfaceTree.first(where: { $0.id == pane }) else { return }
        canvas.reveal(card)
        card.focusSurface(surface)
    }
}
#endif
