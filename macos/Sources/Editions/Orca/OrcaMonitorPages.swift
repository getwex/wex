#if os(macOS)
import AppKit
import SwiftUI

/// What the Monitor's graphs can show for each terminal.
enum OrcaMonitorMeasure: Hashable {
    case memory, processor, writes

    var title: String {
        switch self {
        case .memory: "Memory"
        case .processor: "Processor"
        case .writes: "Disk writes"
        }
    }
}

/// The answer line: is something wrong, and which terminal is behind it.
struct OrcaMonitorAnswer: Equatable {
    var level: OrcaMonitorLevel
    var headline: String
    var detail: String
    /// The terminal to show.
    var pane: UUID?

    static func of(_ reading: OrcaMonitorReading, names: (UUID) -> String) -> OrcaMonitorAnswer {
        let byMemory = reading.terminals.sorted { $0.memory > $1.memory }
        let byCPU = reading.terminals.sorted { $0.cpu > $1.cpu }
        func gb(_ t: OrcaMonitorReading.Terminal) -> String { "\(names(t.pane)) (\(OrcaMonitorFormat.size(t.memory)))" }
        if reading.thermal.rawValue >= 2 {
            let top = byCPU.first
            return .init(level: .bad, headline: "Your Mac is slowing down to cool off.",
                         detail: top.map { "The busiest terminal: \(names($0.pane))." } ?? "Nothing in Wex is busy: look outside Wex.",
                         pane: top?.pane)
        }
        if memoryTight(reading) {
            let tops = byMemory.prefix(2)
            let who = tops.map(gb).joined(separator: " and ")
            return .init(level: .bad, headline: "Your Mac is slowing down: memory is almost full.",
                         detail: who.isEmpty ? "Most of it is outside Wex." : "The terminals behind it: \(who).",
                         pane: tops.first?.pane)
        }
        if reading.cpu >= 85 {
            let top = byCPU.first
            return .init(level: .busy, headline: "Your Mac is busy: the processor is almost maxed out.",
                         detail: top.map { "The busiest terminal: \(names($0.pane))." } ?? "It's outside Wex.",
                         pane: top?.pane)
        }
        if reading.diskTotal > 0, Double(reading.diskUsed) / Double(reading.diskTotal) >= 0.95 {
            return .init(level: .busy, headline: "Your disk is almost full.", detail: "Open Disk to see where the space went.", pane: nil)
        }
        return .init(level: .good, headline: "Your Mac is fine.",
                     detail: byMemory.first.map { "Most memory: \(gb($0))." } ?? "", pane: nil)
    }
}

/// Memory is what lags the Mac: nine tenths used, or four fifths with the disk standing in for memory.
func memoryTight(_ reading: OrcaMonitorReading) -> Bool {
    let used = Double(reading.memoryUsed) / Double(max(reading.memoryTotal, 1))
    return used >= 0.9 || reading.swapUsed > 2 * UInt64(OrcaMonitorFormat.gb) && used >= 0.8
}

/// The "Monitor" tab: what's happening now.
struct OrcaMonitorNow: View {
    @ObservedObject var model: OrcaMonitorModel
    let reading: OrcaMonitorReading
    let open: (OrcaMonitorTab) -> Void
    /// Opens the Fix tab: frees what's safe, then asks about the rest.
    var fix: () -> Void = {}
    @State private var measure: OrcaMonitorMeasure = .memory
    @State private var chart: OrcaMonitorMeasure = .memory

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            answer
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                ForEach(OrcaMonitorMeters.all(reading, open: open), id: \.title) { meter in meter }
            }
            OrcaMonitorBox(title: "What's using your Mac", trailing: AnyView(OrcaMonitorSwitch(
                choices: [(.memory, "Memory"), (.processor, "Processor"), (.writes, "Disk writes")], value: $measure))) {
                OrcaMonitorBars(model: model, reading: reading, measure: measure)
            }
            OrcaMonitorBox(title: "Last 10 minutes", trailing: AnyView(OrcaMonitorSwitch(
                choices: [(.memory, "Memory"), (.processor, "Processor")], value: $chart))) {
                OrcaMonitorHistory(model: model, reading: reading, measure: chart)
            }
        }
    }

    private var answer: some View {
        let answer = OrcaMonitorAnswer.of(reading, names: model.name(of:))
        return HStack(spacing: 10) {
            Image(systemName: answer.level == .good ? "checkmark" : "exclamationmark")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(answer.level.color)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(answer.level.color.opacity(0.16)))
            VStack(alignment: .leading, spacing: 2) {
                Text(answer.headline).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(WexTheme.textPrimary)
                if !answer.detail.isEmpty {
                    Text(answer.detail).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            if let pane = answer.pane {
                OrcaMonitorButton(title: "Show \(model.name(of: pane))") { model.show(pane) }
            }
            if answer.level != .good {
                OrcaMonitorButton(title: "Fix…", action: fix)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(answer.level.color.opacity(answer.level == .good ? 0.06 : 0.1)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(answer.level.color.opacity(0.35)))
    }
}

/// The five meters; each opens its own tab when tapped (`open`).
enum OrcaMonitorMeters {
    static func all(_ r: OrcaMonitorReading, open: ((OrcaMonitorTab) -> Void)? = nil) -> [OrcaMonitorMeter] {
        [memory(r, open), processor(r, open), graphics(r, open), heat(r, open), disk(r, open)]
    }

    static func memory(_ r: OrcaMonitorReading, _ open: ((OrcaMonitorTab) -> Void)?) -> OrcaMonitorMeter {
        let share = Double(r.memoryUsed) / Double(max(r.memoryTotal, 1))
        let left = r.memoryTotal - min(r.memoryTotal, r.memoryUsed)
        let swap = r.swapUsed > 100 * 1_048_576 ? " · using the disk as memory: \(OrcaMonitorFormat.size(r.swapUsed))" : ""
        let tight = memoryTight(r)
        return OrcaMonitorMeter(
            title: "Memory", level: tight ? .bad : share >= 0.75 ? .busy : .good,
            word: tight ? "Almost full" : share >= 0.75 ? "Filling up" : "OK",
            value: OrcaMonitorFormat.gigabytes(r.memoryUsed), unit: "/ \(OrcaMonitorFormat.gigabytes(r.memoryTotal)) GB",
            fill: share, note: "\(OrcaMonitorFormat.size(left)) left\(swap)", open: open.map { o in { o(.memory) } })
    }

    static func processor(_ r: OrcaMonitorReading, _ open: ((OrcaMonitorTab) -> Void)?) -> OrcaMonitorMeter {
        OrcaMonitorMeter(
            title: "Processor", level: r.cpu >= 85 ? .bad : r.cpu >= 60 ? .busy : .good,
            word: r.cpu >= 85 ? "Maxed" : r.cpu >= 60 ? "Busy" : "OK",
            value: OrcaMonitorFormat.percent(r.cpu), unit: "%", fill: r.cpu / 100,
            note: "\(r.coresBusy) of \(r.cores) cores busy", open: open.map { o in { o(.processor) } })
    }

    static func graphics(_ r: OrcaMonitorReading, _ open: ((OrcaMonitorTab) -> Void)?) -> OrcaMonitorMeter {
        let busy = r.gpu ?? 0
        return OrcaMonitorMeter(
            title: "Graphics", level: busy >= 60 ? .busy : .good, word: r.gpu == nil ? "Unknown" : busy >= 60 ? "Busy" : "OK",
            value: r.gpu.map(OrcaMonitorFormat.percent) ?? "–", unit: "%", fill: busy / 100,
            note: busy >= 40 ? "local models run here" : "mostly idle", open: open.map { o in { o(.graphics) } })
    }

    static func heat(_ r: OrcaMonitorReading, _ open: ((OrcaMonitorTab) -> Void)?) -> OrcaMonitorMeter {
        let state = OrcaMonitorFormat.thermal(r.thermal.rawValue)
        return OrcaMonitorMeter(
            title: "Heat", level: state.level, word: r.thermal.rawValue >= 2 ? "Slowing" : "Not slowing",
            value: state.word, unit: "", fill: Double(r.thermal.rawValue + 1) / 4,
            note: r.thermal.rawValue >= 2 ? "macOS is slowing the chip to cool it" : "macOS isn't slowing the chip",
            open: open.map { o in { o(.heat) } })
    }

    static func disk(_ r: OrcaMonitorReading, _ open: ((OrcaMonitorTab) -> Void)?) -> OrcaMonitorMeter {
        let share = Double(r.diskUsed) / Double(max(r.diskTotal, 1))
        return OrcaMonitorMeter(
            title: "Disk", level: share >= 0.95 ? .bad : share >= 0.85 ? .busy : .good,
            word: share >= 0.95 ? "Almost full" : share >= 0.85 ? "Filling up" : "OK",
            value: OrcaMonitorFormat.gigabytes(r.diskUsed), unit: "/ \(OrcaMonitorFormat.gigabytes(r.diskTotal)) GB",
            fill: share, note: "\(OrcaMonitorFormat.size(r.diskTotal - min(r.diskTotal, r.diskUsed))) left",
            open: open.map { o in { o(.disk) } })
    }
}

// MARK: - Bars

/// One bar per terminal, biggest first, then the rest of Wex and everything outside it; a click shows
/// what runs in it.
struct OrcaMonitorBars: View {
    @ObservedObject var model: OrcaMonitorModel
    let reading: OrcaMonitorReading
    let measure: OrcaMonitorMeasure
    @State private var openRows: Set<UUID> = []

    struct Row: Identifiable {
        let id: UUID
        var name: String
        var color: Color
        var value: Double
        var shown: String
        var processes: [OrcaMonitorReading.Process]
        var isTerminal: Bool
    }

    static let named = 5

    var rows: [Row] {
        let cores = Double(max(reading.cores, 1))
        func value(_ t: OrcaMonitorReading.Terminal) -> Double {
            switch measure {
            case .memory: Double(t.memory)
            case .processor: t.cpu / cores
            case .writes: Double(t.writes)
            }
        }
        let terminals = reading.terminals.sorted { value($0) > value($1) }
        var rows = terminals.prefix(Self.named).map { t in
            Row(id: t.pane, name: model.name(of: t.pane), color: model.color(of: t.pane), value: value(t),
                shown: shown(value(t)), processes: t.processes, isTerminal: true)
        }
        let rest = terminals.dropFirst(Self.named)
        if !rest.isEmpty {
            let total = rest.reduce(0) { $0 + value($1) }
            rows.append(Row(id: OrcaMonitorModel.others, name: "\(rest.count) other terminals",
                            color: OrcaMonitorModel.othersColor, value: total, shown: shown(total),
                            processes: Array(rest.flatMap(\.processes).prefix(8)), isTerminal: false))
        }
        let inWexMemory = reading.terminals.reduce(0) { $0 + $1.memory }
        let outside: Double = switch measure {
        case .memory: Double(reading.memoryUsed - min(reading.memoryUsed, inWexMemory))
        case .processor: max(0, reading.cpu - reading.terminals.reduce(0) { $0 + $1.cpu } / cores)
        case .writes: Double(reading.outsideWrites)
        }
        rows.append(Row(id: OrcaMonitorModel.outside, name: "Outside Wex", color: OrcaMonitorModel.outsideColor,
                        value: outside, shown: shown(outside), processes: reading.outside, isTerminal: false))
        return rows.sorted { $0.value > $1.value }
    }

    private func shown(_ value: Double) -> String {
        switch measure {
        case .memory: OrcaMonitorFormat.size(UInt64(value))
        case .processor: OrcaMonitorFormat.percent(value) + "%"
        case .writes: OrcaMonitorFormat.rate(UInt64(value))
        }
    }

    private func shown(_ process: OrcaMonitorReading.Process) -> String {
        switch measure {
        case .memory: OrcaMonitorFormat.size(process.memory)
        case .processor: OrcaMonitorFormat.percent(process.cpu / Double(max(reading.cores, 1))) + "%"
        case .writes: OrcaMonitorFormat.rate(process.writes)
        }
    }

    private func sorted(_ processes: [OrcaMonitorReading.Process]) -> [OrcaMonitorReading.Process] {
        switch measure {
        case .memory: processes.sorted { $0.memory > $1.memory }
        case .processor: processes.sorted { $0.cpu > $1.cpu }
        case .writes: processes.sorted { $0.writes > $1.writes }
        }
    }

    var body: some View {
        let rows = rows
        let top = max(rows.first?.value ?? 1, 1e-9)
        VStack(spacing: 2) {
            ForEach(rows) { row in
                OrcaMonitorBar(row: row, fill: row.value / top, open: openRows.contains(row.id),
                               processes: sorted(row.processes).prefix(6).map { ($0.name, shown($0)) },
                               show: row.isTerminal ? { model.show(row.id) } : nil) {
                    if openRows.contains(row.id) { openRows.remove(row.id) } else { openRows.insert(row.id) }
                }
            }
        }
        .animation(.easeOut(duration: 0.3), value: measure)
    }
}

private struct OrcaMonitorBar: View {
    let row: OrcaMonitorBars.Row
    let fill: Double
    let open: Bool
    let processes: [(String, String)]
    let show: (() -> Void)?
    let toggle: () -> Void
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(WexTheme.textSecondary).rotationEffect(.degrees(open ? 90 : 0))
                RoundedRectangle(cornerRadius: 2).fill(row.color).frame(width: 8, height: 8)
                Text(row.name).font(.system(size: 12, weight: .medium)).foregroundStyle(WexTheme.textPrimary)
                    .lineLimit(1).frame(width: 150, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.04))
                        RoundedRectangle(cornerRadius: 4).fill(row.color)
                            .frame(width: max(3, geo.size.width * min(max(fill, 0), 1)))
                    }
                }
                .frame(height: 14)
                Text(row.shown).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(WexTheme.textPrimary).frame(width: 78, alignment: .trailing)
                Group {
                    if let show {
                        OrcaMonitorButton(title: "Show", action: show)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 52, alignment: .trailing)
            }
            .padding(.vertical, 3).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovered ? WexTheme.rowHover : .clear))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                toggle()
            }
            .backport.pointerStyle(.link)
            if open {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(processes.enumerated()), id: \.offset) { _, process in
                        HStack {
                            Text(process.0).lineLimit(1)
                            Spacer()
                            Text(process.1).font(.system(size: 11, design: .monospaced))
                        }
                        .font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
                    }
                    if processes.isEmpty {
                        Text("Nothing running.").font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
                    }
                }
                .padding(.leading, 34).padding(.trailing, 64).padding(.bottom, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: open)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

// MARK: - History

/// Ten minutes of memory or processor, stacked by terminal, with a numbered pin where one jumped.
struct OrcaMonitorHistory: View {
    @ObservedObject var model: OrcaMonitorModel
    let reading: OrcaMonitorReading
    let measure: OrcaMonitorMeasure
    @State private var hover: CGFloat?

    /// The series stacked bottom up: outside Wex first, then terminals, the biggest on top.
    private var series: [(id: UUID, color: Color, values: [Double])] {
        let named = reading.terminals.prefix(OrcaMonitorBars.named).map(\.pane)
        let pick: (OrcaMonitorSample) -> [UUID: Double] = measure == .memory ? { $0.memory } : { $0.cpu }
        var result: [(UUID, Color, [Double])] = [(OrcaMonitorModel.outside, OrcaMonitorModel.outsideColor, model.history.map {
            measure == .memory ? $0.outsideMemory : $0.outsideCPU
        })]
        let others = model.history.map { sample in pick(sample).filter { !named.contains($0.key) }.values.reduce(0, +) }
        if others.contains(where: { $0 > 0 }) { result.append((OrcaMonitorModel.others, OrcaMonitorModel.othersColor, others)) }
        for pane in named.reversed() {
            result.append((pane, model.color(of: pane), model.history.map { pick($0)[pane] ?? 0 }))
        }
        return result
    }

    private var top: Double {
        measure == .memory ? Double(reading.memoryTotal) / OrcaMonitorFormat.gb : 100
    }

    var body: some View {
        let series = series
        let times = model.history.map(\.at)
        let end = reading.at
        let start = end.addingTimeInterval(-OrcaMonitorModel.keep)
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in
                let plot = CGRect(x: 30, y: 14, width: size.width - 30, height: size.height - 30)
                func x(_ date: Date) -> CGFloat { plot.minX + plot.width * CGFloat(date.timeIntervalSince(start) / OrcaMonitorModel.keep) }
                func y(_ value: Double) -> CGFloat { plot.maxY - plot.height * CGFloat(min(value / top, 1)) }
                for tick in [0.25, 0.5, 0.75, 1.0] {
                    let ty = y(top * tick)
                    context.stroke(Path { $0.move(to: CGPoint(x: plot.minX, y: ty)); $0.addLine(to: CGPoint(x: plot.maxX, y: ty)) },
                                   with: .color(.white.opacity(tick == 1 ? 0 : 0.06)), lineWidth: 1)
                    let label = measure == .memory ? "\(Int((top * tick).rounded()))" : "\(Int(top * tick))%"
                    context.draw(Text(label).font(.system(size: 9, design: .monospaced)).foregroundStyle(WexTheme.textSecondary),
                                 at: CGPoint(x: plot.minX - 4, y: ty), anchor: .trailing)
                }
                if measure == .memory {
                    var line = Path()
                    line.move(to: CGPoint(x: plot.minX, y: y(top)))
                    line.addLine(to: CGPoint(x: plot.maxX, y: y(top)))
                    context.stroke(line, with: .color(WexTheme.danger.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    context.draw(Text("all \(Int(top.rounded())) GB · past here the Mac lags").font(.system(size: 9.5))
                        .foregroundStyle(WexTheme.danger), at: CGPoint(x: plot.maxX - 2, y: y(top) - 7), anchor: .trailing)
                }
                guard times.count > 1 else { return }
                var below = [Double](repeating: 0, count: times.count)
                for item in series {
                    let above = zip(below, item.values).map(+)
                    var area = Path()
                    area.move(to: CGPoint(x: x(times[0]), y: y(above[0])))
                    for i in times.indices.dropFirst() { area.addLine(to: CGPoint(x: x(times[i]), y: y(above[i]))) }
                    for i in times.indices.reversed() { area.addLine(to: CGPoint(x: x(times[i]), y: y(below[i]))) }
                    area.closeSubpath()
                    context.fill(area, with: .color(item.color.opacity(0.85)))
                    context.stroke(area, with: .color(WexTheme.terminalBackground), lineWidth: 1)
                    below = above
                }
                if measure == .memory {
                    for jump in model.jumps {
                        let jx = x(jump.at)
                        var pin = Path()
                        pin.move(to: CGPoint(x: jx, y: plot.minY))
                        pin.addLine(to: CGPoint(x: jx, y: plot.maxY))
                        context.stroke(pin, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        let dot = CGRect(x: jx - 7, y: plot.minY - 12, width: 14, height: 14)
                        context.fill(Path(ellipseIn: dot), with: .color(WexTheme.terminalBackground))
                        context.stroke(Path(ellipseIn: dot), with: .color(WexTheme.danger), lineWidth: 1)
                        context.draw(Text("\(jump.id)").font(.system(size: 8.5, weight: .bold)).foregroundStyle(WexTheme.danger),
                                     at: CGPoint(x: dot.midX, y: dot.midY))
                    }
                }
                for (i, fraction) in [0.0, 0.5, 1.0].enumerated() {
                    let date = start.addingTimeInterval(OrcaMonitorModel.keep * fraction)
                    context.draw(Text(OrcaMonitorFormat.time(date)).font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(WexTheme.textSecondary),
                                 at: CGPoint(x: x(date), y: size.height - 6), anchor: i == 0 ? .leading : i == 2 ? .trailing : .center)
                }
                if let hover, hover >= plot.minX {
                    var line = Path()
                    line.move(to: CGPoint(x: hover, y: plot.minY))
                    line.addLine(to: CGPoint(x: hover, y: plot.maxY))
                    context.stroke(line, with: .color(.white.opacity(0.5)), lineWidth: 1)
                }
            }
            .frame(height: 150)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover = point.x
                case .ended: hover = nil
                }
            }
            .overlay(alignment: .topLeading) { tip(series: series, times: times, start: start) }
            legend(series)
            if measure == .memory, !model.jumps.isEmpty { jumps }
        }
    }

    @ViewBuilder
    private func tip(series: [(id: UUID, color: Color, values: [Double])], times: [Date], start: Date) -> some View {
        GeometryReader { geo in
            if let hover, times.count > 1, hover >= 30 {
                let at = start.addingTimeInterval(OrcaMonitorModel.keep * Double((hover - 30) / max(geo.size.width - 30, 1)))
                let index = times.indices.min { abs(times[$0].timeIntervalSince(at)) < abs(times[$1].timeIntervalSince(at)) } ?? 0
                VStack(alignment: .leading, spacing: 2) {
                    Text(OrcaMonitorFormat.time(times[index])).font(.system(size: 10, weight: .semibold))
                    ForEach(series.reversed(), id: \.id) { item in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 7, height: 7)
                            Text(model.name(of: item.id)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(measure == .memory ? OrcaMonitorFormat.gigabytes(item.values[index]) + " GB"
                                 : OrcaMonitorFormat.percent(item.values[index]) + "%")
                                .font(.system(size: 10, design: .monospaced))
                        }
                    }
                }
                .font(.system(size: 10.5)).foregroundStyle(WexTheme.textPrimary)
                .padding(7).frame(width: 190)
                .background(RoundedRectangle(cornerRadius: 7).fill(WexTheme.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(WexTheme.hairline))
                .offset(x: hover + 200 > geo.size.width ? hover - 200 : hover + 10, y: 6)
                .allowsHitTesting(false)
            }
        }
    }

    private func legend(_ series: [(id: UUID, color: Color, values: [Double])]) -> some View {
        HStack(spacing: 10) {
            ForEach(series.reversed(), id: \.id) { item in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(item.color).frame(width: 8, height: 8)
                    Text(model.name(of: item.id)).lineLimit(1)
                }
            }
        }
        .font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary)
    }

    private var jumps: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(model.jumps.reversed()) { jump in
                HStack(spacing: 8) {
                    Text("\(jump.id)").font(.system(size: 9, weight: .bold)).foregroundStyle(WexTheme.danger)
                        .frame(width: 16, height: 16).overlay(Circle().stroke(WexTheme.danger.opacity(0.6)))
                    Text(OrcaMonitorFormat.time(jump.at)).font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(WexTheme.textSecondary)
                    RoundedRectangle(cornerRadius: 2).fill(model.color(of: jump.pane)).frame(width: 8, height: 8)
                    (Text(model.name(of: jump.pane)).fontWeight(.semibold)
                        + Text(jump.process.isEmpty ? " grew" : " grew: \(jump.process)"))
                        .font(.system(size: 11.5)).foregroundStyle(WexTheme.textPrimary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("+\(OrcaMonitorFormat.gigabytes(jump.grew)) GB").font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(WexTheme.warning)
                    OrcaMonitorButton(title: "Show") { model.show(jump.pane) }
                }
            }
        }
    }
}
#endif
