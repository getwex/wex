#if os(macOS)
import AppKit
import SwiftUI

/// A meter's own tab: its meter, its graph over ten minutes, and what's behind it.
struct OrcaMonitorDetail: View {
    @ObservedObject var model: OrcaMonitorModel
    let reading: OrcaMonitorReading
    let tab: OrcaMonitorTab
    @AppStorage(MonitorDetail.key, store: .ghostty) private var detail = MonitorDetail.comprehensive.rawValue
    private var whole: Bool { detail != MonitorDetail.lean.rawValue }
    /// Opens the Fix tab for one area, full or not.
    var fix: (OrcaMonitorFix.Area) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch tab {
            case .memory:
                meter(OrcaMonitorMeters.memory(reading, nil), fix: ("Free up memory…", .memory))
                OrcaMonitorBox(title: "Memory, last 10 minutes") { OrcaMonitorHistory(model: model, reading: reading, measure: .memory) }
                if whole { OrcaMonitorMemoryByApp(model: model, reading: reading) }
                OrcaMonitorBox(title: "Every process, most memory first") { OrcaMonitorProcesses(model: model, reading: reading, measure: .memory) }
            case .processor:
                meter(OrcaMonitorMeters.processor(reading, nil), fix: ("Calm the processor…", .processor))
                OrcaMonitorBox(title: "Processor, last 10 minutes") { OrcaMonitorHistory(model: model, reading: reading, measure: .processor) }
                OrcaMonitorBox(title: "What's working the processor") { OrcaMonitorProcesses(model: model, reading: reading, measure: .processor) }
            case .graphics:
                meter(OrcaMonitorMeters.graphics(reading, nil))
                OrcaMonitorBox(title: "Graphics, last 10 minutes") {
                    OrcaMonitorLine(points: model.gpuHistory.map { ($0.at, $0.busy) }, end: reading.at, top: 100,
                                    color: OrcaMonitorModel.palette[0], label: { "\(Int($0.rounded()))%" })
                }
                note("High is normal while a local model answers; it rarely slows other apps. macOS tells how busy the whole graphics chip is, not which app uses it, so there's no split by terminal here.")
            case .heat:
                meter(OrcaMonitorMeters.heat(reading, nil), fix: ("Cool it down…", .processor))
                OrcaMonitorBox(title: "Heat, last 10 minutes") {
                    OrcaMonitorLine(points: model.thermalHistory.map { ($0.at, Double($0.state)) }, end: reading.at, top: 3,
                                    color: WexTheme.warning, label: { OrcaMonitorFormat.thermal(Int($0)).word })
                }
                note("Heat only makes the Mac lag once macOS slows the chip to cool it: \"Slowing\". Until then, look at Memory and Processor. What heats it is what keeps the processor and graphics busy.")
            case .disk:
                meter(OrcaMonitorMeters.disk(reading, nil), fix: ("Free up disk…", .disk))
                if whole {
                    OrcaMonitorDiskFolders(reading: reading)
                } else {
                    note("Lean: to see every folder on the disk, pick Comprehensive under Monitor in Settings.")
                }
            case .now, .fix:
                EmptyView()
            }
        }
    }

    private func meter(_ meter: OrcaMonitorMeter, fix area: (String, OrcaMonitorFix.Area)? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            meter.frame(maxWidth: 260, alignment: .leading)
            if let area { OrcaMonitorButton(title: area.0) { fix(area.1) } }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Every process Wex knows of, in its terminals and outside, by memory or processor.
struct OrcaMonitorProcesses: View {
    @ObservedObject var model: OrcaMonitorModel
    let reading: OrcaMonitorReading
    let measure: OrcaMonitorMeasure

    var body: some View {
        let cores = Double(max(reading.cores, 1))
        let all = reading.terminals.flatMap { t in t.processes.map { ($0, t.pane) } } + reading.outside.map { ($0, OrcaMonitorModel.outside) }
        let rows = all.sorted { measure == .memory ? $0.0.memory > $1.0.memory : $0.0.cpu > $1.0.cpu }.prefix(15)
        let top = max(rows.first.map { measure == .memory ? Double($0.0.memory) : $0.0.cpu / cores } ?? 1, 1e-9)
        VStack(spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                let value = measure == .memory ? Double(row.0.memory) : row.0.cpu / cores
                HStack(spacing: 8) {
                    Text(row.0.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(WexTheme.textPrimary)
                        .lineLimit(1).frame(width: 170, alignment: .leading)
                    RoundedRectangle(cornerRadius: 2).fill(model.color(of: row.1)).frame(width: 8, height: 8)
                    Text(model.name(of: row.1)).font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
                        .lineLimit(1).frame(width: 130, alignment: .leading)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.35))
                            .frame(width: max(2, geo.size.width * value / top))
                    }
                    .frame(height: 6)
                    Text(measure == .memory ? OrcaMonitorFormat.size(row.0.memory) : OrcaMonitorFormat.percent(value) + "%")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(WexTheme.textPrimary)
                        .frame(width: 64, alignment: .trailing)
                    Group {
                        if row.1 != OrcaMonitorModel.outside {
                            OrcaMonitorButton(title: "Show") { model.show(row.1) }
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: 52, alignment: .trailing)
                }
            }
        }
    }
}

/// A plain line over ten minutes: graphics busy, or heat.
struct OrcaMonitorLine: View {
    let points: [(Date, Double)]
    let end: Date
    let top: Double
    let color: Color
    let label: (Double) -> String

    var body: some View {
        Canvas { context, size in
            let plot = CGRect(x: 54, y: 6, width: size.width - 54, height: size.height - 22)
            let start = end.addingTimeInterval(-OrcaMonitorModel.keep)
            func x(_ date: Date) -> CGFloat { plot.minX + plot.width * CGFloat(date.timeIntervalSince(start) / OrcaMonitorModel.keep) }
            func y(_ value: Double) -> CGFloat { plot.maxY - plot.height * CGFloat(min(value / top, 1)) }
            for value in [0, top / 2, top] {
                var rule = Path()
                rule.move(to: CGPoint(x: plot.minX, y: y(value)))
                rule.addLine(to: CGPoint(x: plot.maxX, y: y(value)))
                context.stroke(rule, with: .color(.white.opacity(0.06)), lineWidth: 1)
                context.draw(Text(label(value)).font(.system(size: 9)).foregroundStyle(WexTheme.textSecondary),
                             at: CGPoint(x: plot.minX - 5, y: y(value)), anchor: .trailing)
            }
            guard points.count > 1 else { return }
            var line = Path()
            line.move(to: CGPoint(x: x(points[0].0), y: y(points[0].1)))
            for point in points.dropFirst() { line.addLine(to: CGPoint(x: x(point.0), y: y(point.1))) }
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            for (i, fraction) in [0.0, 1.0].enumerated() {
                let date = start.addingTimeInterval(OrcaMonitorModel.keep * fraction)
                context.draw(Text(OrcaMonitorFormat.time(date)).font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(WexTheme.textSecondary),
                             at: CGPoint(x: x(date), y: size.height - 5), anchor: i == 0 ? .leading : .trailing)
            }
        }
        .frame(height: 110)
    }
}

/// Everything on the disk, a level at a time: each folder in your home, Applications, and what's
/// left for macOS. Measured only when asked, never in the background; a row opens its own folders.
struct OrcaMonitorDiskFolders: View {
    let reading: OrcaMonitorReading
    @StateObject private var scan = OrcaMonitorDiskScan.shared
    @State private var open: Set<String> = []

    var body: some View {
        OrcaMonitorBox(title: "Everything on the disk", trailing: AnyView(
            OrcaMonitorButton(title: scan.scanning ? "Measuring…" : scan.at == nil ? "Measure" : "Measure again") { scan.run() })) {
            if scan.top.isEmpty {
                Text(scan.scanning ? "Measuring every folder: this can take a few minutes. Sizes fill in as it goes."
                     : "Measure reads every folder once to show where the space went; it doesn't keep watching.")
                    .font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary)
            }
            let rows = scan.rows(used: reading.diskUsed)
            let top = Double(max(rows.first?.bytes ?? 1, 1))
            ForEach(rows) { row in
                folder(row, top: top, depth: 0)
                if open.contains(row.path) {
                    ForEach(scan.children(of: row.path)) { child in folder(child, top: top, depth: 1) }
                }
            }
            if let at = scan.at {
                Text("Measured \(at.formatted(.relative(presentation: .named)))\(scan.scanning ? ", still measuring" : ""). Some system folders can't be read, so they count under macOS.")
                    .font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary)
            }
        }
    }

    private func folder(_ row: OrcaMonitorDiskScan.Row, top: Double, depth: Int) -> some View {
        let opens = depth == 0 && !scan.children(of: row.path).isEmpty
        return HStack(spacing: 8) {
            Button {
                guard opens else { return }
                if open.contains(row.path) { open.remove(row.path) } else { open.insert(row.path) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: open.contains(row.path) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5, weight: .bold)).foregroundStyle(WexTheme.textSecondary).opacity(opens ? 1 : 0)
                    Text(row.name).font(.system(size: 11.5, weight: depth == 0 ? .medium : .regular))
                        .foregroundStyle(depth == 0 ? WexTheme.textPrimary : WexTheme.textSecondary).lineLimit(1)
                }
                .frame(width: 230 - CGFloat(depth) * 16, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(OrcaMonitorPressStyle())
            .padding(.leading, CGFloat(depth) * 16)
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 3).fill(row.path.isEmpty ? Color(losttyHex: 0x8A8394) : OrcaMonitorModel.palette[0])
                    .frame(width: max(2, geo.size.width * Double(row.bytes) / top))
            }
            .frame(height: 8)
            Text(OrcaMonitorFormat.size(row.bytes)).font(.system(size: 11, design: .monospaced))
                .foregroundStyle(WexTheme.textPrimary).frame(width: 70, alignment: .trailing)
            OrcaMonitorButton(title: "Reveal") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)]) }
                .opacity(row.path.isEmpty ? 0 : 1).disabled(row.path.isEmpty)
        }
    }
}

@MainActor
final class OrcaMonitorDiskScan: ObservableObject {
    static let shared = OrcaMonitorDiskScan()

    struct Row: Identifiable, Equatable {
        var id: String { path.isEmpty ? name : path }
        let name: String
        /// Empty for what the scan couldn't see: macOS and the rest.
        let path: String
        let bytes: UInt64
    }

    /// Each top folder's size, and its own folders', by path.
    @Published private(set) var top: [String: UInt64] = [:]
    @Published private(set) var inside: [String: [String: UInt64]] = [:]
    @Published private(set) var scanning = false
    @Published private(set) var at: Date?

    /// The top folders, biggest first, then what's left of `used` for macOS and the rest.
    func rows(used: UInt64) -> [Row] {
        let rows = top.filter { $0.value >= 10 << 20 }.map { Row(name: Self.name($0.key), path: $0.key, bytes: $0.value) }
            .sorted { $0.bytes > $1.bytes }
        guard at != nil, !scanning else { return rows }
        let seen = top.values.reduce(0, +)
        return rows + (used > seen ? [Row(name: "macOS and everything else", path: "", bytes: used - seen)] : [])
    }

    func children(of path: String) -> [Row] {
        (inside[path] ?? [:]).map { Row(name: ($0.key as NSString).lastPathComponent, path: $0.key, bytes: $0.value) }
            .sorted { $0.bytes > $1.bytes }.prefix(12).filter { $0.bytes > 50 << 20 }
    }

    private static func name(_ path: String) -> String {
        path == "/Applications" ? "Applications" : "~/" + (path as NSString).lastPathComponent
    }

    /// Walks your home folder and Applications once, off the main thread, and fills in sizes as it goes.
    func run() {
        guard !scanning else { return }
        scanning = true
        top = [:]
        inside = [:]
        Task.detached(priority: .background) {
            let home = NSHomeDirectory()
            let roots = ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? [])
                .map { (home as NSString).appendingPathComponent($0) } + ["/Applications"]
            for root in roots {
                let (total, kids) = Self.measure(root)
                guard total > 0 else { continue }
                await MainActor.run {
                    self.top[root] = total
                    self.inside[root] = kids
                }
            }
            await MainActor.run {
                self.at = Date()
                self.scanning = false
            }
        }
    }

    /// `path`'s size, and the size of each thing directly in it.
    nonisolated static func measure(_ path: String) -> (UInt64, [String: UInt64]) {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        let root = URL(fileURLWithPath: path)
        let depth = root.pathComponents.count
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                        options: [], errorHandler: { _, _ in true }) else { return (0, [:]) }
        var total: UInt64 = 0
        var kids: [String: UInt64] = [:]
        for case let url as URL in walk {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let bytes = UInt64(values.totalFileAllocatedSize ?? 0)
            total += bytes
            let parts = url.pathComponents
            if parts.count > depth { kids[root.appendingPathComponent(parts[depth]).path, default: 0] += bytes }
        }
        if total == 0, let values = try? root.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
            total = UInt64(values.totalFileAllocatedSize ?? 0)
        }
        return (total, kids)
    }

    nonisolated static func size(_ path: String) -> UInt64 { measure(path).0 }
}
#endif
