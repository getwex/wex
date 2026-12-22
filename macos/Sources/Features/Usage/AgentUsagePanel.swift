#if os(macOS)
import SwiftUI

/// The usage panel, for all three agents: a strip of Claude, Codex and Gemini, each with its week's
/// share used and two thin bars (5 hours, the week), then the chosen agent's limits in full. Claude's
/// adds where its week went and its per-model limits. A limit turns amber at 75% and red at 90%.
struct AgentUsagePanel: View {
    enum Agent: String, CaseIterable, Identifiable {
        case claude = "Claude", codex = "Codex", gemini = "Gemini"
        var id: String { rawValue }

        var source: String {
            switch self {
            case .claude: "Claude Code"
            case .codex: "Codex CLI"
            case .gemini: "Antigravity CLI"
            }
        }
    }

    @ObservedObject var usage: ClaudeUsageRuntime
    @ObservedObject var breakdown: UsageBreakdownRuntime = .shared
    @ObservedObject var modelLimits: ClaudeModelLimits = .shared
    @ObservedObject var limits: AgentLimits = .shared
    @State private var chosen: Agent?

    static let width: CGFloat = 344
    private static let surface = Color(losttyHex: 0x17151B)
    private static let raised = Color(losttyHex: 0x211E26)
    private static let hairline = Color(losttyHex: 0x2C2833)
    private static let text = Color(losttyHex: 0xF4F1F6)
    private static let quiet = Color(losttyHex: 0xA39CAA)
    private static let faint = Color(losttyHex: 0x6F6878)
    private static let track = Color(losttyHex: 0x2A2630)
    private static let hourInk = Color(losttyHex: 0x3FB27F)
    private static let weekInk = Color(losttyHex: 0xE5199C)

    /// An agent's 5-hour and weekly limits.
    func pair(_ agent: Agent) -> AgentLimits.Pair? {
        switch agent {
        case .claude:
            let now = usage.now()
            let hours = usage.fiveHour.map { AgentLimits.Window(percent: $0.percent(at: now), resetsAt: $0.resetsAt) }
            let week = usage.sevenDay.map { AgentLimits.Window(percent: $0.percent(at: now), resetsAt: $0.resetsAt) }
            return hours == nil && week == nil ? nil : AgentLimits.Pair(fiveHour: hours, week: week)
        case .codex: return limits.codex
        case .gemini: return limits.gemini
        }
    }

    /// The highest share used of an agent's limits.
    private func top(_ agent: Agent) -> Double {
        max(pair(agent)?.fiveHour?.percent ?? 0, pair(agent)?.week?.percent ?? 0)
    }

    static func ink(_ percent: Double, normal: Color) -> Color {
        percent >= 90 ? Color(losttyHex: 0xE5484D) : percent >= 75 ? Color(losttyHex: 0xE0A23A) : normal
    }

    /// The agent shown in full: the one picked, else the one nearest a limit, else Claude.
    private var shown: Agent {
        chosen ?? Agent.allCases.filter { top($0) >= 75 }.max { top($0) < top($1) } ?? .claude
    }

    var body: some View {
        let near = Agent.allCases.filter { top($0) >= 90 }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Agent Usage").font(.system(size: 13, weight: .semibold))
                Spacer()
                Circle().fill(near > 0 ? Color(losttyHex: 0xE5484D) : Self.hourInk).frame(width: 6, height: 6)
                Text(near > 0 ? "\(near) near limit" : "Live").font(.system(size: 11)).foregroundStyle(Self.quiet)
            }
            .padding(.bottom, 10)
            HStack(spacing: 6) {
                ForEach(Agent.allCases) { agent in tile(agent) }
            }
            .padding(.bottom, 12)
            Rectangle().fill(Self.hairline).frame(height: 1).padding(.horizontal, -14)
            lens(shown).padding(.top, 12)
            Rectangle().fill(Self.hairline).frame(height: 1).padding(.horizontal, -14).padding(.top, 12)
            HStack {
                Text(shown.source)
                Spacer()
                if shown == .codex { Text("~/.codex/sessions").font(.system(size: 10, design: .monospaced)) }
                if shown == .gemini { Text("agy usage").font(.system(size: 10, design: .monospaced)) }
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Self.faint)
            .padding(.top, 8)
        }
        .foregroundStyle(Self.text)
        .padding(14)
        .frame(width: Self.width)
        .background(Self.surface)
        .onAppear {
            breakdown.refresh()
            modelLimits.refresh()
            limits.refresh()
        }
    }

    private func tile(_ agent: Agent) -> some View {
        let pair = pair(agent)
        let week = pair?.week?.percent
        let picked = agent == shown
        return Button { chosen = agent } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(agent.rawValue).font(.system(size: 12, weight: .medium))
                    Spacer()
                    Circle().fill(pair == nil ? Self.faint : Self.ink(top(agent), normal: Self.hourInk)).frame(width: 6, height: 6)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(week.map(ClaudeUsageFormat.percent) ?? "—")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(week.map { Self.ink($0, normal: Self.text) } ?? Self.quiet)
                        .monospacedDigit()
                    Spacer()
                    Text("7d").font(.system(size: 10)).foregroundStyle(Self.faint)
                }
                bar(pair?.fiveHour?.percent ?? 0, Self.hourInk, height: 3)
                bar(week ?? 0, Self.weekInk, height: 3)
            }
            .padding(9)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(picked ? Self.raised.opacity(1) : Self.raised.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(picked ? Color(losttyHex: 0x4A4354) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(agent.rawValue): \(week.map(ClaudeUsageFormat.percent) ?? "no reading") of the week")
    }

    @ViewBuilder private func lens(_ agent: Agent) -> some View {
        let pair = pair(agent)
        let now = usage.now()
        VStack(alignment: .leading, spacing: 10) {
            if let pair {
                if let hours = pair.fiveHour, hours.percent >= 90 {
                    HStack {
                        Circle().fill(Color(losttyHex: 0xE5484D)).frame(width: 6, height: 6)
                        Text("\(agent.rawValue) 5-hour cap nearly full").font(.system(size: 12, weight: .medium))
                        Spacer()
                        if let reset = hours.resetsAt { Text(Self.short(reset, now: now)).font(.system(size: 11)).foregroundStyle(Self.quiet) }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(losttyHex: 0xE5484D).opacity(0.16)))
                }
                if let hours = pair.fiveHour { limit(agent == .claude ? "5-hour session" : "5-hour window", hours, Self.hourInk, now: now) }
                if let week = pair.week { limit(agent == .claude ? "Weekly limit" : "Weekly window", week, Self.weekInk, now: now) }
            } else {
                Text(agent == .gemini ? "No reading from Gemini yet. Wex asks `agy usage` for it." : "No reading yet.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Self.quiet)
            }
            if agent == .claude { claudeExtras }
            if agent == .codex, let week = pair?.week { codexByModel(week.percent) }
        }
    }

    private func limit(_ title: String, _ window: AgentLimits.Window, _ normal: Color, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                Text(ClaudeUsageFormat.percent(window.percent))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Self.ink(window.percent, normal: Self.text))
                    .monospacedDigit()
                Spacer()
                if let reset = window.resetsAt {
                    Text(ClaudeUsageFormat.reset(reset, now: now)).font(.system(size: 11)).foregroundStyle(Self.quiet)
                }
            }
            bar(window.percent, Self.ink(window.percent, normal: normal), height: 5)
        }
    }

    /// The weekly window shared out by each model's tokens: an estimate, since Codex reports one pool.
    @ViewBuilder private func codexByModel(_ week: Double) -> some View {
        let tokens = limits.codexModels
        let all = tokens.values.reduce(0, +)
        if all > 0 {
            let parts = tokens.sorted { $0.value > $1.value }.enumerated().map { index, model in
                UsageSplit.Part(id: model.key, name: Self.modelName(model.key), points: week * model.value / all,
                                color: UsageSplit.slot(index))
            }
            split("Weekly window by model", parts)
            Text("Estimated from each model's tokens; Codex reports one shared limit.")
                .font(.system(size: 10.5))
                .foregroundStyle(Self.faint)
        }
    }

    /// "gpt-6.3-astra" as "GPT-6.3 Astra".
    static func modelName(_ id: String) -> String {
        let words = id.split(separator: "-").map(String.init)
        guard words.count >= 2, words[0].lowercased() == "gpt" else { return id }
        return (["GPT-" + words[1]] + words.dropFirst(2).map { $0.prefix(1).uppercased() + $0.dropFirst() })
            .joined(separator: " ")
    }

    @ViewBuilder private var claudeExtras: some View {
        if let split = breakdown.breakdown(.weekly, usage: usage) {
            self.split("Where weekly usage went", UsageSplit.parts(split))
        }
        modelLimitRows
    }

    private func split(_ title: String, _ parts: [UsageSplit.Part]) -> some View {
        let total = max(parts.reduce(0) { $0 + $1.points }, 0.0001)
        return VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).foregroundStyle(Self.quiet)
                    Spacer()
                    Text("Pts").frame(width: 44, alignment: .trailing)
                    Text("Share").frame(width: 40, alignment: .trailing)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Self.faint)
                GeometryReader { geometry in
                    let room = geometry.size.width - 2 * CGFloat(max(parts.count - 1, 0))
                    HStack(spacing: 2) {
                        ForEach(parts) { part in
                            Rectangle().fill(part.color).frame(width: max(2, room * part.points / total))
                        }
                    }
                }
                .frame(height: 5)
                .clipShape(RoundedRectangle(cornerRadius: 2.5))
                ForEach(parts) { part in
                    HStack(spacing: 7) {
                        Circle().fill(part.color).frame(width: 6, height: 6)
                        Text(part.name)
                        Spacer()
                        Text(String(format: "%.1f%%", part.points)).frame(width: 44, alignment: .trailing)
                        Text(UsageSplit.percent(100 * part.points / total)).frame(width: 40, alignment: .trailing)
                            .foregroundStyle(Self.faint)
                    }
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                }
            }
            .padding(.top, 2)
    }

    @ViewBuilder private var modelLimitRows: some View {
        ForEach(modelLimits.limits, id: \.name) { model in
            HStack(spacing: 8) {
                Text(model.name)
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Self.raised))
                Text(model.reset.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Self.faint)
                    .lineLimit(1)
                Spacer(minLength: 6)
                bar(model.percent, Self.ink(model.percent, normal: Self.hourInk), height: 4).frame(width: 52)
                Text(ClaudeUsageFormat.percent(model.percent)).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Self.hairline, lineWidth: 1))
        }
    }

    private func bar(_ percent: Double, _ color: Color, height: CGFloat) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Self.track)
                Capsule().fill(color).frame(width: max(percent > 0 ? height : 0, geometry.size.width * min(percent, 100) / 100))
            }
        }
        .frame(height: height)
    }

    /// "28m" or "2h 5m" to a reset, for the alert strip.
    private static func short(_ date: Date, now: Date) -> String {
        ClaudeUsageFormat.reset(date, now: now).replacingOccurrences(of: "Resets in ", with: "Resets ")
    }
}
#endif
