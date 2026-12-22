#if os(macOS)
import Foundation

/// Codex's and Gemini's own 5-hour and weekly limits, for the usage panel. Codex writes its limits
/// into its session files; Gemini's CLI (`agy`) reports them with `agy usage --json`.
@MainActor
final class AgentLimits: ObservableObject {
    /// One limit: the share used, 0 to 100, and when it resets.
    struct Window: Equatable {
        var percent: Double
        var resetsAt: Date?
    }

    struct Pair: Equatable {
        var fiveHour: Window?
        var week: Window?
    }

    static let shared = AgentLimits()
    static let soonest: TimeInterval = 60
    /// Where Homebrew and Antigravity's installer put `agy`; the app's own PATH has neither.
    nonisolated static let agyPlaces = ["/opt/homebrew/bin/agy", "/usr/local/bin/agy", "~/.local/bin/agy"]

    @Published private(set) var codex: Pair?
    @Published private(set) var gemini: Pair?
    /// Codex's weekly tokens by model, weighted like a bill: cached input counts a tenth.
    @Published private(set) var codexModels: [String: Double] = [:]
    private var reading = false
    private var lastRead: Date?

    func refresh() {
        if reading || lastRead.map({ Date().timeIntervalSince($0) < Self.soonest }) == true { return }
        reading = true
        lastRead = Date()
        Task {
            async let codex = Task.detached(priority: .utility) { Self.readCodex() }.value
            async let gemini = Task.detached(priority: .utility) { Self.readGemini() }.value
            let (readCodex, readGemini) = await (codex, gemini)
            let since = (readCodex?.week?.resetsAt ?? self.codex?.week?.resetsAt ?? Date()).addingTimeInterval(-Self.week)
            let models = await Task.detached(priority: .utility) { Self.readCodexModels(since: since) }.value
            reading = false
            if models != codexModels { codexModels = models }
            if let readCodex, readCodex != self.codex { self.codex = readCodex }
            if let readGemini, readGemini != self.gemini { self.gemini = readGemini }
        }
    }

    // MARK: Codex

    /// The last limits in Codex's newest session file, from the last few days' folders.
    nonisolated static func readCodex(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Pair? {
        let files = FileManager.default
        let root = home.appendingPathComponent(".codex/sessions")
        func children(_ url: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        var days: [URL] = []
        for year in children(root) {
            for month in children(year) {
                days += children(month).prefix(3)
                if days.count >= 3 { break }
            }
            if days.count >= 3 { break }
        }
        let newest = days.prefix(3).flatMap { children($0) }
            .filter { $0.pathExtension == "jsonl" }
            .max { modified($0) < modified($1) }
        guard let newest, let handle = try? FileHandle(forReadingFrom: newest) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 512_000 ? size - 512_000 : 0)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline).reversed() where line.contains("\"rate_limits\"") {
            if let pair = codex(line: String(line)) { return pair }
        }
        return nil
    }

    nonisolated static let week: TimeInterval = 7 * 24 * 3600

    /// Every session file written since the week began, added up by model.
    nonisolated static func readCodexModels(
        since: Date, home: URL = FileManager.default.homeDirectoryForCurrentUser, ledger: UsageLedger = OrcaUsage.codexLedger
    ) -> [String: Double] {
        var totals = codexModels(lines: [], since: since, runs: ledger.runs())
        let files = FileManager.default
        guard let walk = files.enumerator(at: home.appendingPathComponent(".codex/sessions"),
                                          includingPropertiesForKeys: [.contentModificationDateKey]) else { return totals }
        for case let url as URL in walk where url.pathExtension == "jsonl" && modified(url) >= since {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for (model, tokens) in codexModels(lines: text.split(whereSeparator: \.isNewline), since: since) {
                totals[model, default: 0] += tokens
            }
        }
        return totals
    }

    /// A session's turns: each `turn_context` names the model, and each `token_count` after it adds
    /// its last call's tokens, from `since` on.
    nonisolated static func codexModels(lines: [Substring], since: Date, runs: [LosttyRun] = []) -> [String: Double] {
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var model: String?
        var totals: [String: Double] = [:]
        for run in runs where run.at >= since {
            for counts in run.tokens.values {
                let weight = codexWeight(input: Double(counts.input), cached: Double(counts.cacheRead), output: Double(counts.output))
                totals["Wex: " + OrcaUsage.name(run.source), default: 0] += weight
            }
        }
        for line in lines {
            let context = line.contains("\"turn_context\"")
            guard context || line.contains("\"last_token_usage\""),
                  let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let payload = entry["payload"] as? [String: Any] else { continue }
            if context {
                model = payload["model"] as? String ?? model
                continue
            }
            guard let model, let stamp = (entry["timestamp"] as? String).flatMap(dates.date(from:)), stamp >= since,
                  let last = (payload["info"] as? [String: Any])?["last_token_usage"] as? [String: Any] else { continue }
            func count(_ key: String) -> Double { (last[key] as? NSNumber)?.doubleValue ?? 0 }
            totals[model, default: 0] += codexWeight(input: count("input_tokens"), cached: count("cached_input_tokens"),
                                                    output: count("output_tokens"))
        }
        return totals
    }

    private nonisolated static func codexWeight(input: Double, cached: Double, output: Double) -> Double {
        input - cached + cached / 10 + output
    }

    private nonisolated static func modified(_ url: URL) -> Date {
        ((try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate) ?? .distantPast
    }

    /// A session file's line: `payload.rate_limits`'s primary (5 hours) and secondary (a week) limits.
    nonisolated static func codex(line: String) -> Pair? {
        guard let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let payload = entry["payload"] as? [String: Any],
              let limits = payload["rate_limits"] as? [String: Any] else { return nil }
        func window(_ key: String) -> Window? {
            guard let limit = limits[key] as? [String: Any], let used = (limit["used_percent"] as? NSNumber)?.doubleValue
            else { return nil }
            let reset = (limit["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return Window(percent: min(max(used, 0), 100), resetsAt: reset)
        }
        let pair = Pair(fiveHour: window("primary"), week: window("secondary"))
        return pair.fiveHour == nil && pair.week == nil ? nil : pair
    }

    // MARK: Gemini

    /// Runs `agy usage --json`; nil when it can't.
    nonisolated static func readGemini() -> Pair? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let agy = agyPlaces.map({ $0.replacingOccurrences(of: "~", with: home) })
            .first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: agy)
        process.arguments = ["usage", "--json"]
        process.currentDirectoryURL = URL(fileURLWithPath: home)
        var environment = ProcessInfo.processInfo.environment
        for key in environment.keys where PaneEnvironment.isOurs(key) { environment[key] = nil }
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: killer)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        guard process.terminationStatus == 0 else { return nil }
        return gemini(json: data)
    }

    /// `agy usage --json`'s Gemini group: each bucket's remaining share turned into the share used.
    nonisolated static func gemini(json data: Data) -> Pair? {
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = answer["command"] as? [String: Any], let body = command["data"] as? [String: Any],
              let groups = body["groups"] as? [[String: Any]],
              let group = groups.first(where: { ($0["name"] as? String)?.hasPrefix("Gemini") == true }),
              let buckets = group["buckets"] as? [[String: Any]] else { return nil }
        let dates = ISO8601DateFormatter()
        func window(_ name: String) -> Window? {
            guard let bucket = buckets.first(where: { $0["window"] as? String == name }),
                  let left = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue else { return nil }
            let reset = (bucket["reset_time"] as? String).flatMap(dates.date(from:))
            return Window(percent: min(max((1 - left) * 100, 0), 100), resetsAt: reset)
        }
        let pair = Pair(fiveHour: window("5h"), week: window("weekly"))
        return pair.fiveHour == nil && pair.week == nil ? nil : pair
    }
}
#endif
