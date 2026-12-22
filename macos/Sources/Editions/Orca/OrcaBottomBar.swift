#if os(macOS)
import AppKit
import LosttyRemote
import SwiftUI

/// Orca: a card's bottom bar in the Quiet Precision design, as tall as a
/// tab. Its modules sit in two lanes, one from each edge: the plan's usage
/// ring, the model, Sharpen, and whichever of context, CPU and RAM
/// the owner added. A click on the empty middle edits the bar
/// (`OrcaBarEdit`); the apps button, when the window has apps, stays at
/// the right.
struct OrcaBottomBar: View {
    @ObservedObject var model: ExtensionSidebarModel
    @ObservedObject private var store = OrcaBarStore.shared
    @ObservedObject private var usage = ClaudeUsageRuntime.shared
    @ObservedObject private var sharpens = PaneSharpens.shared
    @ObservedObject private var switches = ClaudeModelQueue.shared
    @ObservedObject private var agentModels = PaneAgentModels.shared
    @ObservedObject private var agentUsage = OrcaAgentUsage.shared
    @ObservedObject private var queue = PaneQueue.shared
    @StateObject private var edit = OrcaBarEdit()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    /// This bar's pane only, as ClaudeUsageBar keeps it.
    @State private var resources: PaneResources?
    /// Each lane's modules, in the lane: wider than it when they scroll.
    @State private var tracks: [OrcaBarGroups.Lane: CGRect] = [:]
    /// The module whose artwork the pointer is on.
    /// The pointer is on the bar.
    @State private var hovered = false
    /// Whether the lanes scroll, held through a drag: switching mid-drag
    /// would rebuild the module being dragged and end its drag.
    @State private var heldCrowded: Bool?
    /// The Sharpen button's panel, and when it last closed.
    @State private var showsSharpen = false
    @State private var sharpenClosed: Date?
    @State private var showsQueue = false
    @State private var queueClosed: Date?

    private typealias Lane = OrcaBarGroups.Lane
    private static let space = "orca-bar"
    private static let gap: CGFloat = 25

    private var pane: UUID? { model.focusedSurfaceID }
    /// Claude's mode, while the Wex view shows: the default too, so a click can move on from it.
    private var shownMode: OrcaAgentMode? {
        guard model.agentViewShows, let mode = model.agentMode else { return nil }
        return mode
    }
    /// wex's surface: the bars' color, a step up from the terminal's.
    private var chrome: NSColor { model.chromeColor ?? model.cardColor ?? .windowBackgroundColor }
    private var hasSession: Bool { pane.map { usage.sessions.contains($0) } ?? false }
    private var watchesResources: Bool { store.groups.installed.contains { $0 == .cpu || $0 == .ram } }

    /// Always there, a plain shell's too: its parts say what isn't running.
    var body: some View {
        // Empty while a new terminal asks where and which agent: nothing
        // runs in it yet.
        if model.newWindowPrompt != nil {
            Color(nsColor: chrome)
                .frame(minWidth: 0, maxWidth: .infinity)
                .frame(height: model.barHeight)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
        } else {
            bar
        }
    }

    private var bar: some View {
        let hasApps = !model.available.isEmpty
        return ZStack {
            if model.showsApps {
                ExtensionAppsRow(model: model, ink: chrome.isLight ? .black : .white)
                    .padding(.trailing, 32)
                    .transition(.opacity)
            }
            HStack(spacing: 0) {
                if model.showsApps {
                    Spacer(minLength: 0)
                } else {
                    lanes(room: width - 24 - (hasApps ? 28 : 0) - (shownMode == nil ? 0 : 110)).transition(.opacity)
                }
                if hasApps { appsButton }
            }
        }
        .padding(.horizontal, 12)
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: model.barHeight)
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(OrcaBarFrames.self) { edit.frames = $0 }
        .onPreferenceChange(OrcaBarLaneFrames.self) { edit.laneFrames = $0 }
        .onPreferenceChange(OrcaBarTracks.self) { tracks = $0 }
        .clipped()
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { width = geometry.size.width }
                .onChange(of: geometry.size.width) { _, now in width = now }
        })
        .background(OrcaBarAnchor(edit: edit))
        // Edited: the shown tab's wash. Under the pointer: the design's
        // fainter one (#FFFFFF03).
        .background(edit.editing ? OrcaLook.active : hovered ? OrcaLook.wash : .clear)
        // A faint line on top, so the bar's edge shows against the
        // terminal's empty space.
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
        .background(Color(nsColor: chrome))
        .animation(OrcaLook.quick, value: edit.editing)
        .animation(OrcaLook.quick, value: hovered)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.15), value: model.showsApps)
        .task(id: watchesResources ? pane : nil) {
            resources = nil
            guard let pane, watchesResources else { return }
            let monitor = PaneResourceMonitor.shared
            monitor.watch(pane)
            defer { monitor.unwatch(pane) }
            for await reading in monitor.$resources.map({ $0[pane] }).removeDuplicates().values {
                resources = reading
            }
        }
        .onChange(of: model.showsApps) { _, shows in
            if shows { edit.end() }
        }
        .onDisappear { edit.end() }
    }

    // MARK: Lanes

    private func lanes(room: CGFloat) -> some View {
        let fit = OrcaBarGroups.widths(
            left: tracks[.left]?.width ?? 0, right: tracks[.right]?.width ?? 0, available: max(0, room))
        let crowded = heldCrowded ?? fit.crowded
        return HStack(spacing: 0) {
            lane(.left, width: fit.left, crowded: crowded)
            // The empty middle: the only place a click edits the bar.
            Color.clear
                .frame(minWidth: 4, maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .background(OrcaBarClick { edit.toggle() })
                .onTapGesture { edit.toggle() }
                .accessibilityElement()
                .accessibilityLabel(edit.editing ? "Stop customizing the bottom bar" : "Customize bottom bar")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { edit.toggle() }
            if let mode = shownMode { OrcaAgentModeTag(mode: mode, cycle: model.cycleAgentMode).padding(.trailing, 8) }
            lane(.right, width: fit.right, crowded: crowded)
        }
        .onChange(of: edit.dragging) { _, dragging in
            heldCrowded = dragging == nil ? nil : fit.crowded
        }
    }

    /// A lane is as wide as its modules, laid out directly, so nothing
    /// shifts as they change. Only when the two lanes would meet does it
    /// take a share of the room and scroll, fading toward the other lane
    /// where modules are hidden and toward its own edge once scrolled
    /// away from it.
    @ViewBuilder private func lane(_ lane: Lane, width: CGFloat, crowded: Bool) -> some View {
        let laneSpace = Self.space + "." + lane.rawValue
        let measured = track(lane)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: OrcaBarTracks.self, value: [lane: geometry.frame(in: .named(laneSpace))])
            })
        Group {
            if crowded {
                let own = tracks[lane] ?? .zero
                let hidden = max(0, own.width - width)
                let scrolled = lane == .left ? -own.minX : own.maxX - width
                ScrollView(.horizontal) { measured }
                    .scrollIndicators(.hidden)
                    .defaultScrollAnchor(lane == .left ? .leading : .trailing)
                    .coordinateSpace(name: laneSpace)
                    .frame(width: width)
                    .mask(OrcaBarFade(
                        leading: lane == .left ? (scrolled > 2 ? 18 : 0) : (hidden - scrolled > 2 ? 22 : 0),
                        trailing: lane == .left ? (hidden - scrolled > 2 ? 22 : 0) : (scrolled > 2 ? 18 : 0)))
            } else {
                measured.coordinateSpace(name: laneSpace)
            }
        }
        .background(GeometryReader { geometry in
            Color.clear.preference(key: OrcaBarLaneFrames.self, value: [lane: geometry.frame(in: .named(Self.space))])
        })
    }

    /// What a lane shows, left to right.
    private struct Slot: Identifiable, Equatable {
        let id: String
        let module: OrcaBarModule?
        /// The module being dragged out of the bar: kept, at no width, so
        /// its drag goes on.
        var collapsed = false
        /// Room before it, and a divider in that room.
        var gap: CGFloat = 0
        var divider = false
    }

    private func slots(_ lane: Lane) -> [Slot] {
        var items = store.groups[lane].map {
            Slot(id: $0.rawValue, module: $0, collapsed: edit.dragging == $0 && edit.fromInstalled)
        }
        if edit.dragging != nil {
            // Each lane offers one place: the chosen one, else its inward end.
            let wanted = edit.target?.lane == lane ? edit.target?.index ?? .max : .max
            var seen = 0, at = items.count
            for (index, item) in items.enumerated() where !item.collapsed {
                if seen == wanted {
                    at = index
                    break
                }
                seen += 1
            }
            items.insert(Slot(id: "target", module: nil), at: at)
        }
        if lane == .right { items.reverse() }
        // A divider only between two modules side by side.
        var before: Bool?
        for index in items.indices where !items[index].collapsed {
            let isModule = items[index].module != nil
            // Beside a drop target: as far as a module is from its divider.
            if let before { items[index].gap = before && isModule ? Self.gap : (Self.gap - 1) / 2 }
            items[index].divider = before == true && isModule
            before = isModule
        }
        return items
    }

    private func track(_ lane: Lane) -> some View {
        let slots = slots(lane)
        return HStack(spacing: 0) {
            ForEach(slots) { slot in
                HStack(spacing: 0) {
                    if slot.gap > 0 {
                        Rectangle()
                            .fill(OrcaLook.text.opacity(slot.divider ? 0.17 : 0))
                            .frame(width: 1, height: 16)
                            .frame(width: slot.gap)
                    }
                    if let module = slot.module {
                        moduleView(module, collapsed: slot.collapsed)
                    } else if let dragging = edit.dragging {
                        OrcaBarTarget(chosen: edit.target?.lane == lane, width: edit.targetWidth(dragging))
                            .background(GeometryReader { geometry in
                                Color.clear.preference(
                                    key: OrcaBarFrames.self,
                                    value: ["target." + lane.rawValue: geometry.frame(in: .named(Self.space))])
                            })
                    }
                }
                .transition(slot.module == nil ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(height: model.barHeight)
        .fixedSize(horizontal: true, vertical: false)
        .animation(reduceMotion ? nil : OrcaLook.slide, value: slots)
    }

    // MARK: Modules

    private func moduleView(_ module: OrcaBarModule, collapsed: Bool) -> some View {
        HStack(spacing: 0) {
            face(module)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { _ in edit.dragChanged(module, installed: true) }
                    .onEnded { _ in edit.dragEnded() },
                isEnabled: edit.editing)
            // A bare red X takes the module out of the bar.
            control(shown: edit.editing, width: 26) {
                OrcaBarCross()
                    .offset(x: 2)
                .frame(width: 26, height: 30)
                .contentShape(Rectangle())
                .background(OrcaBarClick { edit.remove(module) })
                .onTapGesture { edit.remove(module) }
                .accessibilityElement()
                .accessibilityLabel("Remove \(module.name)")
                .accessibilityAddTraits(.isButton)
            }
        }
        .frame(height: 30)
        .background(GeometryReader { geometry in
            Color.clear.preference(key: OrcaBarFrames.self, value: [module.rawValue: geometry.frame(in: .named(Self.space))])
        })
        .frame(width: collapsed ? 0 : nil, alignment: .leading)
        .clipped()
        .opacity(collapsed ? 0 : 1)
    }

    /// The X: a control that slides out from the artwork's right side.
    private func control(shown: Bool, width: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(width: width, height: 30)
            .offset(x: shown ? 0 : -width)
            .frame(width: shown ? width : 0, height: 30, alignment: .leading)
            .clipped()
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .animation(reduceMotion ? nil : OrcaLook.slide, value: shown)
    }

    @ViewBuilder private func face(_ module: OrcaBarModule) -> some View {
        switch module {
        case .usage: usageRing
        case .model: modelAction
        case .wand: wandAction
        case .context:
            let context = pane.flatMap { hasSession ? usage.contexts[$0] : nil }
            metric(.context, OrcaBarArt.context, context.map {
                "\(Self.thousands($0.used)) / \(Self.thousands($0.compactPoint))"
            }, help: "Context used, of where it's expected to compact")
        case .cpu:
            metric(.cpu, OrcaBarArt.cpu, resources.map { ClaudeUsageFormat.percent($0.cpu) }, help: "CPU used by what runs in this pane")
        case .ram:
            metric(.ram, OrcaBarArt.ram, resources.map { Self.memory($0.memory) }, help: "Memory used by what runs in this pane")
        case .queue: queueAction
        }
    }

    /// wex's units: "41k", lowercase.
    static func thousands(_ tokens: Int) -> String {
        ClaudeUsageFormat.thousands(tokens).lowercased()
    }

    /// wex's units: "412 MB" under a gigabyte, then "1.2 GB".
    static func memory(_ bytes: UInt64) -> String {
        let mib = Double(bytes) / 1_048_576
        if mib < 999.5 { return "\(Int(mib.rounded())) MB" }
        return String(format: "%.1f GB", mib / 1024)
    }

    /// An icon and a reading; a dash before there's one.
    private func metric(_ module: OrcaBarModule, _ art: Path, _ value: String?, help: String) -> some View {
        HStack(spacing: 5) {
            OrcaBarArt.stroked(art, width: 1.2 * 15 / 16)
                .frame(width: 15, height: 15)
            Text(value ?? "–")
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(OrcaLook.meta)
        .help(edit.editing ? "" : help)
    }

    // MARK: Usage

    /// Percent of a limit left; nil before any report of it.
    private func left(_ limit: ClaudeUsageReport.Limit?) -> Double? {
        limit.map { max(0, 100 - $0.percent(at: usage.now())) }
    }

    /// The agent whose plan the ring shows: the one running in the pane.
    private var usageAgent: TerminalAgent? {
        guard let pane else { return nil }
        if hasSession { return .claude }
        return agentModels.agents[pane] ?? agentModels.models[pane]?.agent
    }

    /// Each agent's own limits: Claude's from its status line, Codex's and
    /// Gemini's from their own reports (OrcaAgentUsage).
    private var limits: (five: ClaudeUsageReport.Limit?, week: ClaudeUsageReport.Limit?) {
        guard let agent = usageAgent else { return (nil, nil) }
        if agent == .claude { return (usage.fiveHour, usage.sevenDay) }
        let reading = agentUsage.reading(for: agent, model: pane.flatMap { agentModels.models[$0]?.id })
        return (reading?.fiveHour, reading?.sevenDay)
    }

    private var usageRing: some View {
        let limits = limits
        let five = left(limits.five), week = left(limits.week)
        let who = usageAgent?.name
        // The Wex view's 28-point bar takes the mockup's 18-point ring.
        let side: CGFloat = model.agentViewShows ? 18 : 30
        return OrcaUsageRing(five: five, week: week)
            .frame(width: side, height: side)
            .frame(width: 30, height: 30)
            // Each half says its own limit.
            .overlay {
                VStack(spacing: 0) {
                    half(who.map { "\($0) 5-hour" } ?? "5-hour", five, above: true)
                    half(who.map { "\($0) weekly" } ?? "Weekly", week, above: false)
                }
            }
            // Gemini's limits are asked for while its bar shows.
            .task(id: usageAgent == .agy) {
                if usageAgent == .agy { await OrcaAgentUsage.shared.watchGemini() }
            }
            .accessibilityElement()
            .accessibilityLabel("\(who ?? "") usage: \(Self.tip("5-hour", five)), \(Self.tip("Weekly", week))")
    }

    private static func tip(_ title: String, _ left: Double?) -> String {
        left.map { "\(title) · \(Int($0.rounded()))% left" } ?? "\(title) · no reading yet"
    }

    private func half(_ title: String, _ left: Double?, above: Bool) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside, let ring = edit.frames[OrcaBarModule.usage.rawValue] else { return edit.hideTip(owner: title) }
                let face = CGRect(x: ring.minX, y: ring.minY, width: 30, height: ring.height)
                edit.showTip(Self.tip(title, left), owner: title, at: face, above: above)
            }
    }

    // MARK: Model

    /// The pane's agent whose model the bar shows: Claude with a session,
    /// else Codex or Gemini once their hooks named theirs.
    private var agent: TerminalAgent? {
        if hasSession || claudeSeen { return .claude }
        return pane.flatMap { agentModels.models[$0]?.agent }
    }

    /// A Claude that ran on through a Wex restart: there before its status line reports again.
    private var claudeSeen: Bool { pane.flatMap { agentModels.agents[$0] } == .claude }

    private var modelName: String {
        guard let pane else { return "" }
        if hasSession { return usage.models[pane] ?? "" }
        if claudeSeen {
            let id = LastSessionStore.shared.conversation(in: pane)?.model
            return id.map(ClaudeModelSwitch.name(of:)) ?? ""
        }
        _ = agentModels.lists
        return agentModels.models[pane].map(agentModels.name) ?? ""
    }

    /// The model a switch waits to change to.
    private var nextModel: String? { pane.flatMap { switches.queued[$0]?.model.name } }

    private var modelAction: some View {
        let agent = agent
        let name = modelName.isEmpty ? (agent == nil ? "No agent" : "Model") : modelName
        return OrcaBarAction(
            label: name + (nextModel.map { " → " + $0 } ?? ""), showsChevron: true, lit: false,
            enabled: !edit.editing && agent != nil, dimmed: agent == nil, compact: model.agentViewShows
        ) {
            if agent == .agy {
                WexAgentIcon(agent: .agy, size: 16)
            } else if let agent, agent != .claude {
                AgentLogo(agent: agent, size: 16, ink: OrcaLook.meta)
            } else {
                OrcaBarArt.stroked(OrcaBarArt.model, width: 1.25)
                    .foregroundStyle(Color(red: 0xD6 / 255, green: 0x9C / 255, blue: 0x82 / 255))
            }
        } action: {
            openModels()
        }
        .help(edit.editing ? "" : nextModel.map { "Switches to \($0) when \(agent?.name ?? "it") finishes" } ?? "Switch model")
    }

    /// Picks the pane's model (`ClaudeModelQueue`): at once when its agent
    /// is free, else once its turn ends.
    private func openModels() {
        guard let pane, let agent else { return }
        let current = modelName, next = nextModel
        let models = ClaudeModelSwitch.menuModels(for: agent)
        let checked = ClaudeModelSwitch.checked(next ?? current, in: models.map(\.name))
        var items: [OrcaMenu.Item?] = models.map { choice in
            OrcaMenu.Item(title: choice.name, checked: choice.name == checked) {
                switches.pick(choice, in: pane, agent: agent, current: current)
            }
        }
        // The model it runs, checked, though the list doesn't have it (Haiku).
        if checked == nil, !current.isEmpty {
            items.insert(OrcaMenu.Item(title: current, checked: next == nil) { if next != nil { switches.cancel(pane) } }, at: 0)
        }
        if let next {
            items.append(nil)
            items.append(OrcaMenu.Item(title: "Don’t Switch to \(next)", checked: false) { switches.cancel(pane) })
        }
        OrcaMenu.pop(items)
    }

    // MARK: Sharpen

    /// This pane's prompt sharpener (`PaneSharpens`): lit while on, and for
    /// a moment it says what it's doing with your message. Opens its switch
    /// and your latest messages (SharpenPanel).
    /// Queue: the last queue card, in a panel over the bar. The first tap
    /// asks the agent for one; after that only Refresh does.
    private var queueAction: some View {
        let works = agent != nil
        return OrcaBarAction(label: "Queue", showsChevron: false, lit: showsQueue, enabled: !edit.editing && works, dimmed: !works,
                             compact: model.agentViewShows) {
            OrcaBarArt.stroked(OrcaBarArt.queue, width: 1.2 * 15 / 16)
                .overlay(alignment: .topTrailing) {
                    if let pane, queue.needsYou(pane) {
                        Circle().fill(QueueCardText.ink["!"] ?? .orange).frame(width: 5, height: 5).offset(x: 2, y: -1)
                    }
                }
        } action: {
            // The click that closes the panel lands here too: it stays closed.
            guard queueClosed.map({ Date().timeIntervalSince($0) > 0.3 }) ?? true, let pane else { return }
            if queue.cards[pane] == nil, !queue.asking.contains(pane) { queue.ask(pane, agent: agent) }
            showsQueue = true
        }
        .popover(isPresented: $showsQueue, arrowEdge: .top) {
            if let pane { QueuePanel(pane: pane, agent: agent) }
        }
        .onChange(of: showsQueue) { _, shows in if !shows { queueClosed = Date() } }
        .onChange(of: pane) { showsQueue = false }
        .help(edit.editing ? "" : works ? "This terminal's queue. Refresh asks the agent for a new one." : "Shows an agent's queue.")
    }

    private var wandAction: some View {
        let isOn = pane.map(sharpens.isOn) ?? false
        let works = agent == .claude
        let phase = works && isOn ? pane.flatMap { sharpens.phases[$0] } : nil
        let label = switch phase {
        case .reading: "Reading…"
        case .clean: "Sent as is"
        case nil: "Prompt"
        }
        return OrcaBarAction(
            label: label, showsChevron: false, showsCheck: phase == .clean, lit: isOn && works,
            enabled: !edit.editing && works, dimmed: !works, compact: model.agentViewShows
        ) {
            OrcaWandIcon(off: works && !isOn)
        } action: {
            // The click that closes the panel lands here too: it stays closed. A panel still open (the
            // click didn't reach it, as with VoiceOver) closes.
            if showsSharpen {
                showsSharpen = false
            } else if sharpenClosed.map({ Date().timeIntervalSince($0) > 0.3 }) ?? true {
                showsSharpen = true
            }
        }
        .popover(isPresented: $showsSharpen, arrowEdge: .top) {
            if let pane {
                SharpenPanel(pane: pane) { entry in
                    showsSharpen = false
                    sharpens.show(entry, on: pane)
                    model.showsSharpened = true
                }
            }
        }
        .onChange(of: showsSharpen) { _, shows in if !shows { sharpenClosed = Date() } }
        .onChange(of: pane) { showsSharpen = false }
        .help(edit.editing ? "" : !works ? "Sharpens prompts in a Claude terminal."
            : isOn ? "Sharpening this terminal's prompts. Click to send them as typed."
            : "Sharpen this terminal's prompts: a sloppy one is rewritten before Claude reads it.")
        .accessibilityLabel(works && !isOn ? "Sharpen, off" : "Sharpen")
    }

    // MARK: Apps

    /// A 2x2 grid; lit while the bar shows the apps.
    private var appsButton: some View {
        let ink: Color = chrome.isLight ? .black : .white
        return Button { model.toggleApps() } label: {
            Image(systemName: model.showsApps ? "square.grid.2x2.fill" : "square.grid.2x2")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink.opacity(model.showsApps ? 0.9 : 0.5))
                .frame(width: 24, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ink.opacity(model.showsApps ? 0.12 : 0)))
                .frame(width: 28, height: model.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(OrcaBarClick { model.toggleApps() })
        .accessibilityLabel(model.showsApps ? "Hide apps" : "Show apps")
        .help("Apps")
    }
}

/// The model and Sharpen: a 16 point icon, a label in the tabs'
/// small type, brighter under the pointer.
private struct OrcaBarAction<Icon: View>: View {
    let label: String
    let showsChevron: Bool
    var showsCheck = false
    /// On: as bright as under the pointer.
    let lit: Bool
    let enabled: Bool
    let dimmed: Bool
    /// Under the Wex view: the mockup's medium weight, and a tile on hover and press.
    var compact = false
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void
    @State private var hovered = false
    @GestureState private var pressed = false

    var body: some View {
        let bright = lit || (hovered && enabled)
        HStack(spacing: 6) {
            icon().frame(width: 16, height: 16)
            Text(label).font(.system(size: 11.5, weight: compact ? .medium : .semibold)).lineLimit(1)
            if showsCheck {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(PaneTaskLook(light: false).done)
            }
            if showsChevron {
                OrcaGlyph(path: OrcaBarArt.chevron, box: CGRect(x: 0, y: 0, width: 10, height: 10))
                    .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 10, height: 10)
                    .opacity(0.75)
            }
        }
        .foregroundStyle(bright ? OrcaLook.text : OrcaLook.meta)
        .opacity(dimmed ? 0.55 : 1)
        .padding(.horizontal, compact ? 6 : 0)
        .frame(height: compact ? 22 : 28)
        .background {
            if compact, enabled, hovered || pressed {
                RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner, style: .continuous)
                    .fill(pressed ? OrcaAgentLook.press : OrcaAgentLook.hover)
                    .overlay(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner, style: .continuous).strokeBorder(OrcaAgentLook.rule))
            }
        }
        .frame(height: 28)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        // The press tile's drag takes the click from a tap gesture, so it acts on release itself.
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = compact }
            .onEnded { press in
                if compact, enabled, abs(press.translation.width) < 6, abs(press.translation.height) < 6 { action() }
            }, including: compact ? .all : .subviews)
        .background(OrcaBarClick { if enabled { action() } })
        .onTapGesture { if enabled, !compact { action() } }
        .animation(OrcaLook.quick, value: bright)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
    }
}

/// Sharpen's wand; off, struck through with a gap cut around the stroke,
/// so off reads as off and not only as unlit.
private struct OrcaWandIcon: View {
    let off: Bool
    private static let slash = OrcaSVG.path("M2 2l12 12")

    var body: some View {
        ZStack {
            OrcaBarArt.stroked(OrcaBarArt.wand, width: 1.25)
                .mask {
                    Rectangle().overlay {
                        if off {
                            OrcaBarArt.stroked(Self.slash, width: 3.6).blendMode(.destinationOut)
                        }
                    }
                    .compositingGroup()
                }
            if off { OrcaBarArt.stroked(Self.slash, width: 1.25) }
        }
    }
}

/// The plan's limits as two arcs about a small diamond: the upper one
/// what's left of the 5-hour limit, the lower one what's left of the week.
/// An arc with no reading shows its track alone.
struct OrcaUsageRing: View {
    let five: Double?
    let week: Double?

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 32, y: size.height / 32)
            let center = CGPoint(x: 16, y: 16)
            var upper = Path(), lower = Path()
            upper.addArc(center: center, radius: 12, startAngle: .degrees(220), endAngle: .degrees(320), clockwise: false)
            lower.addArc(center: center, radius: 12, startAngle: .degrees(190), endAngle: .degrees(-10), clockwise: true)
            let line = StrokeStyle(lineWidth: 1.8, lineCap: .round)
            let track = Color(red: 0x55 / 255, green: 0x51 / 255, blue: 0x5B / 255)
            let fill = Color(red: 0xCE / 255, green: 0xCC / 255, blue: 0xCF / 255)
            for (arc, left) in [(upper, five), (lower, week)] {
                context.stroke(arc, with: .color(track), style: line)
                if let left, left > 0 {
                    context.stroke(arc.trimmedPath(from: 0, to: min(1, left / 100)), with: .color(fill), style: line)
                }
            }
            let diamond = Path(roundedRect: CGRect(x: 12.25, y: 12.25, width: 7.5, height: 7.5), cornerRadius: 1.5)
                .applying(CGAffineTransform(translationX: -16, y: -16))
                .applying(CGAffineTransform(rotationAngle: .pi / 4))
                .applying(CGAffineTransform(translationX: 16, y: 16))
            context.fill(diamond, with: .color(Color(red: 0x62 / 255, green: 0x60 / 255, blue: 0x64 / 255)))
        }
    }
}

/// Where a dragged module would land: a soft block that breathes until
/// its lane is the one chosen.
private struct OrcaBarTarget: View {
    let chosen: Bool
    let width: CGFloat
    @State private var high = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(OrcaLook.text)
            .opacity(chosen ? 0.23 : reduceMotion ? 0.13 : high ? 0.19 : 0.04)
            .frame(width: width, height: 32)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                // wex: `breathe .95s ease-in-out infinite alternate`, .95s each way.
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) { high = true }
            }
    }
}

/// A lane's mask: clear at an edge where modules are hidden past it.
private struct OrcaBarFade: View {
    let leading: CGFloat
    let trailing: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: leading)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: trailing)
        }
    }
}

private struct OrcaBarFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct OrcaBarLaneFrames: PreferenceKey {
    static let defaultValue: [OrcaBarGroups.Lane: CGRect] = [:]
    static func reduce(value: inout [OrcaBarGroups.Lane: CGRect], nextValue: () -> [OrcaBarGroups.Lane: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct OrcaBarTracks: PreferenceKey {
    static let defaultValue: [OrcaBarGroups.Lane: CGRect] = [:]
    static func reduce(value: inout [OrcaBarGroups.Lane: CGRect], nextValue: () -> [OrcaBarGroups.Lane: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The magnified card bypasses SwiftUI hit testing. Keep a native target
/// behind each control so AppKit converts the click through the live layout.
struct OrcaBarClick: NSViewRepresentable {
    let action: () -> Void
    var pointAction: ((NSPoint) -> Void)?
    var scrollAction: ((CGFloat) -> Void)?
    var hoverAction: ((NSPoint?) -> Void)?

    func makeNSView(context: Context) -> OrcaBarClickView { OrcaBarClickView() }

    func updateNSView(_ view: OrcaBarClickView, context: Context) {
        view.action = action
        view.pointAction = pointAction
        view.scrollAction = scrollAction
        view.hoverAction = hoverAction
    }
}

final class OrcaBarClickView: NSView {
    var action: (() -> Void)?
    var pointAction: ((NSPoint) -> Void)?
    var scrollAction: ((CGFloat) -> Void)?
    var hoverAction: ((NSPoint?) -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverAction != nil, trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hoverAction?(nil) }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hoverAction?(bounds.contains(point) ? point : nil)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard scrollAction != nil, NSApp.currentEvent?.type == .scrollWheel else { return nil }
        return super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let scrollAction else { super.scrollWheel(with: event); return }
        let horizontal = event.scrollingDeltaX
        let vertical = event.scrollingDeltaY
        let delta = abs(horizontal) > abs(vertical) ? horizontal : vertical
        scrollAction(event.hasPreciseScrollingDeltas ? delta : delta * 12)
    }

    /// The button under `point`, by the part of it that shows. `clipped` false
    /// skips the wrappers' bounds: in the new terminal's card a SwiftUI wrapper's
    /// can miss the button it holds, and nothing there is cut off.
    static func find(in view: NSView, at point: NSPoint, clipped: Bool = true) -> OrcaBarClickView? {
        guard !view.isHidden, view.alphaValue > 0 else { return nil }
        let target = view as? OrcaBarClickView
        if clipped || target != nil, !view.bounds.contains(point) { return nil }
        if let target { return target }
        for child in view.subviews.reversed() {
            if let found = find(in: child, at: child.convert(point, from: view), clipped: clipped) { return found }
        }
        return nil
    }

    /// A press it takes, until just after it ends: zoomed out, SwiftUI
    /// also takes it at the wrong spot, and its buttons skip it then.
    static private(set) var pressing = false

    override func mouseDown(with event: NSEvent) { Self.pressing = true }

    override func mouseUp(with event: NSEvent) {
        DispatchQueue.main.async { Self.pressing = false }
        let point = convert(event.locationInWindow, from: nil)
        if visibleRect.contains(point) {
            if let pointAction { pointAction(point) } else { action?() }
        }
    }
}

#endif
