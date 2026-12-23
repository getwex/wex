#if os(macOS)
import AppKit
import SwiftUI

/// What the Wex view's top bar says Claude is doing.
enum OrcaAgentStatus: Equatable {
    case ready, working, needsYou, done, failed, stopped, quit

    var word: String {
        switch self {
        case .ready: "Ready"
        case .working: "Working"
        case .needsYou: "Needs you"
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        case .quit: "Not running"
        }
    }

    var dot: Color {
        switch self {
        case .working: OrcaAgentLook.orange
        case .needsYou: OrcaAgentLook.amber
        case .done: OrcaAgentLook.green
        case .failed: OrcaAgentLook.red
        case .ready, .stopped, .quit: OrcaAgentLook.faint
        }
    }

    var ink: Color {
        switch self {
        case .working: OrcaAgentLook.muted
        case .needsYou: OrcaAgentLook.amber
        default: OrcaAgentLook.faint
        }
    }
}

/// The right end of the card's header while the Wex view is on: Claude's status, the button that switches
/// to the terminal and back, and ··· for the card menu. It stays there while the terminal shows.
struct OrcaAgentHeaderBar: View {
    static let width: CGFloat = 196

    @ObservedObject var model: OrcaAgentFeed
    @ObservedObject var runtime = ClaudeRuntime.shared
    @ObservedObject var views = OrcaAgentViews.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let status = model.status
        let terminal = views.terminal.contains(model.card)
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Circle().fill(status.dot).frame(width: 6, height: 6)
                Text(status.word).font(.system(size: 12, weight: .medium)).foregroundStyle(status.ink)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: status)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Claude: \(status.word)")
            Rectangle().fill(OrcaAgentLook.rule).frame(width: 1, height: 15)
            HStack(spacing: 2) {
                OrcaAgentToolButton(active: terminal, help: terminal ? "Show conversation" : "Show terminal",
                                    label: terminal ? "Show conversation" : "Show terminal") {
                    if terminal { model.showView() } else { model.showTerminal() }
                } mark: {
                    OrcaAgentTerminalMark()
                }
                OrcaAgentToolButton(active: false, help: "Card menu", label: "Card menu") {
                    model.openCardMenu()
                } mark: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                }
            }
        }
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}

/// The terminal button's mark: a window with a prompt in it, 16 points, one 1.5 stroke.
private struct OrcaAgentTerminalMark: View {
    var body: some View {
        Canvas { context, size in
            let unit = size.width / 24
            let frame = Path(roundedRect: CGRect(x: 2 * unit, y: 4 * unit, width: 20 * unit, height: 16 * unit), cornerRadius: 3 * unit)
            var prompt = Path()
            prompt.move(to: CGPoint(x: 6 * unit, y: 9 * unit))
            prompt.addLine(to: CGPoint(x: 9 * unit, y: 12 * unit))
            prompt.addLine(to: CGPoint(x: 6 * unit, y: 15 * unit))
            prompt.move(to: CGPoint(x: 12 * unit, y: 15 * unit))
            prompt.addLine(to: CGPoint(x: 17 * unit, y: 15 * unit))
            let style = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            context.stroke(frame, with: .foreground, style: style)
            context.stroke(prompt, with: .foreground, style: style)
        }
        .frame(width: 16, height: 16)
    }
}

/// A 32-point header button: a soft tile and a brighter mark under the pointer, a deeper tile pressed.
struct OrcaAgentToolButton<Mark: View>: View {
    let active: Bool
    let help: String
    let label: String
    let action: () -> Void
    @ViewBuilder let mark: Mark
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: act) {
            mark.frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(Face(lit: hovered || active, still: reduceMotion))
        .onHover { hovered = $0 }
        .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner, action: act))
        .help(help)
        .accessibilityLabel(label)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: active)
    }

    private func act() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        action()
    }

    private struct Face: ButtonStyle {
        let lit: Bool
        let still: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(lit || configuration.isPressed ? OrcaAgentLook.text : OrcaAgentLook.faint)
                .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner, style: .continuous)
                    .fill(configuration.isPressed ? OrcaAgentLook.press : lit ? OrcaAgentLook.hover : Color.clear))
                .scaleEffect(configuration.isPressed && !still ? 0.92 : 1)
                .backport.pointerStyle(.link)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: lit)
        }
    }
}

/// A new card: Claude's mark, the question, the folder, and three things to start with.
struct OrcaAgentStart: View {
    static let starters: [(icon: String, text: String)] = [
        ("arrow.triangle.branch", "Summarize recent changes"),
        ("flask", "Run the changed tests"),
        ("clock.arrow.circlepath", "Review the current diff"),
    ]

    @ObservedObject var model: OrcaAgentFeed

    private var folder: String? {
        guard let pwd = model.pane?.pwd else { return nil }
        let url = URL(fileURLWithPath: pwd)
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty || parent == "/" ? url.lastPathComponent : parent + " / " + url.lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OrcaAgentSpark().frame(width: 31, height: 31)
            Text("What should we work on?").font(.system(size: 20, weight: .semibold)).foregroundStyle(OrcaAgentLook.text)
                .padding(.top, OrcaAgentLook.gap).padding(.bottom, OrcaAgentLook.halfGap)
            if let folder {
                HStack(spacing: 10) {
                    Image(systemName: "folder").font(.system(size: 12)).frame(width: OrcaAgentLook.iconColumn)
                    Text(folder).font(OrcaAgentLook.mono)
                }
                .foregroundStyle(OrcaAgentLook.faint)
                .frame(height: OrcaAgentLook.line)
            }
            VStack(spacing: 0) {
                ForEach(Array(Self.starters.enumerated()), id: \.offset) { index, starter in
                    if index > 0 { Rectangle().fill(OrcaAgentLook.rule).frame(height: 1) }
                    Starter(icon: starter.icon, text: starter.text) { model.send(starter.text) }
                }
            }
            .padding(.top, 18)
        }
        .frame(maxWidth: 432, alignment: .leading)
        .padding(.horizontal, OrcaAgentLook.textInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct Starter: View {
        let icon: String
        let text: String
        let action: () -> Void
        @State private var hovered = false

        var body: some View {
            Button(action: act) {
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 12)).foregroundStyle(OrcaAgentLook.faint).frame(width: OrcaAgentLook.iconColumn)
                    Text(text).font(OrcaAgentLook.mono).foregroundStyle(OrcaAgentLook.text)
                    Spacer(minLength: 8)
                    Image(systemName: "return").font(.system(size: 12))
                        .foregroundStyle(hovered ? OrcaAgentLook.orange : OrcaAgentLook.faint)
                        .offset(x: hovered ? 1 : 0, y: hovered ? -1 : 0)
                }
                .padding(.trailing, OrcaAgentLook.halfGap).frame(height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(OrcaAgentHoverStyle())
            .onHover { hovered = $0 }
            .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner, action: act))
            .accessibilityLabel("Ask Claude: \(text)")
            .animation(.easeOut(duration: 0.15), value: hovered)
        }

        private func act() {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            action()
        }
    }
}

/// Claude's mark: twelve rays of uneven length.
struct OrcaAgentSpark: View {
    static let rays: [CGFloat] = [1.8, 2.8, 1.4, 2.2, 1.8, 2.6, 1.7, 2.7, 1.6, 2.3, 1.8, 2.5]

    var body: some View {
        Canvas { context, size in
            let unit = size.width / 24
            var path = Path()
            for (index, end) in Self.rays.enumerated() {
                let angle = Double(index) * .pi / 6
                let length = (12 - end) * unit
                path.move(to: CGPoint(x: 12 * unit, y: 12 * unit))
                path.addLine(to: CGPoint(x: 12 * unit + length * sin(angle), y: 12 * unit - length * cos(angle)))
            }
            context.stroke(path, with: .color(OrcaAgentLook.orange), style: StrokeStyle(lineWidth: 2.6 * unit, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

/// The Wex view's items in the card menu: copy Claude's last reply, compact or clear its conversation.
enum OrcaAgentCardMenu {
    @MainActor
    static func add(to menu: NSMenu, card: CardController) {
        guard OrcaAgentViews.shared.on.contains(card.id), let feed = card.canvas?.views[card.id]?.agentView?.model else { return }
        menu.addItem(.separator())
        menu.addItem(OrcaAgentMenuItem(title: "Copy Last Reply", enabled: feed.paneID != nil) {
            guard let reply = feed.freshLastReply() else { return NSSound.beep() }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(reply, forType: .string)
        })
        let idle = feed.takesCommands
        menu.addItem(OrcaAgentMenuItem(title: "Compact Conversation", enabled: idle) { if feed.takesCommands { feed.send("/compact") } })
        menu.addItem(OrcaAgentMenuItem(title: "Clear Conversation", enabled: idle) { if feed.takesCommands { feed.send("/clear") } })
    }
}

/// A menu item that runs a closure.
final class OrcaAgentMenuItem: NSMenuItem, NSMenuItemValidation {
    private let run: () -> Void
    private let allowed: Bool

    init(title: String, enabled: Bool = true, run: @escaping () -> Void) {
        self.run = run
        self.allowed = enabled
        super.init(title: title, action: #selector(chosen), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { allowed }

    @objc private func chosen() {
        run()
    }
}
/// Claude's mode in the card's bar while the Wex view shows, "Ask first" for the default: plan quiet,
/// bypass red. A click moves to the next mode, as Shift-Tab does.
struct OrcaAgentModeTag: View {
    let mode: OrcaAgentMode
    let cycle: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func words(_ mode: OrcaAgentMode) -> String {
        switch mode {
        case .plan: "⏸ plan mode"
        case .acceptEdits: "⏵⏵ accept edits"
        case .auto: "⏵⏵ auto mode"
        case .bypass: "⏵⏵ bypass"
        case .normal: "Ask first"
        }
    }

    var body: some View {
        Button(action: act) {
            Text(Self.words(mode)).font(OrcaAgentLook.small)
                .foregroundStyle(mode == .bypass ? OrcaAgentLook.red : hovered ? OrcaAgentLook.text : OrcaAgentLook.muted)
                .padding(.horizontal, 7).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner).fill(hovered ? OrcaAgentLook.hover : .clear))
                .overlay(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner).strokeBorder(hovered ? OrcaAgentLook.rule : .clear))
                .contentShape(Rectangle())
                .id(mode)
                .transition(.opacity)
                // A magnified card sends bar clicks only to native targets.
                .background(OrcaBarClick { act() })
        }
        .buttonStyle(OrcaAgentRoundStyle())
        .onHover { hovered = $0 }
        .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner, action: act))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: mode)
        .fixedSize()
        .help("Mode · shift+tab")
        .accessibilityLabel("Claude's mode: \(Self.words(mode).trimmingCharacters(in: CharacterSet(charactersIn: "⏵⏸ "))). Change it")
    }

    private func act() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        cycle()
    }
}
#endif
