#if os(macOS)
import AppKit
import SwiftUI

enum OrcaCaptainPalette {
    static let amber = WexTheme.warning
    static let amberBright = Color(losttyHex: 0xEBC064)
    static let amberSoft = WexTheme.warning.opacity(0.12)
    static let amberBorder = WexTheme.warning.opacity(0.30)
    static let amberInk = Color(losttyHex: 0x171105)
    static let amberBorderHover = Color(losttyHex: 0xF4CF7E)
    static let amberPressed = Color(losttyHex: 0xC9922B)
    static let textTertiary = Color(losttyHex: 0x766F7F)
}

/// Crisp diagonal compass needle: stays legible at 14pt in the side menu and scales cleanly on the card.
struct OrcaCaptainCompass: View {
    var size: CGFloat = 16
    var color: Color = OrcaCaptainPalette.amberBright

    var body: some View {
        Canvas { context, dims in
            let s = min(dims.width, dims.height) / 24
            let ring = Path(ellipseIn: CGRect(x: 2.5 * s, y: 2.5 * s, width: 19 * s, height: 19 * s))
            context.stroke(ring, with: .color(color), lineWidth: max(1.25, 1.65 * s))

            var needle = Path()
            needle.move(to: CGPoint(x: 16.8 * s, y: 6.2 * s))
            needle.addLine(to: CGPoint(x: 14.0 * s, y: 14.0 * s))
            needle.addLine(to: CGPoint(x: 7.2 * s, y: 17.8 * s))
            needle.addLine(to: CGPoint(x: 10.0 * s, y: 10.0 * s))
            needle.closeSubpath()
            context.stroke(needle, with: .color(color), style: StrokeStyle(lineWidth: max(1.1, 1.35 * s), lineJoin: .round))

            var north = Path()
            north.move(to: CGPoint(x: 16.8 * s, y: 6.2 * s))
            north.addLine(to: CGPoint(x: 14.0 * s, y: 14.0 * s))
            north.addLine(to: CGPoint(x: 10.0 * s, y: 10.0 * s))
            north.closeSubpath()
            context.fill(north, with: .color(color))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Shared button style for Captain controls: hover tile, press scale, pointer cursor, haptic, focus ring, Reduce Motion.
struct OrcaCaptainButtonStyle: ButtonStyle {
    enum Tone { case primary, secondary, quiet }

    let tone: Tone
    var cornerRadius: CGFloat = 7

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, tone: tone, cornerRadius: cornerRadius)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let tone: Tone
        let cornerRadius: CGFloat
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: tone == .primary ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, tone == .quiet ? 9 : 12)
                .padding(.vertical, 5.5)
                .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(background))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(border, lineWidth: 1))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(enabled ? 1 : 0.42)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onHover { hovered = $0 }
                .backport.pointerStyle(enabled ? .link : .default)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed && enabled {
                        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    }
                }
        }

        private var foreground: Color {
            switch tone {
            case .primary: OrcaCaptainPalette.amberInk
            case .secondary: WexTheme.textPrimary
            case .quiet: hovered ? WexTheme.textPrimary : WexTheme.textSecondary
            }
        }

        private var background: Color {
            switch tone {
            case .primary:
                if configuration.isPressed {
                    OrcaCaptainPalette.amberPressed
                } else if hovered {
                    OrcaCaptainPalette.amberBright
                } else {
                    OrcaCaptainPalette.amber
                }
            case .secondary:
                if configuration.isPressed {
                    WexTheme.rowSelected
                } else if hovered {
                    WexTheme.rowHover
                } else {
                    WexTheme.surfaceRaised.opacity(0.6)
                }
            case .quiet:
                if configuration.isPressed {
                    WexTheme.rowSelected
                } else if hovered {
                    WexTheme.rowHover
                } else {
                    .clear
                }
            }
        }

        private var border: Color {
            switch tone {
            case .primary:
                if hovered {
                    OrcaCaptainPalette.amberBorderHover
                } else {
                    OrcaCaptainPalette.amberBright.opacity(0.75)
                }
            case .secondary:
                hovered ? WexTheme.textPrimary.opacity(0.16) : WexTheme.hairline
            case .quiet:
                hovered ? WexTheme.rowRule : .clear
            }
        }
    }
}

/// Focusable wrapper adding a keyboard focus ring and Return/Space activation without system blue glow.
private struct OrcaCaptainFocusable<Content: View>: View {
    let radius: CGFloat
    let label: String
    let action: () -> Void
    @ViewBuilder let content: (Bool) -> Content
    @FocusState private var focused: Bool
    @State private var keyboard = false

    var body: some View {
        content(focused && keyboard)
            .overlay {
                if focused && keyboard {
                    RoundedRectangle(cornerRadius: radius + 2, style: .continuous)
                        .strokeBorder(OrcaCaptainPalette.amber, lineWidth: 2)
                        .padding(-2)
                }
            }
            .focusable()
            .wexNoFocusEffect()
            .focused($focused)
            .onChange(of: focused) { _, now in
                keyboard = now && NSApp.currentEvent?.type == .keyDown
            }
            .backport.onKeyPress(.return) { _ in action(); return .handled }
            .backport.onKeyPress(.space) { _ in action(); return .handled }
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}

/// Tappable terminal name pill that pans the canvas to that card.
struct OrcaCaptainTerminalChip: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: trigger) {
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .buttonStyle(ChipStyle())
        .modifier(WexKeyFocus(radius: 6, action: trigger))
        .accessibilityLabel("Jump to \(name)")
        .help("Pan canvas to \(name)")
    }

    private func trigger() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        action()
    }

    private struct ChipStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            ChipBody(configuration: configuration)
        }

        private struct ChipBody: View {
            let configuration: Configuration
            @State private var hovered = false
            @Environment(\.accessibilityReduceMotion) private var reduceMotion

            var body: some View {
                HStack(spacing: 4) {
                    configuration.label
                        .foregroundStyle(hovered ? OrcaCaptainPalette.amberBright : WexTheme.textPrimary)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(hovered ? OrcaCaptainPalette.amberBright : OrcaCaptainPalette.textTertiary)
                        .offset(x: hovered && !reduceMotion ? 1 : 0, y: hovered && !reduceMotion ? -1 : 0)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            configuration.isPressed ? WexTheme.rowSelected
                            : hovered ? OrcaCaptainPalette.amberSoft
                            : WexTheme.textPrimary.opacity(0.055)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(hovered ? OrcaCaptainPalette.amberBorder : WexTheme.textPrimary.opacity(0.10), lineWidth: 1)
                )
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
            }
        }
    }
}

/// Custom amber checkbox with hover halo, press feedback, keyboard support, and VoiceOver state.
private struct OrcaCaptainCheckbox: View {
    let checked: Bool
    let label: String
    let toggle: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OrcaCaptainFocusable(radius: 5, label: "\(label), \(checked ? "checked" : "unchecked")", action: trigger) { _ in
            ZStack {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(checked ? OrcaCaptainPalette.amber : WexTheme.terminalBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(
                                checked ? OrcaCaptainPalette.amberBright : hovered ? OrcaCaptainPalette.amber : OrcaCaptainPalette.textTertiary,
                                lineWidth: 1.4
                            )
                    )
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(OrcaCaptainPalette.amberInk)
                        .transition(reduceMotion ? .identity : .scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .frame(width: 16, height: 16)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovered ? OrcaCaptainPalette.amber.opacity(0.18) : .clear)
                    .padding(-3)
            )
            .padding(4)
            .contentShape(Rectangle())
            .padding(-4)
            .onHover { hovered = $0 }
            .backport.pointerStyle(.link)
            .onTapGesture(perform: trigger)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: checked)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        }
    }

    private func trigger() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        toggle()
    }
}

/// Wraps terminal chips neatly onto subsequent lines when a reply references several terminals.
private struct OrcaCaptainFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat?

    /// Each line's views, their sizes and the line's height.
    private func lines(_ subviews: Subviews, width: CGFloat) -> [(items: [(Int, CGSize)], height: CGFloat)] {
        var lines: [(items: [(Int, CGSize)], height: CGFloat)] = [([], 0)]
        var x: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                lines.append(([], 0))
                x = 0
            }
            lines[lines.count - 1].items.append((index, size))
            lines[lines.count - 1].height = max(lines[lines.count - 1].height, size.height)
            x += size.width + spacing
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let found = lines(subviews, width: width)
        let used = found.map { line in line.items.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(line.items.count - 1, 0)) }.max() ?? 0
        let height = found.reduce(0) { $0 + $1.height } + (lineSpacing ?? spacing) * CGFloat(max(found.count - 1, 0))
        return CGSize(width: min(used, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, width: bounds.width) {
            var x = bounds.minX
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + (lineSpacing ?? spacing)
        }
    }
}

/// Captain card top bar: compass badge, title, and "Show terminal" toggle. No status strip.
struct OrcaCaptainHeaderView: View {
    let zone: String?
    let showTerminal: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(OrcaCaptainPalette.amberSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(OrcaCaptainPalette.amberBorder, lineWidth: 1)
                    )
                OrcaCaptainCompass(size: 16)
            }
            .frame(width: 28, height: 28)

            Text("Captain")
                .font(.system(size: 14, weight: .semibold))
                .tracking(-0.14)
                .foregroundStyle(WexTheme.textPrimary)
            if let zone {
                Text("·").font(.system(size: 12)).foregroundStyle(OrcaCaptainPalette.textTertiary)
                Text(zone).font(.system(size: 12)).foregroundStyle(WexTheme.textSecondary).lineLimit(1)
            }

            Spacer(minLength: 8)

            Button(action: showTerminal) {
                Text("Show terminal").font(.system(size: 12))
            }
            .buttonStyle(OrcaCaptainButtonStyle(tone: .quiet))
            .modifier(WexKeyFocus(radius: 7, action: showTerminal))
            .help("Show the raw terminal underneath")
            .accessibilityLabel("Show terminal")
        }
        .padding(.horizontal, 18)
        .frame(height: OrcaCaptainMetrics.header)
        .background(WexTheme.surface)
    }
}

/// The approved mockup's sizes, in one place.
enum OrcaCaptainMetrics {
    static let header: CGFloat = 54
    static let pane = Color(losttyHex: 0x141218)
    static let raised = Color(losttyHex: 0x1F1C25)
    static let inset = Color(losttyHex: 0x0E0C11)
    static let barRule = Color(losttyHex: 0x24202B)
    static let hairline = Color(losttyHex: 0x2C2833)
    static let rowHover = Color(losttyHex: 0x221E28)
    static let ruleStrong = Color(losttyHex: 0xF4F1F6).opacity(0.14)
}

/// Calm quiet empty state before the first conversation turn.
struct OrcaCaptainEmptyView: View {
    /// `asksFirst`: Claude waits on something in the terminal before it starts, such as trusting the folder.
    enum State { case notRunning, asksFirst, ready }

    let state: State
    var zone: String?
    /// How many of the zone's terminals wait on the owner's answer.
    var needYou = 0
    var starting = false
    var start: (() -> Void)?

    private var words: (title: String, detail: String) {
        switch state {
        case .notRunning: ("Captain isn't running yet.", "Start Claude here to talk to Captain.")
        case .asksFirst: ("Captain can't start yet.", "Claude needs an answer in its terminal first.")
        case .ready where needYou > 0:
            (needYou == 1 ? "1 terminal needs your answer." : "\(needYou) terminals need your answer.", "Ask me to catch you up.")
        case .ready: (zone.map { "All quiet in \($0)." } ?? "All quiet.", "I've got an eye on things. Nothing needs you right now.")
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(OrcaCaptainPalette.amberSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(OrcaCaptainPalette.amberBorder, lineWidth: 1)
                    )
                OrcaCaptainCompass(size: 24)
            }
            .frame(width: 48, height: 48)

            Text(words.title)
                .font(.system(size: 17, weight: .semibold))
                .tracking(-0.25)
                .foregroundStyle(WexTheme.textPrimary)

            Text(words.detail)
                .font(.system(size: 13))
                .foregroundStyle(WexTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            if state == .notRunning, let start {
                Button(starting ? "Starting Claude…" : "Start Claude", action: start)
                    .buttonStyle(OrcaCaptainButtonStyle(tone: .primary))
                    .modifier(WexKeyFocus(radius: 7, action: start))
                    .disabled(starting)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Quick suggestion pills docked above Captain's composer when no decision is waiting:
/// three at a time, as the mockup shows, and "More…" opens the rest in place.
struct OrcaCaptainSuggestionsView: View {
    static let all: [(label: String, message: String)] = [
        ("Catch me up", "Catch me up on this zone."),
        ("What's left?", "What's left?"),
        ("Why?", "Why?"),
        ("Who should take this on?", "Who should take this on?"),
        ("Close finished terminals", "Which finished terminals are safe to close?")
    ]

    let quiet: Bool
    let send: (String) -> Void
    @State private var more = false

    private var shown: [(label: String, message: String)] {
        let first = quiet ? ["Catch me up", "Who should take this on?"] : ["What's left?", "Why?"]
        return more ? Self.all : Self.all.filter { first.contains($0.label) }
    }

    var body: some View {
        OrcaCaptainFlow(spacing: 6) {
            ForEach(shown, id: \.label) { item in
                let fire = { more = false; send(item.message) }
                Button(item.label, action: fire)
                    .buttonStyle(OrcaCaptainPillStyle())
                    .modifier(WexKeyFocus(radius: 999, action: fire))
                    .accessibilityLabel(item.label)
            }
            if !more {
                let open = { more = true }
                Button("More…", action: open)
                    .buttonStyle(OrcaCaptainPillStyle())
                    .modifier(WexKeyFocus(radius: 999, action: open))
                    .accessibilityLabel("More suggestions")
            }
        }
    }
}

/// A suggestion pill: card fill and hairline, lighter on hover, smaller pressed, pointer cursor and a tap.
struct OrcaCaptainPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PillBody(configuration: configuration) }

    private struct PillBody: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovered ? WexTheme.textPrimary : WexTheme.textSecondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Capsule().fill(configuration.isPressed ? WexTheme.rowSelected
                    : hovered ? OrcaCaptainMetrics.rowHover : WexTheme.surface))
                .overlay(Capsule().strokeBorder(hovered ? OrcaCaptainMetrics.ruleStrong : OrcaCaptainMetrics.hairline, lineWidth: 1))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .contentShape(Capsule())
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

/// A Captain reply's words, one line each, with the zone's terminal names as tappable chips.
struct OrcaCaptainWords: View {
    let text: String
    let terminals: [String]
    let visit: (String) -> Void

    enum Piece: Hashable { case words(String), chip(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, line in
                let pieces = Self.pieces(String(line), terminals: terminals)
                if !pieces.contains(where: { if case .chip = $0 { true } else { false } }) {
                    Text(OrcaAgentConversation.markdown(String(line)))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    OrcaCaptainFlow(spacing: 0, lineSpacing: 5) {
                        ForEach(Array(Self.tokens(pieces).enumerated()), id: \.offset) { _, piece in
                            switch piece {
                            case .words(let word): Text(OrcaAgentConversation.markdown(word))
                            case .chip(let name):
                                OrcaCaptainTerminalChip(name: name) { visit(name) }.padding(.horizontal, 2)
                            }
                        }
                    }
                }
            }
        }
        .font(.system(size: 14))
        .tracking(-0.08)
        .foregroundStyle(WexTheme.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The line cut at each terminal name, longest names first; quotes around a name go with it.
    static func pieces(_ line: String, terminals: [String]) -> [Piece] {
        let names = terminals.filter { $0.count > 2 }.sorted { $0.count > $1.count }
        guard names.contains(where: { whole($0, in: line[...]) != nil }) else { return [.words(line)] }
        var out: [Piece] = []
        // The line is drawn word by word around its chips, so bold can't span it.
        var rest = Substring(line.replacingOccurrences(of: "**", with: ""))
        while !rest.isEmpty {
            let hit = names.compactMap { name in Self.whole(name, in: rest).map { (name, $0) } }
                .min { $0.1.lowerBound < $1.1.lowerBound }
            guard let (name, range) = hit else { out.append(.words(String(rest))); break }
            var before = rest[..<range.lowerBound]
            var after = rest[range.upperBound...]
            for quote in ["\"", "\u{201C}", "'", "`"] where before.hasSuffix(quote) {
                let close = quote == "\u{201C}" ? "\u{201D}" : quote
                if after.hasPrefix(close) { before = before.dropLast(); after = after.dropFirst() }
            }
            if !before.isEmpty { out.append(.words(String(before))) }
            out.append(.chip(name))
            rest = after
        }
        return out
    }

    /// Where `name` stands as whole words: a terminal called "sharpen" isn't in "sharpened".
    static func whole(_ name: String, in text: Substring) -> Range<Substring.Index>? {
        let word = { (char: Character?) in char.map { $0.isLetter || $0.isNumber } ?? false }
        var from = text.startIndex
        while let range = text.range(of: name, range: from..<text.endIndex) {
            let before = range.lowerBound > text.base.startIndex ? text.base[text.base.index(before: range.lowerBound)] : nil
            let after = range.upperBound < text.endIndex ? text[range.upperBound] : nil
            if !(word(name.first) && word(before)), !(word(name.last) && word(after)) { return range }
            from = text.index(after: range.lowerBound)
        }
        return nil
    }

    /// Words split at spaces, so a line wraps between them as plain text does.
    private static func tokens(_ pieces: [Piece]) -> [Piece] {
        pieces.flatMap { piece -> [Piece] in
            guard case .words(let text) = piece else { return [piece] }
            var words: [Piece] = []
            var current = ""
            for char in text {
                current.append(char)
                if char == " " { words.append(.words(current)); current = "" }
            }
            if !current.isEmpty { words.append(.words(current)) }
            return words
        }
    }
}

/// Speaker header above a Captain reply.
struct OrcaCaptainSpeakerHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            OrcaCaptainCompass(size: 19, color: OrcaCaptainPalette.amber)
            Text("Captain")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(OrcaCaptainPalette.amberBright)
        }
    }
}

/// Renders one `CaptainAttachment` beneath Captain's spoken reply: chips, promise, receipt, decision/rule, and folded sources.
struct OrcaCaptainAttachmentView: View {
    let part: CaptainAttachment
    let pane: UUID
    @ObservedObject var captain: OrcaCaptain
    /// Off under a reply: its words already show the names as chips, and its one fold holds the sources.
    var extras = true
    @State private var selected: Set<Int> = []
    @State private var initializedRows = -1
    @State private var sourcesOpen = false
    @State private var pulse = false
    /// Why the button just pressed did nothing.
    @State private var refusal: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if extras, let terminals = part.terminals, !terminals.isEmpty {
                OrcaCaptainFlow(spacing: 6) {
                    ForEach(Array(terminals.enumerated()), id: \.offset) { _, name in
                        OrcaCaptainTerminalChip(name: name) {
                            captain.visit(name, from: pane)
                        }
                    }
                }
            }

            if let promise = part.promise, !promise.isEmpty {
                promisePin(promise, done: part.result)
            }

            if let receipt = part.receipt, !receipt.isEmpty {
                receiptCard(receipt)
            }

            if let decision = part.decision {
                decisionSection(decision)
            } else if let rule = part.rule, !rule.isEmpty {
                ruleSection(rule)
            } else if let result = part.result, !result.isEmpty, part.promise == nil {
                resolvedBanner(result)
            }

            if let refusal, part.result == nil {
                Text(refusal).font(.system(size: 11.5)).foregroundStyle(OrcaCaptainPalette.amberBright)
            }

            if extras, let sources = part.sources, !sources.isEmpty {
                sourcesFold(sources)
            }
        }
        .onAppear { syncSelection() }
        .onChange(of: part.decision?.rows.count ?? -1) { _, _ in syncSelection() }
    }

    private func syncSelection() {
        let count = part.decision?.rows.count ?? 0
        guard count != initializedRows else { return }
        initializedRows = count
        selected = Set(0..<count)
    }

    // MARK: - Promise Pin

    private func promisePin(_ text: String, done: String?) -> some View {
        let cancelled = done == OrcaCaptain.cancelled
        let ready = done != nil && !cancelled
        let badge = cancelled ? "Cancelled" : ready ? "Ready" : "Watching"
        let cancel = { captain.cancelPromise(part, from: pane) }
        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(ready ? WexTheme.success : cancelled ? OrcaCaptainPalette.textTertiary : OrcaCaptainPalette.amber)
                    .frame(width: 7, height: 7)
                    .opacity(ready || cancelled || reduceMotion ? 1 : (pulse ? 0.35 : 1))
                    .animation(ready || cancelled || reduceMotion ? nil : .easeInOut(duration: 1).repeatForever(autoreverses: true), value: pulse)
                    .onAppear { pulse = true }
                Text(badge)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ready ? Color(losttyHex: 0x7FD49A) : cancelled ? OrcaCaptainPalette.textTertiary : OrcaCaptainPalette.amberBright)
            }
            Text(ready ? (done ?? text) : text)
                .font(.system(size: 12.5))
                .foregroundStyle(ready ? WexTheme.textPrimary : cancelled ? OrcaCaptainPalette.textTertiary : WexTheme.textSecondary)
                .lineLimit(2)
            if done == nil {
                Button("Cancel", action: cancel)
                    .buttonStyle(OrcaCaptainButtonStyle(tone: .secondary, cornerRadius: 6))
                    .controlSize(.small)
                    .modifier(WexKeyFocus(radius: 6, action: cancel))
                    .accessibilityLabel("Cancel this promise")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(ready ? WexTheme.success.opacity(0.08) : WexTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(ready ? WexTheme.success.opacity(0.38) : cancelled ? OrcaCaptainMetrics.hairline : OrcaCaptainPalette.amberBorder, lineWidth: 1)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: done)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(badge): \(done ?? text)")
    }

    // MARK: - Receipt Card

    private func receiptCard(_ rows: [CaptainAttachment.Receipt]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 10) {
                    OrcaCaptainTerminalChip(name: row.terminal) {
                        captain.visit(row.terminal, from: pane)
                    }
                    Spacer(minLength: 8)
                    receiptStatePill(row.state)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                if index < rows.count - 1 {
                    Rectangle().fill(WexTheme.rowRule).frame(height: 1)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WexTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WexTheme.hairline, lineWidth: 1))
        .frame(maxWidth: 480, alignment: .leading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: rows)
    }

    private func receiptStatePill(_ state: String) -> some View {
        let state = state.lowercased() == "none" ? "done" : state
        let lower = state.lowercased()
        let isWait = lower.contains("queued") || lower.contains("sent") || lower.contains("wait") || lower.contains("check") || lower == "needs you"
        let isDone = !isWait && (lower.contains("replied") || lower.contains("started") || lower.contains("clear") || lower.contains("done") || lower.contains("delivered"))
        let failed = lower == "failed"
        let fg: Color = failed ? WexTheme.danger : isDone ? WexTheme.success : isWait ? OrcaCaptainPalette.amberBright : WexTheme.textSecondary
        let bg: Color = failed ? WexTheme.danger.opacity(0.13) : isDone ? WexTheme.success.opacity(0.13) : isWait ? OrcaCaptainPalette.amberSoft : WexTheme.surfaceRaised
        return Text(state)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(bg))
            .lineLimit(1)
    }

    // MARK: - Decision Card (Approve table / Close batch)

    @ViewBuilder
    private func decisionSection(_ decision: CaptainAttachment.Decision) -> some View {
        if let result = part.result, !result.isEmpty {
            resolvedBanner(result)
        } else if captain.pending(pane) == part.id {
            decisionCard(decision)
        } else {
            Text("Waiting for your earlier decision.")
                .font(.system(size: 11.5))
                .foregroundStyle(OrcaCaptainPalette.textTertiary)
        }
    }

    private func decisionCard(_ decision: CaptainAttachment.Decision) -> some View {
        let count = selected.count
        let primaryLabel = decision.kind == .close ? "Close selected" : "Approve selected"
        let declineLabel = decision.kind == .close ? "Keep all open" : "Leave parked"
        return VStack(alignment: .leading, spacing: 12) {
            if decision.kind == .approve {
                VStack(alignment: .leading, spacing: 0) {
                    approveRows(decision.rows)
                    Text("Unchecked requests stay parked while other work keeps moving.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(OrcaCaptainPalette.textTertiary)
                        .padding(.top, 8)
                }
            } else {
                closeRows(decision.rows)
            }

            HStack(spacing: 8) {
                let accept = {
                    guard count > 0 else { return }
                    refusal = captain.resolve(part, selected: selected, accept: true, from: pane)
                }
                let decline = {
                    refusal = captain.resolve(part, selected: [], accept: false, from: pane)
                }
                Button(primaryLabel, action: accept)
                    .buttonStyle(OrcaCaptainButtonStyle(tone: .primary))
                    .modifier(WexKeyFocus(radius: 7, action: accept))
                    .disabled(count == 0)
                    .accessibilityLabel(primaryLabel)

                Button(declineLabel, action: decline)
                    .buttonStyle(OrcaCaptainButtonStyle(tone: .secondary))
                    .modifier(WexKeyFocus(radius: 7, action: decline))
                    .accessibilityLabel(declineLabel)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(WexTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(OrcaCaptainPalette.amberBorder, lineWidth: 1))
        .frame(maxWidth: 540, alignment: .leading)
    }

    private func approveRows(_ rows: [CaptainAttachment.Decision.Row]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Allow").frame(width: 34, alignment: .leading)
                Text("Terminal").frame(width: 210, alignment: .leading)
                Text("Next step").frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(OrcaCaptainPalette.textTertiary)
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
            Rectangle().fill(OrcaCaptainMetrics.hairline).frame(height: 1)

            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 10) {
                    OrcaCaptainCheckbox(checked: selected.contains(index), label: row.detail) {
                        toggleRow(index)
                    }
                    .frame(width: 34, alignment: .leading)

                    OrcaCaptainTerminalChip(name: row.terminal) {
                        captain.visit(row.terminal, from: pane)
                    }
                    .frame(width: 210, alignment: .leading)

                    Text(row.detail)
                        .font(.system(size: 13))
                        .foregroundStyle(WexTheme.textPrimary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 9)
                if index < rows.count - 1 {
                    Rectangle().fill(WexTheme.rowRule).frame(height: 1)
                }
            }
        }
    }

    private func closeRows(_ rows: [CaptainAttachment.Decision.Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .top, spacing: 11) {
                    OrcaCaptainCheckbox(checked: selected.contains(index), label: "Close \(row.terminal)") {
                        toggleRow(index)
                    }
                    .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 3) {
                        OrcaCaptainTerminalChip(name: row.terminal) {
                            captain.visit(row.terminal, from: pane)
                        }
                        if !row.detail.isEmpty {
                            Text(row.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(WexTheme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 9)
                .contentShape(Rectangle())
                .onTapGesture {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    toggleRow(index)
                }
                if index < rows.count - 1 {
                    Rectangle().fill(WexTheme.rowRule).frame(height: 1)
                }
            }
        }
    }

    private func toggleRow(_ index: Int) {
        if selected.contains(index) { selected.remove(index) } else { selected.insert(index) }
    }

    // MARK: - Review and Save Rule

    @ViewBuilder
    private func ruleSection(_ rule: String) -> some View {
        if let result = part.result, !result.isEmpty {
            resolvedBanner(result)
        } else if captain.pending(pane) == part.id {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review and save")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(OrcaCaptainPalette.amberBright)
                    Text(rule)
                        .font(.system(size: 12.5))
                        .foregroundStyle(WexTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(WexTheme.terminalBackground))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(OrcaCaptainPalette.amber).frame(width: 2.5)
                }

                Text("This project only · checked before future work")
                    .font(.system(size: 11))
                    .foregroundStyle(OrcaCaptainPalette.textTertiary)

                HStack(spacing: 8) {
                    let accept = { refusal = captain.resolve(part, selected: [], accept: true, from: pane) }
                    let decline = { refusal = captain.resolve(part, selected: [], accept: false, from: pane) }
                    Button("Save rule", action: accept)
                        .buttonStyle(OrcaCaptainButtonStyle(tone: .primary))
                        .modifier(WexKeyFocus(radius: 7, action: accept))
                        .accessibilityLabel("Save rule")

                    Button("Just this time", action: decline)
                        .buttonStyle(OrcaCaptainButtonStyle(tone: .secondary))
                        .modifier(WexKeyFocus(radius: 7, action: decline))
                        .accessibilityLabel("Just this time")
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WexTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(OrcaCaptainPalette.amberBorder, lineWidth: 1))
            .frame(maxWidth: 520, alignment: .leading)
        } else {
            Text("Waiting for your earlier decision.")
                .font(.system(size: 11.5))
                .foregroundStyle(OrcaCaptainPalette.textTertiary)
        }
    }

    // MARK: - Resolved Receipt & Folded Sources

    private func resolvedBanner(_ text: String) -> some View {
        let ok = OrcaCaptain.succeeded(text)
        let tint = ok ? WexTheme.success : WexTheme.textSecondary
        return HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "info.circle")
                .font(.system(size: 11.5))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(WexTheme.textSecondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tint.opacity(0.25), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ok ? "Done: \(text)" : text)
    }

    private func sourcesFold(_ sources: [String]) -> some View {
        let toggleSources = {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                sourcesOpen.toggle()
            }
        }
        return VStack(alignment: .leading, spacing: 5) {
            Button(action: toggleSources) {
                HStack(spacing: 5) {
                    Text(sourcesOpen ? "Hide sources" : "Show sources")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(sourcesOpen ? 180 : 0))
                }
            }
            .buttonStyle(OrcaCaptainButtonStyle(tone: .quiet, cornerRadius: 6))
            .modifier(WexKeyFocus(radius: 6, action: toggleSources))
            .accessibilityLabel(sourcesOpen ? "Hide sources, expanded" : "Show sources, collapsed")

            if sourcesOpen {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(sources.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11.5))
                            .foregroundStyle(WexTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(WexTheme.surface))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(WexTheme.rowRule, lineWidth: 1))
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
#endif
