#if os(macOS)
import AppKit

/// Something Claude has going in the background of a pane, for the strip
/// above the bottom bar (PaneTaskStrip).
struct PaneTask: Codable, Equatable, Identifiable, Sendable {
    /// `watch`: a Monitor, waiting for something to happen. `timer`: a
    /// scheduled wakeup or cron. `team`: a Workflow, one row for all its
    /// agents.
    enum Kind: String, Codable, Sendable { case subagent, shell, watch, timer, team }
    enum Status: String, Codable, Sendable { case running, done, failed, stopped }

    let id: String
    let kind: Kind
    /// A subagent's type ("Explore"), or the description Claude gave a
    /// shell ("Start the dev server"), else a name from its command.
    let title: String
    /// A subagent's transcript, a shell's or watcher's output file, or a
    /// team's folder of transcripts; nil when the hook couldn't name it, and
    /// for a timer.
    let path: String?
    /// A timer's next time, and a repeating one's cron schedule and that in
    /// words ("Every 20 minutes").
    var due: Date?
    var cron: String?
    var every: String?
    var status: Status = .running
    /// When Lostty heard it start, and end; set by PaneTasks.
    var started: Date?
    var ended: Date?

    /// Running, with no new output for this long, it may be stuck.
    static let stuckAfter: TimeInterval = 300

    /// How long it has put nothing out, once that's long enough to call it
    /// stuck. A watcher and a timer are meant to be quiet, and one whose
    /// output Lostty can't see (`changed` nil) can't be told.
    nonisolated func stuckFor(changed: Date?, now: Date) -> TimeInterval? {
        guard status == .running, kind != .watch, kind != .timer, let changed else { return nil }
        let quiet = now.timeIntervalSince(max(changed, started ?? changed))
        return quiet >= Self.stuckAfter ? quiet : nil
    }

    /// When a timer next fires: `due`, then by its schedule.
    nonisolated func nextDue(now: Date) -> Date? {
        if let due, due > now { return due }
        return cron.flatMap { CronSchedule($0)?.next(after: now) }
    }

    /// A shell's name from its command, when Claude gave no description:
    /// the command's own words ("install.sh --edition orca"), from the first
    /// step that isn't `cd`, `export` or the like, without variables, the
    /// program's folder or redirections. Nil for an empty command.
    nonisolated static func name(command: String) -> String? {
        let setup: Set<String> = ["cd", "export", "set", "source", ".", "echo", "sleep", "true", "pushd", "unset"]
        let wrappers: Set<String> = ["sudo", "env", "time", "nohup", "exec", "command"]
        let steps = command.components(separatedBy: CharacterSet(charactersIn: ";|&\n")).compactMap { step -> [String]? in
            var words = step.split(whereSeparator: \.isWhitespace).map { bare(String($0)) }.filter { !$0.isEmpty }
            if let redirect = words.firstIndex(where: { $0.contains(">") || $0.contains("<") }) { words.removeSubrange(redirect...) }
            while let first = words.first, wrappers.contains(first) || isAssignment(first) { words.removeFirst() }
            guard let program = words.first, program.contains(where: \.isLetter) else { return nil }
            return words
        }
        guard var words = steps.first(where: { !setup.contains($0[0]) }) ?? steps.first else { return nil }
        words[0] = (words[0] as NSString).lastPathComponent
        return words.joined(separator: " ")
    }

    /// A word without its quotes or parentheses; `${VAR:-default}` as its
    /// default.
    private nonisolated static func bare(_ word: String) -> String {
        var word = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'()"))
        if word.hasPrefix("${"), word.hasSuffix("}"), let dash = word.range(of: ":-") {
            word = String(word[dash.upperBound..<word.index(before: word.endIndex)])
        }
        return word
    }

    private nonisolated static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return false }
        return word[..<equals].allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// `path` when it may be read. It comes from a user var, which anything
    /// printed in a pane can set: only a subagent's transcript or a team's
    /// folder in Claude's own projects folder, or a shell's or watcher's
    /// `tasks/<id>.output` in Claude's temporary folder.
    nonisolated func readablePath(
        home: String = NSHomeDirectory(),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        user: uid_t = getuid()
    ) -> String? {
        guard let path, path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        let file = path as NSString
        let folder = (file.deletingLastPathComponent as NSString).lastPathComponent
        let isClaudes = {
            TranscriptLocation.roots(home: home, environment: environment)
                .contains { root, agent in agent == .claude && path.hasPrefix(root + "/") }
        }
        switch kind {
        case .timer:
            return nil
        case .subagent:
            guard file.pathExtension == "jsonl", file.lastPathComponent.hasPrefix("agent-"), folder == "subagents",
                  isClaudes() else { return nil }
        case .team:
            guard file.lastPathComponent.hasPrefix("wf_"), folder == "workflows", isClaudes() else { return nil }
        case .shell, .watch:
            guard folder == "tasks", file.lastPathComponent == "\(id).output",
                  ["/private/tmp/claude-\(user)/", "/tmp/claude-\(user)/"].contains(where: path.hasPrefix) else { return nil }
        }
        return path
    }
}

/// Each pane's background tasks, oldest first: the newest `limit`. One that
/// finishes or is stopped stays `linger`, then goes; one that failed stays
/// until dismissed, or until a turn Claude began after it failed ends: by
/// then Claude has read the failure. All go when the session ends or the
/// window is cleared.
/// A restart of Lostty hands them on, as Claude works on through it.
@MainActor
final class PaneTasks: ObservableObject {
    static let shared = PaneTasks()
    static let limit = 50
    static let linger: Duration = .seconds(5)

    @Published private(set) var lists: [UUID: [PaneTask]] = [:]
    /// When each pane's last turn ended.
    private var turnEnds: [UUID: Date] = [:]

    func apply(_ event: ClaudeMessage.TaskEvent, to pane: UUID, now: Date = Date()) {
        // A subagent that stopped to wait on its own background command
        // carries on when that ends: it still runs, and keeps its start.
        if case .finished(let id, .done) = event,
           let task = lists[pane]?.first(where: { $0.id == id && $0.status == .running }),
           TaskFeed.waitsOnBackground(task) { return }
        set(pane, Self.updated(lists[pane] ?? [], with: event, now: now))
        switch event {
        case .started(let task): endWhenDue(task, in: pane)
        case .finished(_, .failed): break
        case .finished(let id, _): removeLater(id, from: pane)
        }
    }

    func clear(_ pane: UUID) {
        set(pane, nil)
        turnEnds[pane] = nil
    }

    /// Claude's turn ended with only `alive` still going: any other shown as
    /// running missed its end, so it's done.
    /// A failure from before the turn before it has been read: it goes.
    func settle(_ pane: UUID, alive: Set<String>, now: Date = Date()) {
        for task in lists[pane] ?? [] where task.status == .running && !alive.contains(task.id) {
            apply(.finished(task.id), to: pane, now: now)
        }
        if let previous = turnEnds[pane] {
            set(pane, lists[pane]?.filter { $0.status != .failed || ($0.ended ?? .distantPast) >= previous })
        }
        turnEnds[pane] = now
    }

    /// What was going in each pane when the last Lostty restarted. One whose
    /// output says it ended meanwhile is left out.
    func restore(_ carried: [UUID: [PaneTask]], now: Date = Date()) {
        for (pane, tasks) in carried {
            let tasks = tasks.filter { task in
                switch task.status {
                case .done, .stopped: false
                case .failed: true
                case .running: task.kind == .timer ? task.nextDue(now: now) != nil : !TaskFeed.hasEnded(task)
                }
            }
            set(pane, tasks)
            for task in tasks { endWhenDue(task, in: pane) }
        }
    }

    /// A failed one goes when the owner dismisses it.
    func dismiss(_ id: String, from pane: UUID) {
        set(pane, lists[pane]?.filter { $0.id != id })
    }

    /// Whether anything of the pane's still runs or waits to.
    func hasRunning(_ pane: UUID) -> Bool {
        lists[pane]?.contains { $0.status == .running } == true
    }

    /// A timer that fires once is done when it does: nothing says so.
    private func endWhenDue(_ task: PaneTask, in pane: UUID) {
        guard task.kind == .timer, task.cron == nil, let due = task.due else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, due.timeIntervalSinceNow)))
            guard let self, lists[pane]?.contains(where: { $0.id == task.id && $0.due == due }) == true else { return }
            apply(.finished(task.id), to: pane)
        }
    }

    private func removeLater(_ id: String, from pane: UUID) {
        Task { [weak self] in
            try? await Task.sleep(for: Self.linger)
            guard let self else { return }
            set(pane, lists[pane]?.filter { $0.id != id || ($0.status != .done && $0.status != .stopped) })
        }
    }

    private func set(_ pane: UUID, _ list: [PaneTask]?) {
        let list = list?.isEmpty == true ? nil : list
        if list != lists[pane] { lists[pane] = list }
    }

    /// `list` after `event`: a new task goes last, and the oldest goes past
    /// `limit`. A timer set again, or a task that starts again, keeps its
    /// place. A finished one is marked so.
    nonisolated static func updated(_ list: [PaneTask], with event: ClaudeMessage.TaskEvent, now: Date = Date()) -> [PaneTask] {
        var list = list
        switch event {
        case .started(var task):
            task.started = task.started ?? now
            guard let index = list.firstIndex(where: { $0.id == task.id }) else { return Array((list + [task]).suffix(limit)) }
            if task.kind == .timer || list[index].status != .running { list[index] = task }
        case .finished(let id, let status):
            guard let index = list.firstIndex(where: { $0.id == id && $0.status == .running }) else { return list }
            list[index].status = status
            list[index].ended = now
        }
        return list
    }

    /// The order the strip shows them in: failed ones first, then those that
    /// may be stuck, then the rest, each newest first.
    nonisolated static func ordered(_ list: [PaneTask], stuck: Set<String> = []) -> [PaneTask] {
        let rank = { (task: PaneTask) in task.status == .failed ? 0 : stuck.contains(task.id) ? 1 : 2 }
        return list.enumerated()
            .sorted { a, b in
                rank(a.element) != rank(b.element) ? rank(a.element) < rank(b.element) : a.offset > b.offset
            }
            .map(\.element)
    }
}

/// A cron schedule of five fields, as CronCreate takes it, in local time:
/// numbers, `*`, ranges, steps and lists.
struct CronSchedule {
    private let minutes, hours, days, months, weekdays: Set<Int>
    private let anyDay, anyWeekday: Bool

    init?(_ text: String) {
        let fields = text.split(separator: " ").map(String.init)
        guard fields.count == 5, let minutes = Self.values(fields[0], 0...59), let hours = Self.values(fields[1], 0...23),
              let days = Self.values(fields[2], 1...31), let months = Self.values(fields[3], 1...12),
              let weekdays = Self.values(fields[4], 0...7) else { return nil }
        (self.minutes, self.hours, self.days, self.months) = (minutes, hours, days, months)
        // Sunday is 0 or 7.
        self.weekdays = Set(weekdays.map { $0 % 7 })
        (anyDay, anyWeekday) = (fields[2].hasPrefix("*"), fields[4].hasPrefix("*"))
    }

    private static func values(_ field: String, _ range: ClosedRange<Int>) -> Set<Int>? {
        var out: Set<Int> = []
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            let halves = part.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(halves.count), let step = halves.count == 2 ? Int(halves[1]) : 1, step > 0 else { return nil }
            let ends = halves[0].split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
            let span: ClosedRange<Int>
            if halves[0] == "*" {
                span = range
            } else if ends.count == 1, let only = ends[0], range.contains(only) {
                span = only...(halves.count == 2 ? range.upperBound : only)
            } else if ends.count == 2, let low = ends[0], let high = ends[1], low <= high, range.contains(low), range.contains(high) {
                span = low...high
            } else {
                return nil
            }
            out.formUnion(stride(from: span.lowerBound, through: span.upperBound, by: step))
        }
        return out
    }

    /// The first time it names after `date`, within a year.
    func next(after date: Date, calendar: Calendar = .current) -> Date? {
        let start = calendar.startOfDay(for: date)
        for offset in 0...366 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let parts = calendar.dateComponents([.day, .month, .weekday], from: day)
            guard let dayOfMonth = parts.day, let month = parts.month, let weekday = parts.weekday, months.contains(month) else { continue }
            // With both days named, either one will do.
            let (onDay, onWeekday) = (days.contains(dayOfMonth), weekdays.contains(weekday - 1))
            guard anyDay || anyWeekday ? onDay && onWeekday : onDay || onWeekday else { continue }
            for hour in hours.sorted() {
                for minute in minutes.sorted() {
                    if let time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), time > date { return time }
                }
            }
        }
        return nil
    }
}
#endif
