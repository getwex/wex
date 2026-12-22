#if os(macOS)
import AppKit
import SwiftUI

/// The usage popover's split of a limit's used percentage by what it went
/// to: the agents' own work, then each kind of call Wex makes itself. A bar
/// of the parts and a row each: points of the limit, then share of the used.
struct UsageSplit: View {
    let breakdown: UsageBreakdown

    struct Part: Identifiable, Equatable {
        let id: String
        let name: String
        let points: Double
        let color: Color
    }

    /// Wex's kinds of calls in a fixed order, so each keeps its color whatever
    /// else shows.
    static let order: [LosttyRunSource] = [.sharpen, .recapTitle, .taskSummary, .wexAsk, .observer, .branchSummary, .installCards]

    static func parts(_ breakdown: UsageBreakdown) -> [Part] {
        var parts = [Part(id: "agents", name: "Agents working", points: breakdown.claudeCode, color: slot(0))]
        for (index, source) in order.enumerated() {
            let name = OrcaUsage.name(source)
            parts.append(Part(id: source.rawValue, name: name.prefix(1).uppercased() + name.dropFirst(),
                              points: breakdown.losttyBySource[source] ?? 0, color: slot(index + 1)))
        }
        return parts.filter { $0.points > 0 }
    }

    /// The chart palette's categorical slots, its dark steps on a dark popover.
    static func slot(_ index: Int) -> Color {
        let steps: [(light: UInt32, dark: UInt32)] = [
            (0x257DE0, 0x338CED), (0xF47230, 0xE76624), (0x00B894, 0x00A888), (0xF2A600, 0xD28E05),
            (0xEE7FAC, 0xE24D8B), (0x008A17, 0x0AAC23), (0x6A4CE2, 0x9887EF), (0xAF3A63, 0xE57297),
        ]
        let step = steps[index % steps.count]
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = dark ? step.dark : step.light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// "38%", or "<1%" for a part under half a point.
    static func percent(_ value: Double) -> String {
        value > 0 && value < 0.5 ? "<1%" : "\(Int(value.rounded()))%"
    }

    var body: some View {
        let parts = Self.parts(breakdown)
        let total = parts.reduce(0) { $0 + $1.points }
        VStack(alignment: .leading, spacing: 4) {
            Text("The \(Self.percent(total)) used went to:")
                .foregroundStyle(.secondary)
            GeometryReader { geometry in
                let room = geometry.size.width - 2 * CGFloat(max(parts.count - 1, 0))
                HStack(spacing: 2) {
                    ForEach(parts) { part in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(part.color)
                            .frame(width: max(2, room * part.points / total))
                            .help("\(part.name) · \(Self.percent(part.points)) of the limit")
                    }
                }
            }
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(.vertical, 2)
            .accessibilityHidden(true)
            ForEach(parts) { part in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 8, height: 8)
                    Text(part.name)
                    Spacer(minLength: 8)
                    Text(Self.percent(part.points)).monospacedDigit()
                    Text(Self.percent(100 * part.points / total)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(part.name): \(Self.percent(part.points)) of the limit")
            }
        }
        .font(ClaudeUsageFont.font(size: 10.5))
        .padding(.top, 6)
    }
}
#endif
