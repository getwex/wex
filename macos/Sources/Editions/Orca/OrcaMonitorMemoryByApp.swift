#if os(macOS)
import AppKit
import Darwin
import SwiftUI

/// Everything using memory on the Mac, in Wex or not: each app with all its helper processes,
/// each command-line tool by name, and what's left for macOS. Read while the Memory tab is open,
/// every 10 seconds; never in the background.
struct OrcaMonitorMemoryByApp: View {
    @ObservedObject var model: OrcaMonitorModel
    let reading: OrcaMonitorReading
    @State private var groups: [OrcaMonitorMemoryGroup] = []
    @State private var showAll = false
    @State private var readAt = Date.distantPast
    @State private var hovered: String?

    var body: some View {
        OrcaMonitorBox(title: "Everything using memory, by app") {
            if groups.isEmpty {
                Text("Reading…").font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary)
            }
            let rows = rows
            let top = Double(max(rows.first?.bytes ?? 1, 1))
            ForEach(rows) { group in
                HStack(spacing: 8) {
                    Group {
                        if let icon = group.icon {
                            Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                        } else {
                            Image(systemName: group.isSystem ? "apple.logo" : "terminal").font(.system(size: 10))
                                .foregroundStyle(WexTheme.textSecondary).frame(width: 14, height: 14)
                        }
                    }
                    HStack(spacing: 4) {
                        Text(group.label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(WexTheme.textPrimary)
                            .lineLimit(1)
                        if !group.parts.isEmpty {
                            Image(systemName: "info.circle").font(.system(size: 9.5)).foregroundStyle(WexTheme.textSecondary)
                        }
                    }
                    .frame(width: 200, alignment: .leading)
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3).fill(group.isSystem ? Color(losttyHex: 0x8A8394) : OrcaMonitorModel.palette[0])
                            .frame(width: max(2, geo.size.width * Double(group.bytes) / top))
                    }
                    .frame(height: 8)
                    Text(OrcaMonitorFormat.size(group.bytes)).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(WexTheme.textPrimary).frame(width: 70, alignment: .trailing)
                }
                .contentShape(Rectangle())
                // Hovering Wex's row shows what its memory is made of, over the rows under it.
                .onHover { inside in
                    guard !group.parts.isEmpty else { return }
                    hovered = inside ? group.id : nil
                }
                // Beside the row, outside the card, so it isn't clipped and doesn't cover the row.
                .popover(isPresented: Binding(get: { hovered == group.id }, set: { if !$0 { hovered = nil } }),
                         arrowEdge: .leading) {
                    OrcaMonitorWexBreakdown(model: model, group: group)
                }
            }
            if groups.count > Self.shown {
                OrcaMonitorButton(title: showAll ? "Show fewer" : "Show all \(groups.count)") { showAll.toggle() }
            }
            Text("An app's line adds up all its helper processes. Wex's line adds up its terminals and their agents: hover it for each one's share. Memory macOS keeps for itself, and processes Wex isn't allowed to read, count under macOS.")
                .font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        // Every 10 seconds, with the latest reading's Wex processes.
        .task(id: reading.at) {
            guard Date().timeIntervalSince(readAt) >= 10 else { return }
            readAt = Date()
            let wex = reading.wexPids
            groups = await Task.detached(priority: .utility) { OrcaMonitorMemoryGroup.read(wex: wex) }.value
        }
    }

    private static let shown = 10

    /// The biggest groups, then macOS: what the read groups don't cover of the memory in use.
    private var rows: [OrcaMonitorMemoryGroup] {
        guard !groups.isEmpty else { return [] }
        let seen = groups.reduce(0) { $0 + $1.bytes }
        let system = reading.memoryUsed > seen
            ? [OrcaMonitorMemoryGroup(id: "macos", name: "macOS and system", count: 0, bytes: reading.memoryUsed - seen, bundle: nil)] : []
        return Array(groups.prefix(showAll ? groups.count : Self.shown)) + system
    }
}

/// What Wex's memory is made of: the app with its tmux, then each terminal, biggest first.
private struct OrcaMonitorWexBreakdown: View {
    @ObservedObject var model: OrcaMonitorModel
    let group: OrcaMonitorMemoryGroup

    var body: some View {
        let parts = group.parts.sorted { $0.value > $1.value }
        VStack(alignment: .leading, spacing: 4) {
            Text("Inside Wex").font(.system(size: 11, weight: .semibold)).foregroundStyle(WexTheme.textPrimary)
            ForEach(parts.prefix(12), id: \.key) { part in
                HStack(spacing: 6) {
                    if let pane = UUID(uuidString: part.key) {
                        RoundedRectangle(cornerRadius: 2).fill(model.color(of: pane)).frame(width: 8, height: 8)
                        Text(model.name(of: pane)).lineLimit(1)
                    } else {
                        Image(systemName: "app").font(.system(size: 8.5)).frame(width: 8)
                        Text("The app and its tmux")
                    }
                    Spacer(minLength: 12)
                    Text(OrcaMonitorFormat.size(part.value)).font(.system(size: 10.5, design: .monospaced))
                }
                .font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
            }
            if parts.count > 12 {
                Text("\(parts.count - 12) more terminals: \(OrcaMonitorFormat.size(parts.dropFirst(12).reduce(0) { $0 + $1.value }))")
                    .font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary)
            }
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
    }
}

struct OrcaMonitorMemoryGroup: Identifiable, Equatable {
    let id: String
    let name: String
    /// How many processes it adds up.
    var count: Int
    var bytes: UInt64
    /// The app's bundle, for its icon; nil for a command-line tool.
    let bundle: String?

    var isSystem: Bool { id == "macos" }
    var label: String { count > 1 && bundle == nil ? "\(name) ×\(count)" : name }
    var icon: NSImage? { bundle.map { NSWorkspace.shared.icon(forFile: $0) } }

    /// The pane each Wex process belongs to, or `app` for Wex itself and its tmux.
    var parts: [String: UInt64] = [:]
    static let app = "app"
    static let wexID = "wex"
    nonisolated static let wexName = (FileManager.default.displayName(atPath: Bundle.main.bundlePath) as NSString)
        .deletingPathExtension

    /// Every process this user may read, added up by the app it runs from, else by its name. Everything
    /// inside Wex counts under one Wex row: the app, its tmux and every process in its terminals (found
    /// by `wex`, by parent, or by a Wex terminal's tty, as with shells' detached gitstatus helpers).
    nonisolated static func read(wex: [pid_t: UUID]) -> [OrcaMonitorMemoryGroup] {
        let inWex = owners(wex)
        var pids = [pid_t](repeating: 0, count: 8192)
        let found = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        var groups: [String: OrcaMonitorMemoryGroup] = [:]
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        for pid in pids.prefix(max(found, 0)) where pid > 0 {
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard ok == 0 else { continue }
            if let part = inWex[pid] {
                groups[wexID, default: OrcaMonitorMemoryGroup(id: wexID, name: wexName, count: 0, bytes: 0,
                                                              bundle: Bundle.main.bundlePath)].count += 1
                groups[wexID]?.bytes += info.ri_phys_footprint
                groups[wexID]?.parts[part, default: 0] += info.ri_phys_footprint
                continue
            }
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { continue }
            let full = String(cString: path)
            let key: String
            let name: String
            var bundle: String?
            if let end = full.range(of: ".app/") {
                key = String(full[..<end.lowerBound]) + ".app"
                bundle = key
                name = (FileManager.default.displayName(atPath: key) as NSString).deletingPathExtension
            } else {
                name = (full as NSString).lastPathComponent
                key = name
            }
            groups[key, default: OrcaMonitorMemoryGroup(id: key, name: name, count: 0, bytes: 0, bundle: bundle)].count += 1
            groups[key]?.bytes += info.ri_phys_footprint
        }
        return groups.values
            .filter { $0.bytes > 20 << 20 }
            .sorted { $0.bytes > $1.bytes }
    }

    /// Wex's processes and the part each counts under: a terminal's pane, or `app`.
    private nonisolated static func owners(_ wex: [pid_t: UUID]) -> [pid_t: String] {
        let table = processes()
        var parent: [pid_t: pid_t] = [:]
        for row in table { parent[row.pid] = row.parent }
        var owner: [pid_t: String] = [getpid(): app]
        for (pid, pane) in wex { owner[pid] = pane.uuidString }
        // The tmux server: the parent of a terminal's shell that isn't itself in a terminal.
        for pid in wex.keys { if let up = parent[pid], wex[up] == nil, up > 1 { owner[up] = app } }
        var ttys: [Int32: String] = [:]
        for row in table where row.tty != -1 { if let part = wex[row.pid] { ttys[row.tty] = part.uuidString } }
        // Another app started from a Wex terminal, such as a test copy, is its own app, with its children.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let home = Bundle.main.bundlePath + "/"
        var seen: [pid_t: String?] = [:]
        func find(_ pid: pid_t, _ depth: Int) -> String? {
            if let known = owner[pid] { return known }
            if let done = seen[pid] { return done }
            var found: String?
            if proc_pidpath(pid, &path, UInt32(path.count)) > 0, case let full = String(cString: path),
               full.contains(".app/"), !full.hasPrefix(home) {
                found = nil
            } else if depth < 64, let up = parent[pid], up > 1 {
                found = find(up, depth + 1)
            }
            seen[pid] = found
            return found
        }
        var result: [pid_t: String] = [:]
        for row in table {
            if let part = find(row.pid, 0) ?? (row.tty != -1 ? ttys[row.tty] : nil) { result[row.pid] = part }
        }
        return result
    }

    private nonisolated static func processes() -> [(pid: pid_t, parent: pid_t, tty: Int32)] {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else { return [] }
        size += size / 4 + 64 * MemoryLayout<kinfo_proc>.stride
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&name, 3, &table, &size, nil, 0) == 0 else { return [] }
        return table.prefix(size / MemoryLayout<kinfo_proc>.stride)
            .filter { $0.kp_proc.p_pid > 0 }
            .map { ($0.kp_proc.p_pid, $0.kp_eproc.e_ppid, $0.kp_eproc.e_tdev) }
    }
}
#endif
