#if os(macOS)
import AppKit
import LosttyRemote
import SwiftUI

/// What drives a terminal, as wex's card draws it (the artifact's `cardIcon`):
/// Claude's orange spark, Gemini's blue spark, OpenAI's mark for Codex, a
/// prompt for a plain shell.
struct WexAgentIcon: View {
    let agent: TerminalAgent?
    let size: CGFloat

    static let claude = Color(losttyHex: 0xE8946A)
    static let gemini = Color(losttyHex: 0x4C8DF6)

    var body: some View {
        Group {
            switch agent {
            case .claude:
                Canvas { context, box in
                    context.scaleBy(x: box.width / 20, y: box.height / 20)
                    for step in 0..<6 {
                        let blade = Path(roundedRect: CGRect(x: 9.1, y: 1.5, width: 1.8, height: 17), cornerRadius: 0.9)
                            .applying(Self.rotation(degrees: Double(step) * 30, about: CGPoint(x: 10, y: 10)))
                        context.fill(blade, with: .color(Self.claude))
                    }
                }
            case .agy:
                WexSpark().fill(Self.gemini)
            case .codex:
                AgentLogo(agent: .codex, size: size, ink: WexTheme.textPrimary)
            case nil:
                WexPrompt()
                    .stroke(WexTheme.textSecondary, style: StrokeStyle(lineWidth: 1.5 * size * 0.9 / 13, lineCap: .round, lineJoin: .round))
                    .frame(width: size * 0.9, height: size * 0.9)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(agent?.name ?? "Shell")
    }

    private static func rotation(degrees: Double, about center: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: degrees * .pi / 180)
            .translatedBy(x: -center.x, y: -center.y)
    }
}

/// Gemini's four-point spark, in a 13 point box.
struct WexSpark: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(6.5, 1), (7.9, 5.1), (12, 6.5), (7.9, 7.9), (6.5, 12), (5.1, 7.9), (1, 6.5), (5.1, 5.1)]
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * rect.width / 13, y: rect.minY + $0.1 * rect.height / 13) })
        path.closeSubpath()
        return path
    }
}

/// A shell's prompt, `>_`, in a 13 point box.
struct WexPrompt: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 13
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        var path = Path()
        path.move(to: point(2, 3))
        path.addLine(to: point(5.5, 6.5))
        path.addLine(to: point(2, 10))
        path.move(to: point(7, 10.5))
        path.addLine(to: point(11.5, 10.5))
        return path
    }
}

/// A card header's first line (the artifact's `metaLine`): the job, and
/// the key of a ticket working in it. No tier mark and no terminal name:
/// the owner found them no help.
struct WexMetaLine: View {
    let job: String?
    var ticket: String?

    static let ink = Color(losttyHex: 0xA39BA9)

    /// Nothing to say: the title stands alone.
    var isEmpty: Bool { job == nil && ticket == nil }

    var body: some View {
        HStack(spacing: 7) {
            if let job { Text(job) }
            if let ticket {
                Text(ticket)
                    .font(PaneFont.mono(10, .semibold))
                    .padding(.horizontal, 5)
                    .background(WexTheme.textPrimary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(Self.ink)
        .lineLimit(1)
        .frame(height: 15)
    }
}

/// On a card dragged out of its project's zone: it still works in that project's folder. A click makes
/// a new terminal beside it in your home folder.
struct WexOutsideChip: View {
    let project: String
    let startFresh: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            startFresh()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 9.5, weight: .semibold))
                Text(hovered ? "New in ~" : "In \(project)'s folder")
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(WexTheme.warning)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(WexTheme.warning.opacity(hovered ? 0.22 : 0.13)))
            .contentShape(Rectangle())
        }
        .buttonStyle(WexOutsideChipPress())
        .onHover { hovered = $0 }
        .backport.pointerStyle(.link)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .help("Outside every zone, but still working in \(project)'s folder. Click for a new terminal in your home folder.")
        .accessibilityLabel("Still in \(project)'s folder. New terminal in your home folder")
    }
}

private struct WexOutsideChipPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// A card header's second line: the terminal's name.
struct WexTitleLine: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 13.5, weight: .semibold))
            .tracking(-0.1)
            .foregroundStyle(WexTheme.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(height: 18)
    }
}

/// The header's status chip: "Waiting 12m" in amber, or "Asleep".
struct WexStatusChip: View {
    let status: WexTheme.Status
    let waitedMinutes: Int

    static let asleep = Color(losttyHex: 0x8C8496)

    var body: some View {
        switch status {
        case .waiting: chip("Waiting \(waitedMinutes)m", ink: WexTheme.warning, fill: WexTheme.warning.opacity(0.14))
        case .asleep: chip("Asleep", ink: Self.asleep, fill: WexTheme.textPrimary.opacity(0.07))
        case .working, .idle: EmptyView()
        }
    }

    private func chip(_ words: String, ink: Color, fill: Color) -> some View {
        Text(words)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            // CSS's normal line for 11pt: 13 points, so the pill is 19 tall.
            .frame(height: 13)
            .padding(.vertical, 3)
            .padding(.horizontal, 9)
            .background(Capsule().fill(fill))
    }
}

/// The round button that folds a card's helper rows into one row side by
/// side, and back (`.ch .fold`): up while they are stacked, down once folded.
struct WexFoldButton: View {
    /// Folded (or Tab Mode): the arrow points down, to open them again.
    let folded: Bool
    let lit: Bool

    /// The old 7% and 12% white over the header, as solid colors.
    private static let fill = Color(losttyHex: 0x26242A)
    private static let litFill = Color(losttyHex: 0x312F35)

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 2.5, y: 9))
            path.addLine(to: CGPoint(x: 7, y: 4.5))
            path.addLine(to: CGPoint(x: 11.5, y: 9))
        }
        .stroke(lit ? WexTheme.textPrimary : WexTheme.textSecondary,
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        .frame(width: 14, height: 14)
        .rotationEffect(.degrees(folded ? 180 : 0))
        .frame(width: 26, height: 26)
        .background(Circle().fill(lit ? Self.litFill : Self.fill))
        .animation(OrcaLook.quick, value: lit)
        .animation(OrcaLook.quick, value: folded)
        .accessibilityElement()
        .accessibilityLabel(folded ? "Stack the helpers" : "Line up the helpers")
        .accessibilityAddTraits(.isButton)
    }
}
#endif
