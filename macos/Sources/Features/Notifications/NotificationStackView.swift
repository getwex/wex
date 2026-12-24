#if os(macOS)
import AppKit
import SwiftUI

/// One stack in the notification column: a canvas zone's notifications,
/// newest first, or one notification on its own.
struct NotificationGroup: Identifiable {
    enum Entry: Identifiable {
        case bubble(LosttyNotification)
        case terminal(TerminalNotice)

        var id: UUID {
            switch self {
            case .bubble(let item): item.id
            case .terminal(let item): item.id
            }
        }

        var zone: UUID? {
            switch self {
            case .bubble(let item): item.zone
            case .terminal(let item): item.zone
            }
        }

        var posted: Date {
            switch self {
            case .bubble(let item): item.posted
            case .terminal(let item): item.posted
            }
        }
    }

    let zone: UUID?
    var entries: [Entry]

    var id: UUID { zone ?? entries[0].id }

    /// A stack for each zone and every other notification on its own, in
    /// the order of their newest.
    static func make(_ bubbles: [LosttyNotification], _ notices: [TerminalNotice]) -> [NotificationGroup] {
        let entries = (bubbles.map(Entry.bubble) + notices.map(Entry.terminal)).sorted { $0.posted > $1.posted }
        var groups: [NotificationGroup] = []
        for entry in entries {
            if let zone = entry.zone, let index = groups.firstIndex(where: { $0.zone == zone }) {
                groups[index].entries.append(entry)
            } else {
                groups.append(NotificationGroup(zone: entry.zone, entries: [entry]))
            }
        }
        return groups
    }
}

/// The top-right column of notifications over the terminal area, in the
/// frontmost window only. A zone's notifications stack: the newest shows,
/// the rest fold behind it until a click opens the stack. The others
/// show on their own.
struct NotificationStackView: View {
    @ObservedObject var center: LosttyNotifications = .shared
    @ObservedObject var notices: TerminalNotices = .shared
    @State private var window: NSWindow?
    @State private var windowHeight: CGFloat = 700
    /// The zones whose stack is open.
    @State private var open: Set<UUID> = []

    var body: some View {
        let groups = NotificationGroup.make(center.items, notices.items)
        VStack(alignment: .trailing, spacing: 8) {
            if isFront {
                ForEach(groups) { stack($0) }
            }
        }
        .padding(.top, 12)
        .padding(.trailing, 12)
        .background(WindowReader { found in
            window = found
            windowHeight = found.contentLayoutRect.height
            if found.isKeyWindow || center.front == nil { center.show(in: ObjectIdentifier(found)) }
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
            if let window, note.object as? NSWindow === window { windowHeight = window.contentLayoutRect.height }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if let window, note.object as? NSWindow === window { center.show(in: ObjectIdentifier(window)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window, note.object as? NSWindow === window { center.windowClosed(ObjectIdentifier(window)) }
        }
        // A stack down to one closes, so the next to come starts folded.
        .onChange(of: groups.map(\.entries.count)) { _, _ in
            open = open.filter { zone in groups.contains { $0.zone == zone && $0.entries.count > 1 } }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: groups.flatMap { $0.entries.map(\.id) })
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: open)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: notices.collapsed)
    }

    private var isFront: Bool { window.map { center.front == ObjectIdentifier($0) } ?? false }

    @ViewBuilder
    private func stack(_ group: NotificationGroup) -> some View {
        if let zone = group.zone, group.entries.count > 1 {
            if open.contains(zone) {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 6) {
                        zoneName(zone)
                        Spacer(minLength: 0)
                        pill("Show Less") { open.remove(zone) }
                        pill("Clear") { clear(group) }
                    }
                    .frame(width: 320)
                    ForEach(group.entries) { entry($0) }
                }
            } else {
                deck(group, zone)
            }
        } else {
            ForEach(group.entries) { entry($0) }
        }
    }

    private var maxListHeight: CGFloat {
        max(140, min(380, windowHeight - 220))
    }

    @ViewBuilder
    private func entry(_ entry: NotificationGroup.Entry) -> some View {
        switch entry {
        case .bubble(let item):
            NotificationBubble(item: item, center: center, maxListHeight: maxListHeight)
                .transition(.asymmetric(
                    insertion: .move(edge: .top).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)))
        case .terminal(let item):
            TerminalNoticeCard(item: item, compact: notices.collapsed.contains(item.id))
                .onTapGesture { notices.open(item) }
                .onHover { notices.setHovering(item.id, $0) }
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    /// The newest, with the folded ones' edges under it (copies of it, so
    /// they take its width and look as it shrinks), and how many.
    private func deck(_ group: NotificationGroup, _ zone: UUID) -> some View {
        let more = group.entries.count - 1
        return VStack(alignment: .trailing, spacing: 4) {
            ZStack(alignment: .top) {
                ForEach([2, 1].filter { $0 <= more }, id: \.self) { depth in
                    let scale = 1 - CGFloat(depth) * 0.05
                    look(group.entries[0])
                        .allowsHitTesting(false)
                        // Only the strip that shows past the one above: the cards
                        // are see-through, and would show its text.
                        .mask(alignment: .bottom) { Rectangle().frame(height: 7 / scale) }
                        .scaleEffect(scale, anchor: .bottom)
                        .offset(y: CGFloat(depth) * 7)
                        .opacity(depth == 1 ? 0.6 : 0.3)
                        .overlay { Color.clear.contentShape(Rectangle()).onTapGesture { open.insert(zone) } }
                        .accessibilityHidden(true)
                }
                entry(group.entries[0])
            }
            .padding(.bottom, CGFloat(min(more, 2)) * 7)
            Button { open.insert(zone) } label: {
                HStack(spacing: 4) {
                    Text("\(more) more from")
                    zoneName(zone)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show \(more) more notifications")
        }
    }

    /// A notification as it looks, for the deck's edges.
    @ViewBuilder
    private func look(_ entry: NotificationGroup.Entry) -> some View {
        switch entry {
        case .bubble(let item): NotificationBubble(item: item, center: center, maxListHeight: maxListHeight)
        case .terminal(let item): TerminalNoticeCard(item: item, compact: notices.collapsed.contains(item.id))
        }
    }

    /// The zone's name in its color, as its caption on the canvas.
    @ViewBuilder
    private func zoneName(_ id: UUID) -> some View {
        if let zone = CanvasController.shared?.model.zone(id) {
            HStack(spacing: 4) {
                Circle().fill(Color(nsColor: zone.color.tint)).frame(width: 7, height: 7)
                Text(zone.name.isEmpty ? "Zone" : zone.name)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
        } else {
            Text("Zone").font(.system(size: 11, weight: .semibold))
        }
    }

    private func clear(_ group: NotificationGroup) {
        for entry in group.entries {
            switch entry {
            case .bubble(let item): center.dismiss(item.id)
            case .terminal(let item): notices.dismiss(item.id)
            }
        }
        if let zone = group.zone { open.remove(zone) }
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glass(in: Capsule())
    }
}

/// An iOS-style banner: icon, title with its age, two lines of detail
/// (all of it on hover) and up to two buttons. Clicking it goes to what
/// it's about; a swipe to the right, or ✕ on hover, dismisses it.
private struct NotificationBubble: View {
    let item: LosttyNotification
    let center: LosttyNotifications
    let maxListHeight: CGFloat
    @State private var hovering = false
    @State private var expanded = false
    @State private var offset: CGFloat = 0
    @State private var scrollMonitor: Any?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let dismissDistance: CGFloat = 80
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(LosttyTheme.textPrimary)
                            .lineLimit(hovering ? nil : 1)
                        Spacer(minLength: 0)
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(LosttyNotification.age(of: item.posted, now: context.date))
                                .font(.system(size: 11))
                                .foregroundStyle(LosttyTheme.textSecondary)
                        }
                    }
                    Text(item.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(LosttyTheme.textSecondary)
                        .lineLimit(hovering ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let title = item.checkTitle {
                        NotificationCheck(title: title, checked: item.checked) { center.toggleCheck(item.id) }
                            .padding(.top, 8)
                    }
                    if item.actionTitle != nil || item.secondaryTitle != nil || !item.changes.isEmpty {
                        HStack(spacing: 6) {
                            if let actionTitle = item.actionTitle, let action = item.action {
                                Button(actionTitle) { action() }
                                    .buttonStyle(NotificationPill(prominent: true))
                            }
                            if let title = item.secondaryTitle, let action = item.secondaryAction {
                                Button(title) { action() }
                                    .buttonStyle(NotificationPill(prominent: false))
                            }
                            if !item.changes.isEmpty {
                                UpdateChangesButton(count: item.changes.count, expanded: expanded, action: toggleChanges)
                            }
                        }
                        .padding(.top, 6)
                    }
                }
            }
            if !item.changes.isEmpty {
                UpdateChangesDrawer(changes: item.changes, maxHeight: maxListHeight, expanded: expanded)
            }
        }
        .padding(12)
        // Fixed width for bubbles with a change list so text and buttons stay still during motion.
        .frame(width: item.changes.isEmpty ? 320 : 368, alignment: .leading)
        .contentShape(shape)
        .onTapGesture { open() }
        .glass(in: shape)
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        // macOS Notification Center's close button: on hover, at the corner.
        .overlay(alignment: .topLeading) {
            if hovering {
                Button { center.dismiss(item.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .glass(in: Circle())
                }
                .buttonStyle(.plain)
                .offset(x: -7, y: -7)
                .help("Dismiss")
                .transition(.opacity)
            }
        }
        .offset(x: offset)
        .opacity(1 - min(Double(offset) / 240, 0.6))
        .gesture(DragGesture(minimumDistance: 6)
            .onChanged { offset = max(0, $0.translation.width) }
            .onEnded { _ in finishSwipe() })
        .onHover { isHovering in
            withAnimation(.easeOut(duration: 0.15)) { hovering = isHovering }
            center.setHovering(item.id, isHovering)
            watchScroll(isHovering)
        }
        .onAppear { center.markShown(item.id) }
        .onDisappear { watchScroll(false) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Dismiss") { center.dismiss(item.id) }
    }

    private func toggleChanges() {
        withAnimation(reduceMotion ? nil : UpdateChangesDrawer.motion) {
            expanded.toggle()
        }
    }

    private func open() {
        guard let open = item.open else { return }
        open()
        if !item.stays { center.dismiss(item.id) }
    }

    /// A two-finger swipe to the right, over the bubble, slides it away.
    private func watchScroll(_ on: Bool) {
        if on, scrollMonitor == nil {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return event }
                if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                    if offset > 0 { finishSwipe() }
                    return event
                }
                // The fingers' direction, whatever the scrolling setting.
                let fingers = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
                guard offset > 0 || (fingers > 0 && abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)) else {
                    return event
                }
                offset = max(0, offset + fingers)
                return nil
            }
        } else if !on, let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
            if offset > 0 { finishSwipe() }
        }
    }

    private func finishSwipe() {
        if offset > Self.dismissDistance {
            center.dismiss(item.id)
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { offset = 0 }
        }
    }

    private var symbol: String {
        if item.style == .failure { return "exclamationmark" }
        return switch item.kind {
        case .hooksMissing: "link"
        case .hooks: "checkmark"
        case .update: "arrow.up"
        case .zoneLeft: "square.dashed"
        case .keptInside: "hand.raised.fill"
        case .enteredZone: "envelope.fill"
        case .keptWorktree: "arrow.triangle.branch"
        case .silentStop: "pause"
        case .testCopies: "trash.fill"
        case .backgroundWords: "text.bubble.fill"
        }
    }

    private var tint: Color {
        switch item.style {
        case .attention: LosttyTheme.warning
        case .success: LosttyTheme.success
        case .failure: LosttyTheme.danger
        case .update: LosttyTheme.accent
        }
    }
}

/// A bubble's button: brighter under the pointer, deeper while pressed.
private struct NotificationPill: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View { Pill(prominent: prominent, configuration: configuration) }

    private struct Pill: View {
        let prominent: Bool
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(prominent ? .white : LosttyTheme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(prominent ? LosttyTheme.accent : LosttyTheme.textPrimary.opacity(hovering ? 0.14 : 0.07)))
                .brightness(configuration.isPressed ? -0.1 : hovering && prominent ? 0.07 : 0)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.09), value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, pressed in if pressed { settingsHaptic() } }
                .settingsPointer($hovering)
        }
    }
}

/// A bubble's checkbox; its words toggle it too.
private struct NotificationCheck: View {
    let title: String
    let checked: Bool
    let toggle: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let box = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        Button {
            settingsHaptic()
            toggle()
        } label: {
            HStack(spacing: 7) {
                box.fill(checked ? LosttyTheme.accent : LosttyTheme.textPrimary.opacity(hovering ? 0.12 : 0.04))
                    .overlay(box.strokeBorder(
                        checked ? .clear : hovering ? LosttyTheme.textPrimary.opacity(0.7) : LosttyTheme.textSecondary, lineWidth: 1.2))
                    .overlay {
                        if checked {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .transition(reduceMotion ? .identity : .scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                    .frame(width: 15, height: 15)
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(hovering || checked ? LosttyTheme.textPrimary : LosttyTheme.textSecondary)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsPress())
        .focused($focused)
        .focusEffectDisabled()
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(LosttyTheme.accent.opacity(focused ? 0.8 : 0), lineWidth: 2)
            .padding(.horizontal, -4)
            .allowsHitTesting(false))
        .settingsPointer($hovering)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.65), value: checked)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(title)
        .accessibilityValue(checked ? "checked" : "unchecked")
    }
}

private extension View {
    /// wex's flat panel: the raised surface inside a hairline, no glass.
    func glass<S: InsettableShape>(in shape: S) -> some View {
        background(shape.fill(LosttyTheme.surfaceRaised))
            .overlay(shape.strokeBorder(LosttyTheme.hairline, lineWidth: 1))
    }
}

/// Hands over the window the view is in, once it has one.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Reader(found: found) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Reader: NSView {
        let found: (NSWindow) -> Void

        init(found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}
#endif
