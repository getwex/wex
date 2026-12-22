#if os(macOS)
import Darwin
import Foundation
import IOKit

/// The Mac's load as a Monitor card shows it: the whole Mac, then each Wex terminal and what runs in it.
struct OrcaMonitorReading: Equatable {
    struct Process: Equatable {
        var pid: pid_t
        var name = ""
        var memory: UInt64
        /// Percent of one core.
        var cpu: Double
        var writes: UInt64
    }

    struct Terminal: Equatable {
        let pane: UUID
        var memory: UInt64
        var cpu: Double
        /// Bytes a second written to disk.
        var writes: UInt64
        /// Its processes, most memory first, at most `OrcaMonitorSampler.keptProcesses`.
        var processes: [Process]
    }

    var at: Date
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    var swapUsed: UInt64
    /// The whole processor, 0…100.
    var cpu: Double
    var coresBusy: Int
    var cores: Int
    /// The graphics chip, 0…100; nil where the Mac doesn't say.
    var gpu: Double?
    var thermal: ProcessInfo.ThermalState
    var diskUsed: UInt64
    var diskTotal: UInt64
    var terminals: [Terminal]
    /// The biggest and busiest processes outside every Wex terminal.
    var outside: [Process]
    /// Bytes a second all of them write.
    var outsideWrites: UInt64
    /// Every process in a Wex terminal, and its terminal's pane.
    var wexPids: [pid_t: UUID] = [:]
}

/// Reads the Mac on one background queue, as cheaply as macOS allows: one read of the process table, one
/// `proc_pid_rusage` per process, a few kernel counters. Nothing here needs root or a private API. Runs
/// only while a Monitor card is open (`OrcaMonitor`).
final class OrcaMonitorSampler: @unchecked Sendable {
    static let keptProcesses = 6
    static let keptOutside = 12
    /// How long the disk's used space is kept before it's read again.
    static let diskEvery: TimeInterval = 60

    private let owner: Int32
    private let client = TmuxClient()
    private var shells: [UUID: [pid_t]] = [:]
    private var lookedUp: Date?
    private var previousAt: UInt64?
    /// Each process's CPU time and bytes written at the last reading.
    private var previous: [pid_t: (cpu: UInt64, writes: UInt64)] = [:]
    private var previousTicks: [UInt32]?
    private var disk: (at: Date, used: UInt64, total: UInt64)?
    private var gpuService: io_service_t = 0

    init(owner: Int32) {
        self.owner = owner
    }

    deinit {
        if gpuService != 0 { IOObjectRelease(gpuService) }
    }

    /// The panes' shells are looked up again at the next reading: one opened or closed.
    func panesChanged() {
        lookedUp = nil
    }

    /// A reading; nil the first time, since processor use needs two.
    func sample() -> OrcaMonitorReading? {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        lookUp()
        let table = Self.processTable()
        var children: [pid_t: [pid_t]] = [:]
        for (pid, parent) in table { children[parent, default: []].append(pid) }

        let elapsed = previousAt.map { now - $0 } ?? 0
        var current: [pid_t: (cpu: UInt64, writes: UInt64)] = [:]
        var inWex = Set<pid_t>()
        var wexPids: [pid_t: UUID] = [:]
        var terminals: [OrcaMonitorReading.Terminal] = []
        for (pane, roots) in shells {
            var processes: [OrcaMonitorReading.Process] = []
            for pid in PaneResourceSampler.tree(roots, children: children) {
                inWex.insert(pid)
                wexPids[pid] = pane
                guard let process = process(pid, elapsed: elapsed, into: &current) else { continue }
                processes.append(process)
            }
            terminals.append(.init(
                pane: pane,
                memory: processes.reduce(0) { $0 + $1.memory },
                cpu: processes.reduce(0) { $0 + $1.cpu },
                writes: processes.reduce(0) { $0 + $1.writes },
                processes: Self.top(processes, Self.keptProcesses)))
        }
        var outside: [OrcaMonitorReading.Process] = []
        for (pid, _) in table where !inWex.contains(pid) {
            guard let process = process(pid, elapsed: elapsed, into: &current) else { continue }
            outside.append(process)
        }
        previous = current
        defer { previousAt = now }

        let processor = Self.processor(previous: previousTicks)
        previousTicks = processor.ticks
        guard previousAt != nil, let busy = processor.busy else { return nil }
        let memory = Self.memory()
        let disk = diskSpace()
        return OrcaMonitorReading(
            at: Date(), memoryUsed: memory, memoryTotal: ProcessInfo.processInfo.physicalMemory,
            swapUsed: Self.swapUsed(), cpu: busy.whole, coresBusy: busy.cores, cores: processor.ticks.count / Int(CPU_STATE_MAX),
            gpu: gpuBusy(), thermal: ProcessInfo.processInfo.thermalState,
            diskUsed: disk.used, diskTotal: disk.total,
            terminals: terminals.sorted { $0.memory > $1.memory },
            outside: Self.top(outside, Self.keptOutside),
            outsideWrites: outside.reduce(0) { $0 + $1.writes },
            wexPids: wexPids)
    }

    /// The biggest by memory, then the busiest not among them, named: naming is a call per process.
    private static func top(_ processes: [OrcaMonitorReading.Process], _ count: Int) -> [OrcaMonitorReading.Process] {
        let big = processes.sorted { $0.memory > $1.memory }.prefix(count)
        let busy = processes.sorted { $0.cpu > $1.cpu }.prefix(count / 2).filter { p in !big.contains { $0.pid == p.pid } }
        let writers = processes.sorted { $0.writes > $1.writes }.prefix(2)
            .filter { p in p.writes > 0 && !big.contains { $0.pid == p.pid } && !busy.contains { $0.pid == p.pid } }
        return (Array(big) + busy + writers).map { var p = $0; p.name = name($0.pid); return p }
    }

    private func process(
        _ pid: pid_t, elapsed: UInt64, into current: inout [pid_t: (cpu: UInt64, writes: UInt64)]
    ) -> OrcaMonitorReading.Process? {
        guard let usage = Self.usage(pid) else { return nil }
        current[pid] = (usage.cpu, usage.writes)
        let before = previous[pid]
        let cpu = elapsed > 0 ? Double(usage.cpu - min(usage.cpu, before?.cpu ?? usage.cpu)) / Double(elapsed) * 100 : 0
        let wrote = usage.writes - min(usage.writes, before?.writes ?? usage.writes)
        let writes = elapsed > 0 ? UInt64(Double(wrote) / (Double(elapsed) / 1e9)) : 0
        return .init(pid: pid, memory: usage.memory, cpu: cpu, writes: writes)
    }

    /// Wex's panes and their shells, from tmux, only when one is missing or gone: tmux is a process to
    /// start, the dearest thing a reading could do.
    private func lookUp() {
        let gone = shells.values.contains { !$0.allSatisfy(ProcessLiveness.isAlive) }
        if !gone, let lookedUp, Date().timeIntervalSince(lookedUp) < 30 { return }
        lookedUp = Date()
        guard let output = client.run(["list-panes", "-a", "-F", PaneResourceSampler.paneFormat]) else { return }
        shells = PaneResourceSampler.shells(output, owner: owner)
    }

    /// Every process and its parent, from one read of the process table.
    static func processTable() -> [(pid: pid_t, parent: pid_t)] {
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0 else { return [] }
        size += size / 4 + 64 * MemoryLayout<kinfo_proc>.stride
        var table = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&name, 3, &table, &size, nil, 0) == 0 else { return [] }
        return table.prefix(size / MemoryLayout<kinfo_proc>.stride)
            .filter { $0.kp_proc.p_pid > 0 }
            .map { ($0.kp_proc.p_pid, $0.kp_eproc.e_ppid) }
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// A process's CPU time in nanoseconds, memory footprint and bytes written; nil when it's gone or
    /// not ours to read.
    static func usage(_ pid: pid_t) -> (cpu: UInt64, memory: UInt64, writes: UInt64)? {
        var info = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard status == 0 else { return nil }
        let ticks = info.ri_user_time + info.ri_system_time
        let cpu = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
        return (cpu, info.ri_phys_footprint, info.ri_diskio_byteswritten)
    }

    static func name(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 64)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : "process \(pid)"
    }

    /// Memory in use as Activity Monitor counts it: apps' memory, wired and compressed.
    static func memory() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let page = UInt64(vm_kernel_page_size)
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    static func swapUsed() -> UInt64 {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return 0 }
        return swap.xsu_used
    }

    /// Each core's ticks (user, system, idle, nice), and how busy the processor was since `previous`:
    /// the whole, and how many cores were more than half busy.
    static func processor(previous: [UInt32]?) -> (ticks: [UInt32], busy: (whole: Double, cores: Int)?) {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return ([], nil) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let ticks = (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
        guard let previous, previous.count == ticks.count else { return (ticks, nil) }
        var used: UInt64 = 0
        var all: UInt64 = 0
        var cores = 0
        for core in 0..<Int(count) {
            let base = core * Int(CPU_STATE_MAX)
            func delta(_ state: Int32) -> UInt64 { UInt64(ticks[base + Int(state)] &- previous[base + Int(state)]) }
            let busy = delta(CPU_STATE_USER) + delta(CPU_STATE_SYSTEM) + delta(CPU_STATE_NICE)
            let total = busy + delta(CPU_STATE_IDLE)
            used += busy
            all += total
            if total > 0, busy * 2 > total { cores += 1 }
        }
        return (ticks, (all > 0 ? Double(used) / Double(all) * 100 : 0, cores))
    }

    /// The graphics chip's use, as the GPU driver reports it to anyone (Activity Monitor's GPU History).
    private func gpuBusy() -> Double? {
        if gpuService == 0 {
            gpuService = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
            if gpuService == 0 { return nil }
        }
        guard let stats = IORegistryEntryCreateCFProperty(gpuService, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any],
              let busy = (stats["Device Utilization %"] ?? stats["GPU Activity(%)"]) as? NSNumber else { return nil }
        return busy.doubleValue
    }

    private func diskSpace() -> (used: UInt64, total: UInt64) {
        if let disk, Date().timeIntervalSince(disk.at) < Self.diskEvery { return (disk.used, disk.total) }
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let total = UInt64(max(0, values?.volumeTotalCapacity ?? 0))
        let free = UInt64(max(0, values?.volumeAvailableCapacityForImportantUsage ?? 0))
        disk = (Date(), total - min(total, free), total)
        return (total - min(total, free), total)
    }
}
#endif
