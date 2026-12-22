import AppKit
import SwiftUI

extension WexListModel {
    /// Whether the row `key` is lit: a terminal's while a card has the focus, as the artifact's
    /// `.row.on`; a zone's whenever it's selected.
    func isOn(_ key: String) -> Bool {
        switch selection {
        case .pane(let id): model.snapshot.focusedCard != nil && key == "p" + id.uuidString
        case .zone(let id): key == "z" + id.uuidString
        case nil: false
        }
    }

    /// A hairline sits between two rows unless either is hovered, lit or has the keyboard.
    func ruled(_ key: String, after previous: String) -> Bool {
        ![key, previous].contains { hovered == $0 || keyFocused == $0 || isOn($0) }
    }

    func hover(_ key: String, _ inside: Bool) {
        // Rows sliding under a still pointer while the list scrolls aren't hovered: each change
        // redraws every row, many times a second. The next move of the pointer hovers again.
        if Self.scrolling {
            if hovered != nil { hovered = nil }
            return
        }
        if inside { hovered = key } else if hovered == key { hovered = nil }
    }
}

/// Rows one under another, 1pt apart, each told whether its hairline shows.
struct WexRowRun<Row: View>: View {
    @ObservedObject var list: WexListModel
    let keys: [String]
    @ViewBuilder let row: (Int, Bool) -> Row

    var body: some View {
        // Not lazy: rows made only on arrival would be guessed at first, so the list's height, and
        // the scroll bar with it, would change as they load.
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                row(index, index > 0 && list.ruled(key, after: keys[index - 1]))
            }
        }
    }
}

/// A row's look: 28pt (or taller), radius 6, #25212B under the pointer, #35303D lit, a 7% hairline
/// above it, the accent ring when the keyboard is on it. A click or Enter/Space activates it.
/// After a terminal's first ten pages: "14 more pages", which shows the rest, then "Show fewer".
struct WexMorePages: View {
    static let shown = 10
    @ObservedObject var list: WexListModel
    let pane: UUID
    let more: Int
    let open: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(open ? 180 : 0))
                .frame(width: 13)
            Text(open ? "Show fewer" : "\(more) more pages")
                .font(.system(size: 11.5))
            Spacer(minLength: 0)
        }
        .foregroundStyle(list.hovered == key ? WexTheme.textPrimary : WexTheme.textSecondary)
        .modifier(WexRowChrome(list: list, key: key, leading: 29, height: 24,
                               label: open ? "Show fewer pages" : "Show \(more) more pages") {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                if open { list.allPages.remove(pane) } else { list.allPages.insert(pane) }
            }
        })
        .buttonStyle(.plain)
    }

    private var key: String { "m" + pane.uuidString }
}

struct WexRowChrome: ViewModifier {
    @ObservedObject var list: WexListModel
    let key: String
    var rule = false
    var leading: CGFloat = 8
    var height: CGFloat = 28
    let label: String
    let action: () -> Void
    @FocusState private var focused: Bool
    @State private var keyboard = false

    func body(content: Content) -> some View {
        let on = list.isOn(key)
        content
            .padding(.leading, leading)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .circular)
                    .fill(on ? WexTheme.rowSelected : list.hovered == key ? WexTheme.rowHover : .clear))
            .overlay {
                if focused && keyboard {
                    RoundedRectangle(cornerRadius: 6, style: .circular).strokeBorder(WexTheme.accent, lineWidth: 2)
                }
            }
            .overlay(alignment: .top) {
                if rule {
                    Rectangle().fill(WexTheme.rowRule).frame(height: 1).padding(.horizontal, 8).offset(y: -1)
                }
            }
            .contentShape(Rectangle())
            .backport.pointerStyle(.link)
            .onHover { list.hover(key, $0) }
            .onTapGesture(perform: action)
            .focusable()
            .wexNoFocusEffect()
            .focused($focused)
            .onChange(of: focused) { now in
                keyboard = now && NSApp.currentEvent?.type == .keyDown
                if keyboard { list.keyFocused = key } else if list.keyFocused == key { list.keyFocused = nil }
            }
            .backport.onKeyPress(.return) { _ in action(); return .handled }
            .backport.onKeyPress(.space) { _ in action(); return .handled }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
            .id(key)
    }
}

/// A button the keyboard can reach: Tab stops on it, Enter or Space presses it, and while the
/// keyboard is on it the 2pt accent ring sits just outside it (CSS's `outline: 2px solid`), or
/// with no `radius`, `lit` says so instead.
struct WexKeyFocus: ViewModifier {
    var radius: CGFloat?
    var lit: Binding<Bool>?
    let action: () -> Void
    @FocusState private var focused: Bool
    @State private var keyboard = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if let radius, focused && keyboard {
                    // CSS's outline follows the corners, 2pt out; a square box keeps square ones.
                    RoundedRectangle(cornerRadius: radius > 0 ? radius + 2 : 0, style: .circular)
                        .strokeBorder(WexTheme.accent, lineWidth: 2)
                        .padding(-2)
                }
            }
            .focusable()
            .wexNoFocusEffect()
            .focused($focused)
            .onChange(of: focused) { now in
                keyboard = now && NSApp.currentEvent?.type == .keyDown
                lit?.wrappedValue = keyboard
            }
            .backport.onKeyPress(.return) { _ in action(); return .handled }
            .backport.onKeyPress(.space) { _ in action(); return .handled }
    }
}

/// A terminal's row: its mark (or the prompt icon for a shell), its name, and what's at the right;
/// smoke behind its name in its zone's color while it works. Under an agent's name, what it does
/// now, after a tag that says its state.
/// The pages it showed with `wex +visual` sit under it, newest first, shown or hidden by the button
/// at its right.
struct WexPaneRow: View {
    enum Trailing {
        /// Zone mode: "4m" in amber while it waits.
        case age
        /// Status mode: the wait in secondary text.
        case minutes
        case manager
        case none
    }

    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot
    let pane: WexSnapshot.Pane
    var rule = false
    var trailing = Trailing.age
    var showsZone = false
    @ObservedObject private var pages = WexPages.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func key(_ pane: WexSnapshot.Pane) -> String { "p" + pane.id.uuidString }

    /// Ticks so a folded terminal's new page leaves when its half hour is up.
    private static let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    @State private var now = Date()

    /// The name's line: the row's 28pt less the room the line under it takes.
    static let nameLine: CGFloat = 27

    var body: some View {
        let mine = pages.pages(of: pane.id)
        let expanded = list.expanded.contains(pane.id)
        VStack(alignment: .leading, spacing: 0) {
            row(mine, expanded: expanded)
            VStack(alignment: .leading, spacing: 0) {
                if expanded, !mine.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        // Newest first.
                        let ordered = WexPages.ordered(mine)
                        let all = list.allPages.contains(pane.id)
                        ForEach(all ? ordered : Array(ordered.prefix(WexMorePages.shown))) { page in
                            WexPageRow(list: list, page: page)
                        }
                        if ordered.count > WexMorePages.shown {
                            WexMorePages(list: list, pane: pane.id, more: ordered.count - WexMorePages.shown, open: all)
                        }
                    }
                    .padding(.top, 1)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else if !expanded, case let new = WexPages.ordered(mine).filter({ WexPages.isNew($0, now: now) }),
                          !new.isEmpty {
                    // Folded: a new page still shows until it's opened, or for half an hour.
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(new.prefix(WexMorePages.shown)) { page in WexPageRow(list: list, page: page) }
                    }
                    .padding(.top, 1)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .clipped()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mine)
            .onReceive(Self.minute) { now = $0 }
        }
    }

    private func row(_ mine: [WexPages.Page], expanded: Bool) -> some View {
        let zone = snapshot.zone(pane.zone)
        return
        VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
            WexTerminalIcon(status: pane.status, isShell: pane.isShell)
                .offset(y: WexListType.markNudge + (showsZone ? WexListType.statusNudge : 0))
                .help("\(pane.status.title) · \(pane.isShell ? "shell" : "agent")")
            Text(pane.name)
                .font(.system(size: 13))
                .foregroundStyle(WexTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .offset(y: WexListType.rowNudge)
                .orcaSmokeText()
                .frame(maxWidth: .infinity, alignment: .leading)
            trailingView
            // Room for the pages button, which sits over the row as a button of its own.
            if !mine.isEmpty { Color.clear.frame(width: WexPagesToggle.width, height: 1) }
            if showsZone, let zone {
                WexZoneSquare(color: snapshot.color(of: zone), sub: zone.parent != nil, size: 9)
                    .offset(y: WexListType.statusNudge / 2)
                    .help(zone.name)
            }
        }
        .frame(height: Self.nameLine)
        if !pane.isShell { WexNowLine(pane: pane.id, asleep: pane.status == .asleep).padding(.leading, 21) }
        }
        // The smoke fills the whole row, from where its words end.
        .padding(.horizontal, 8)
        .wexRowSmoke(working: pane.status == .working, ink: zone.map { WexTheme.nsZone(snapshot.color(of: $0)) })
        .padding(.horizontal, -8)
        .modifier(WexRowChrome(list: list, key: Self.key(pane), rule: rule, label: pane.name) {
            list.activate(pane: pane.id)
        })
        .contextMenu {
            let done = pages.cleanable(pane.id).count
            if done > 0 {
                Button("Archive \(done) done page\(done == 1 ? "" : "s")") { WexPages.shared.clean(pane.id) }
            }
        }
        .overlay(alignment: .topTrailing) {
            if !mine.isEmpty {
                WexPagesToggle(count: mine.count, expanded: expanded) {
                    if reduceMotion {
                        list.toggleExpand(pane.id)
                    } else {
                        withAnimation(.easeOut(duration: 0.18)) {
                            list.toggleExpand(pane.id)
                        }
                    }
                }
                .frame(height: Self.nameLine)
                .padding(.trailing, showsZone ? 25 : 4)
            }
        }
    }

    @ViewBuilder private var trailingView: some View {
        switch trailing {
        case .age where pane.status == .waiting:
            Text("\(snapshot.waitedMinutes(pane))m").font(.system(size: 11)).foregroundStyle(WexTheme.warning)
        case .minutes where pane.status == .waiting:
            Text("\(snapshot.waitedMinutes(pane))m").font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
                .offset(y: WexListType.statusNudge)
        case .manager:
            WexPill(text: "manager")
        default:
            EmptyView()
        }
    }
}

/// What an agent's terminal does now, as its pin's now line says it: its step while it works,
/// what it asks you, or how it replied. Nothing before its first turn.
struct WexNowLine: View {
    @StateObject private var pin: PanePin
    /// The agent sleeps: the line says so, whatever its last turn said.
    var asleep = false

    init(pane: UUID, asleep: Bool = false) {
        _pin = StateObject(wrappedValue: PanePin(pane))
        self.asleep = asleep
    }

    var body: some View {
        let now = pin.now
        if asleep {
            Text("Asleep")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(WexStatusChip.asleep)
                .padding(.horizontal, 5)
                .frame(height: 15)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(WexTheme.textPrimary.opacity(0.07)))
                .fixedSize()
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Asleep")
                .accessibilityLabel("Now: asleep")
        } else if pin.turn != nil || now.mood != .done {
            let line = Self.short(now)
            HStack(spacing: 6) {
                if now.mood == .working { WexFidget().orcaSmokeText() }
                if let tag = line.tag {
                    Text(tag)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Self.ink(now.mood))
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Self.fill(now.mood)))
                        .fixedSize()
                }
                if let words = line.words {
                    Text(words)
                        .font(.system(size: 11))
                        .foregroundStyle(WexTheme.textSecondary.opacity(now.mood == .done ? 0.7 : 1))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .orcaSmokeText()
                }
            }
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(now.text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Now: \(now.text)")
        }
    }

    /// The line in one to three words, from a few kinds, so it reads at a glance in the side menu:
    /// what it's doing while it works ("Editing WexPages", "Testing"), a tag when it needs you
    /// ("Has a question", "Needs OK", "Error"), "Replied" when it's done. The whole line shows on hover.
    static func short(_ now: TurnNow) -> (tag: String?, words: String?) {
        switch now.mood {
        case .waiting: return (now.text.hasPrefix("Needs your OK") ? "Needs OK" : "Has a question", nil)
        case .failed: return ("Error", nil)
        case .done: return (nil, now.text.hasPrefix("Turn ended") ? "Turn ended" : "Replied")
        case .working: return (nil, doing(now.text))
        }
    }

    /// A working step as one to three words.
    static func doing(_ step: String) -> String {
        // A file's step keeps its file, without the extension: "Editing WexPages".
        for (verb, kind) in [("Edit ", "Editing "), ("Editing ", "Editing "), ("Read ", "Reading "), ("Reading ", "Reading ")]
        where step.hasPrefix(verb) && !step.dropFirst(verb.count).contains(" ") {
            return kind + (String(step.dropFirst(verb.count)) as NSString).deletingPathExtension
        }
        if step.hasPrefix("Search") { return "Searching" }
        if step.hasPrefix("Waiting for") || step.hasPrefix("Agent:") { return "Helpers working" }
        if step == "Thinking" { return "Thinking" }
        let lower = step.lowercased()
        let kinds: [(String, [String])] = [
            ("Testing", ["test"]),
            ("Building", ["build", "compile"]),
            ("Committing", ["commit"]),
            ("Merging", ["merge"]),
            ("Installing", ["install"]),
            ("Checking", ["lint", "check", "verify", "screenshot", "shoot"]),
            ("Reading", ["read ", "look at", "list ", "find ", "show ", "search", "grep"]),
            ("Writing", ["write ", "edit ", "fix ", "rename", "draw "]),
        ]
        for (kind, words) in kinds where words.contains(where: lower.contains) { return kind }
        return "Running a command"
    }

    static func ink(_ mood: TurnNow.Mood) -> Color {
        switch mood {
        case .working: Color(losttyHex: 0xA9B8DE)
        case .waiting: WexTheme.warning
        case .failed: WexTheme.danger
        case .done: WexTheme.textSecondary
        }
    }

    static func fill(_ mood: TurnNow.Mood) -> Color {
        switch mood {
        case .working: Color(losttyHex: 0x2A2F3D)
        case .waiting: WexTheme.warning.opacity(0.16)
        case .failed: WexTheme.danger.opacity(0.16)
        case .done: Color(losttyHex: 0xF4F1F6).opacity(0.07)
        }
    }
}

/// The dots that turn beside a working step's time in the terminal (the turn-view mod's FIDGET),
/// beside a working row's now line.
struct WexFidget: View {
    static let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let tick = Int(context.date.timeIntervalSinceReferenceDate * 10)
            Text(Self.frames[tick % Self.frames.count])
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(WexTheme.textSecondary)
        }
        .frame(width: 9, height: 13)
        .accessibilityHidden(true)
    }
}

extension WexSnapshot {
    /// Whether a zone or its sub-zones hold a terminal: one that doesn't has no group.
    func hasTerminals(_ zone: UUID) -> Bool {
        deep(zone).contains { id in panes.contains { $0.zone == id } }
    }
}

extension View {
    /// The system's focus ring off: the rows draw their own for the keyboard.
    @ViewBuilder func wexNoFocusEffect() -> some View {
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }

    /// A side menu row's smoke: Orca's, on the tab's 46pt rows scaled to fit, under the words
    /// marked with `orcaSmokeText`, clipped to the row's corners.
    func wexRowSmoke(working: Bool, ink: NSColor?) -> some View {
        orcaRowSmoke(working: working, ink: ink, corner: 6)
    }
}

/// A terminal's icon, 13pt: its kind by shape (a shell's prompt, an agent's mark: a dot, a gap,
/// then a ring; asleep, a moon), its status by color.
struct WexTerminalIcon: View {
    let status: WexTheme.Status
    let isShell: Bool

    var body: some View {
        if status == .asleep, !isShell {
            Image(systemName: "moon.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(WexStatusChip.asleep)
                .frame(width: 13, height: 13)
                .transition(.opacity)
        } else {
            mark
        }
    }

    private var mark: some View {
        Canvas { context, _ in
            let color = status.tone
            if isShell {
                var chevron = Path()
                chevron.move(to: CGPoint(x: 2, y: 3))
                chevron.addLine(to: CGPoint(x: 5.5, y: 6.5))
                chevron.addLine(to: CGPoint(x: 2, y: 10))
                var line = Path()
                line.move(to: CGPoint(x: 7, y: 10.5))
                line.addLine(to: CGPoint(x: 11.5, y: 10.5))
                let stroke = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
                context.stroke(chevron, with: .color(color), style: stroke)
                context.stroke(line, with: .color(color), style: stroke)
            } else {
                let ring = Path(ellipseIn: CGRect(x: 6.5 - 5.4, y: 6.5 - 5.4, width: 10.8, height: 10.8))
                context.stroke(ring, with: .color(color), lineWidth: 1.3)
                context.fill(Path(ellipseIn: CGRect(x: 6.5 - 2.6, y: 6.5 - 2.6, width: 5.2, height: 5.2)),
                             with: .color(color))
            }
        }
        .frame(width: 13, height: 13)
    }
}

/// A zone's square: its color, or for a sub-zone its parent's mixed 45% with white.
struct WexZoneSquare: View {
    let color: CanvasZone.Color?
    var sub = false
    var size: CGFloat = 10

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .circular)
            .fill(color.map { sub ? WexTheme.subZoneSquare($0) : WexTheme.zone($0) } ?? WexListColors.noZone)
            .frame(width: size, height: size)
    }
}

/// SwiftUI sets a line of text about a point off where the artifact's CSS line box puts it; these
/// put each back where the artifact draws it (measured on 2x screenshots of both).
enum WexListType {
    static let rowNudge: CGFloat = -1
    static let markNudge: CGFloat = 0.5
    static let headerNudge: CGFloat = 0.5
    static let pillNudge: CGFloat = 1
    /// A Status row's mark and wait sit a point higher than a Zone row's, its square half a point.
    static let statusNudge: CGFloat = -1
}

enum WexListColors {
    /// "No zone"'s color.
    static let noZone = Color(losttyHex: 0x6A6370)
    static let nsNoZone = NSColor(losttyHex: 0x6A6370)
    static let nsSurface = NSColor(losttyHex: 0x17151B)

    /// CSS `color-mix(in srgb, color share, transparent)` over an opaque base, mixed in sRGB as the
    /// page does; SwiftUI's opacity composites in the display's space and lands a few levels off.
    static func over(_ color: NSColor, _ share: CGFloat, _ base: NSColor) -> NSColor {
        WexCanvas.mix(color, share, base)
    }
    static let dashed = Color(losttyHex: 0x4A4452)
    static let brief = Color(losttyHex: 0xCFC8D6)
}

/// A small outlined pill: a ticket key, "manager", a ticket's state.
struct WexPill: View {
    let text: String
    var color = WexTheme.textSecondary
    var border = WexTheme.hairline

    var body: some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(color)
            .lineLimit(1)
            .offset(y: 0.5)
            // CSS's 6px padding sits inside a 1px border; strokeBorder draws within the padding.
            .padding(.horizontal, 7)
            .frame(height: 16.17)
            .background(Capsule(style: .circular).fill(WexTheme.surfaceRaised))
            .overlay(Capsule(style: .circular).strokeBorder(border, lineWidth: 1))
            .fixedSize()
    }
}

/// A zone in zone mode: its header, then its terminals and sub-zones, folded away on a click
/// of the chevron.
struct WexZoneBlock: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot
    /// nil for "No zone".
    let zone: WexSnapshot.Zone?
    @ObservedObject private var captain = OrcaCaptain.shared

    private var foldKey: String { zone?.id.uuidString ?? "none" }

    var body: some View {
        let rawPanes = snapshot.panes(in: zone?.id)
        let captainPane = zone != nil ? rawPanes.first(where: { captain.isCaptain($0.id) }) : nil
        let panes = captainPane.map { cap in rawPanes.filter { $0.id != cap.id } } ?? rawPanes
        let subs = zone.map { snapshot.subZones(of: $0.id) } ?? []
        let all = zone.map { snapshot.deep($0.id).flatMap { snapshot.panes(in: $0) } } ?? rawPanes
        if !all.isEmpty {
            let folded = list.folded.contains(foldKey)
            VStack(alignment: .leading, spacing: 0) {
                WexZoneHeader(list: list, snapshot: snapshot, zone: zone, panes: all, folded: folded) {
                    list.toggleFold(foldKey)
                }
                if !folded {
                    VStack(alignment: .leading, spacing: 0) {
                        if let captainPane {
                            OrcaCaptainMenuRow(list: list, pane: captainPane, needsYou: captain.needsYou(captainPane.id))
                                .padding(.top, 3)
                                .padding(.bottom, panes.isEmpty ? 0 : 3)
                        }
                        WexRowRun(list: list, keys: panes.map(WexPaneRow.key)) { index, rule in
                            WexPaneRow(list: list, snapshot: snapshot, pane: panes[index], rule: rule)
                        }
                        .padding(.top, captainPane == nil && !panes.isEmpty ? 3 : 0)
                        ForEach(list.ordered(subs.filter { snapshot.hasTerminals($0.id) })) { sub in
                            WexZoneBlock(list: list, snapshot: snapshot, zone: sub)
                                .padding(.top, 4)
                        }
                    }
                    .padding(.leading, 18)
                }
            }
            .background {
                if let zone {
                    GeometryReader { geometry in
                        Color.clear.preference(key: WexZoneFrames.self,
                                               value: [zone.id: geometry.frame(in: .named(WexZoneFrames.space))])
                    }
                }
            }
            // The dragged zone rides under the pointer, dimmed, over the others.
            .opacity(dragged ? 0.6 : 1)
            .offset(y: dragged ? (list.zoneDrag.map { $0.y - $0.start } ?? 0) : 0)
            .zIndex(dragged ? 1 : 0)
        }
    }

    private var dragged: Bool { zone != nil && list.zoneDrag?.zone == zone?.id }
}

/// Each zone group's frame in the zone list, for the drop places of a dragged zone.
struct WexZoneFrames: PreferenceKey {
    static let space = "wexZoneList"
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// While a zone is dragged, where it can drop: a soft bar in each gap that breathes, as the
/// bottom bar's drop places do, and the one nearest the pointer lit.
struct WexZoneDropSlots: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot

    var body: some View {
        if let drag = list.zoneDrag {
            let chosen = list.chosenGap(in: snapshot)
            ZStack(alignment: .topLeading) {
                ForEach(list.gaps(for: drag.zone, in: snapshot)) { gap in
                    WexDropSlot(chosen: gap == chosen)
                        .frame(width: gap.width, height: 4)
                        .offset(x: gap.minX, y: gap.y - 2)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct WexDropSlot: View {
    let chosen: Bool
    @State private var high = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(WexTheme.textPrimary)
            .opacity(chosen ? 0.6 : reduceMotion ? 0.2 : high ? 0.3 : 0.06)
            .onAppear {
                guard !reduceMotion else { return }
                // The bottom bar's breathe: .95s each way.
                withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) { high = true }
            }
    }
}

/// A zone group's header: the fold chevron, the square, the name, and its counts (waiting, working
/// with smoke, idle), tinted 15% of the zone's color, 24% under the pointer, where › replaces the
/// counts. A click pans to the zone; a drag moves it among the zones beside it.
struct WexZoneHeader: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot
    let zone: WexSnapshot.Zone?
    let panes: [WexSnapshot.Pane]
    let folded: Bool
    let fold: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool
    @State private var keyboard = false
    @State private var moreFocused = false

    var body: some View {
        let color = zone.map { snapshot.color(of: $0) }
        // The keyboard on the header or its › shows › as the pointer does (the artifact's :focus-within).
        let reveal = hovering || (focused && keyboard) || moreFocused
        let ink = color.map(WexTheme.nsZone) ?? WexListColors.nsNoZone
        let fill = WexListColors.over(ink, hovering ? 0.24 : 0.15, WexListColors.nsSurface)
        let name = zone?.name ?? "No zone"
        HStack(spacing: 7) {
            Button(action: fold) {
                WexChevron()
                    .offset(y: WexListType.headerNudge)
                    .rotationEffect(.degrees(folded ? -90 : 0))
                    .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.15), value: folded)
                    .frame(width: 9, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .backport.pointerStyle(.link)
            .modifier(WexKeyFocus(radius: 0, action: fold))
            .accessibilityLabel("Fold \(name)")
            .padding(.trailing, 2.5)
            WexZoneSquare(color: color, sub: zone?.parent != nil)
                .offset(y: WexListType.headerNudge)
            Text(name)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(WexTheme.textPrimary)
                .lineLimit(1)
                .offset(y: WexListType.headerNudge)
                .frame(maxWidth: .infinity, alignment: .leading)
            // › takes the counts' place under the pointer. Hidden it stays (just) visible to
            // accessibility, which drops a view at opacity 0.
            ZStack(alignment: .trailing) {
                WexCountPills(panes: panes, ink: ink, base: fill)
                    .opacity(reveal && zone != nil ? 0 : 1)
                if let zone {
                    WexMoreButton(name: zone.name, focused: $moreFocused) { list.open(zone: zone.id) }
                        .opacity(reveal ? 1 : 0.001)
                        .allowsHitTesting(reveal)
                }
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .circular).fill(Color(nsColor: fill)))
        .overlay {
            if focused && keyboard {
                RoundedRectangle(cornerRadius: 7, style: .circular).strokeBorder(WexTheme.accent, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .backport.pointerStyle(.link)
        .onHover { hovering = $0 }
        .onTapGesture { if let zone { list.activate(zone: zone.id) } }
        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(WexZoneFrames.space))
            .onChanged { value in
                if let zone { list.dragZone(zone.id, start: value.startLocation.y, at: value.location.y) }
            }
            .onEnded { _ in list.dropZone() })
        // "No zone" has nowhere to go: Tab passes it by.
        .focusable(zone != nil)
        .wexNoFocusEffect()
        .focused($focused)
        .onChange(of: focused) { now in keyboard = now && NSApp.currentEvent?.type == .keyDown }
        .backport.onKeyPress(.return) { _ in
            if let zone { list.activate(zone: zone.id) }
            return .handled
        }
        .backport.onKeyPress(.space) { _ in
            if let zone { list.activate(zone: zone.id) }
            return .handled
        }
        .help(zone.map { "Show \($0.name)" } ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .accessibilityAction(.default) { if let zone { list.activate(zone: zone.id) } }
        .accessibilityAction(named: "Move up") { if let zone { list.nudgeZone(zone.id, by: -1) } }
        .accessibilityAction(named: "Move down") { if let zone { list.nudgeZone(zone.id, by: 1) } }
        .id(zone.map { "g" + $0.id.uuidString } ?? "gnone")
    }
}

/// The fold chevron: a 9pt down arrow, 1.5pt stroke.
struct WexChevron: View {
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 1.5, y: 3))
            path.addLine(to: CGPoint(x: 4.5, y: 6))
            path.addLine(to: CGPoint(x: 7.5, y: 3))
        }
        .stroke(WexTheme.textSecondary, lineWidth: 1.5)
        .frame(width: 9, height: 9)
    }
}

/// ›: opens a zone's page. 22pt, #2C2833 under the pointer.
struct WexMoreButton: View {
    let name: String
    /// The keyboard is on it: it shows, and its ring.
    var focused: Binding<Bool>?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("›")
                .font(.system(size: 15))
                .foregroundStyle(hovering ? WexTheme.textPrimary : WexTheme.textSecondary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5, style: .circular).fill(hovering ? WexTheme.hairline : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .modifier(WexKeyFocus(radius: 5, lit: focused, action: action))
        .onHover { hovering = $0 }
        .help("Open \(name)")
        .accessibilityLabel("Open \(name)")
    }
}

/// A zone's counts: waiting (amber), working (white on the zone's color, smoke inside in the Settings colour), idle.
struct WexCountPills: View {
    let panes: [WexSnapshot.Pane]
    let ink: NSColor
    /// The header's fill under the pills, which their tints mix over.
    let base: NSColor

    var body: some View {
        let waiting = panes.filter { $0.status == .waiting }.count
        let working = panes.filter { $0.status == .working }.count
        HStack(spacing: 4) {
            if waiting > 0 {
                pill("\(waiting)", color: WexTheme.warning, fill: mix(NSColor(losttyHex: 0xE0A23A), 0.18))
                    .help("\(waiting) waiting on you")
            }
            if working > 0 {
                Text("\(working)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(y: WexListType.pillNudge)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .padding(.horizontal, 7)
                    .frame(minWidth: 20, minHeight: 17, maxHeight: 17)
                    .background {
                        GeometryReader { geometry in
                            OrcaSmoke(working: true, size: geometry.size, textRight: nil,
                                      ink: CardAccent.color(zone: ink), virtualHeight: 46, fine: true)
                        }
                    }
                    .background(mix(ink, 0.3))
                    .clipShape(Capsule(style: .circular))
                    .help("\(working) working")
            }
            let idle = panes.count - waiting - working
            if idle > 0 {
                pill("\(idle)", color: WexTheme.textSecondary, fill: mix(NSColor(losttyHex: 0xF4F1F6), 0.07))
                    .help("\(idle) idle")
            }
        }
    }

    private func mix(_ color: NSColor, _ share: CGFloat) -> Color {
        Color(nsColor: WexListColors.over(color, share, base))
    }

    private func pill(_ text: String, color: Color, fill: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .offset(y: WexListType.pillNudge)
            .padding(.horizontal, 7)
            .frame(minWidth: 20, minHeight: 17, maxHeight: 17)
            .background(Capsule(style: .circular).fill(fill))
    }
}
