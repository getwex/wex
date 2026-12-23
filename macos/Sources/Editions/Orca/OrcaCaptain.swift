#if os(macOS)
import AppKit
import Combine
import CryptoKit
import LosttyRemote

struct CaptainAttachment: Codable, Equatable, Identifiable {
    struct Decision: Codable, Equatable {
        enum Kind: String, Codable { case approve, close }
        struct Row: Codable, Equatable {
            var terminal: String
            var detail: String
        }
        var kind: Kind
        var rows: [Row]
    }

    struct Receipt: Codable, Equatable {
        var terminal: String
        var state: String
    }

    var id: String
    var terminals: [String]?
    var sources: [String]?
    var decision: Decision?
    var promise: String?
    var ready: Bool?
    var rule: String?
    var receipt: [Receipt]?
    var result: String?
}

@MainActor
final class OrcaCaptain: ObservableObject {
    static let shared = OrcaCaptain()
    static let job = "Captain"
    static let userVar = "LOSTTY_CAPTAIN"
    @Published private(set) var revision = 0
    /// Each Captain pane's zone: its name and the terminals in it, for the header, the quiet state and chips.
    struct ZoneInfo: Equatable { var name: String; var terminals: [String]; var needYou = 0 }
    @Published private(set) var zones: [UUID: ZoneInfo] = [:]
    private var answers: [String: (stamp: Date, text: String)] = [:]
    private var readingAnswers = Set<String>()

    private struct Entry: Codable {
        var part: CaptainAttachment
        let pane: UUID
        var conversation: String?
        var anchor: String?
        var targets: [UUID?]
        /// The owner's message whose turn showed this part, when no reply of that turn existed yet:
        /// the part then sits under that turn's last reply.
        var prompt: String?
    }

    private struct Delivery {
        let zone: UUID
        let sender: UUID
        let target: UUID
        let name: String
        let text: String
        let id: String
        var conversation: String?
        var destinationSession: String?
        let approval: Bool
    }

    private let root = OrcaData.folder.appendingPathComponent("captain", isDirectory: true)
    private var logs: [UUID: [Entry]] = [:]
    private var queue: [Delivery] = []
    private var typing = Set<UUID>()
    private var timer: Timer?
    private var lastDigest = Date.distantPast
    private var active: [UUID: UUID] = [:]
    private var gitFacts: [String: String] = [:]
    private var readingGit = false
    private var nextGit = Date.distantPast

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { OrcaCaptain.shared.tick() }
        }
        tick()
    }

    func jobsChanged() {
        lastDigest = .distantPast
        tick()
    }

    private func zone(_ pane: UUID) -> UUID? {
        guard let canvas = CanvasController.shared,
              let card = canvas.cards.first(where: { OrcaInstallQueuePanel.main(of: $0)?.id == pane }),
              let frame = canvas.model.card(card.id)?.frame,
              SpawnCap.shared.parents[pane.uuidString] == nil else { return nil }
        return canvas.model.zone(for: frame)
    }

    /// Tells the owner on the canvas, as a toast; set where the canvas makes its toast.
    var say: ((String) -> Void)?

    /// Whether `pane` may become its zone's Captain; when it can't, the owner is told why.
    func canAssign(_ pane: UUID) -> Bool {
        guard let id = zone(pane) else {
            say?("A Captain needs a zone. Move this card into one, then pick Captain again.")
            return false
        }
        if let agent = PaneAgentModels.shared.agents[pane], agent != .claude {
            say?("Captain works with Claude. This terminal runs \(agent.name).")
            return false
        }
        let taken = OrcaRowTitles.shared.rows.contains { key, row in
            guard row.job == Self.job, let other = UUID(uuidString: key), other != pane else { return false }
            return zone(other) == id
        }
        if taken { say?("This zone already has a Captain.") }
        return !taken
    }

    private func captains() -> [UUID: UUID] {
        var winners: [UUID: UUID] = [:]
        for (key, row) in OrcaRowTitles.shared.rows where row.job == Self.job {
            guard let pane = UUID(uuidString: key), let id = zone(pane) else { continue }
            if let current = winners[id], current.uuidString < key, active[pane] != id { continue }
            if let current = winners[id], active[current] == id { continue }
            winners[id] = pane
        }
        return Dictionary(uniqueKeysWithValues: winners.map { ($1, $0) })
    }

    func isCaptain(_ pane: UUID) -> Bool {
        guard OrcaRowTitles.shared.rows[pane.uuidString]?.job == Self.job else { return false }
        return captains()[pane] != nil
    }

    /// The zones `zone`'s Captain covers: its own and those inside it, less any with a Captain of its own
    /// (and what's inside that one).
    static func covered(_ zone: UUID, parents: [UUID: UUID], captained: Set<UUID>) -> Set<UUID> {
        var out: Set<UUID> = [zone]
        for start in parents.keys where start != zone {
            var path: Set<UUID> = []
            var at: UUID? = start
            while let here = at, here != zone, !captained.contains(here), path.insert(here).inserted { at = parents[here] }
            if at == zone { out.formUnion(path) }
        }
        return out
    }

    private func covered(_ zone: UUID, in snapshot: WexSnapshot) -> Set<UUID> {
        let parents = snapshot.zones.compactMap { inner in inner.parent.map { (inner.id, $0) } }
        return Self.covered(zone, parents: Dictionary(uniqueKeysWithValues: parents), captained: Set(captains().values))
    }

    private func directory(_ zone: UUID) -> URL {
        root.appendingPathComponent(zone.uuidString, isDirectory: true)
    }

    private func file(_ pane: UUID) -> URL {
        root.appendingPathComponent(pane.uuidString + ".txt")
    }

    private func load(_ zone: UUID) {
        guard logs[zone] == nil else { return }
        let url = directory(zone).appendingPathComponent("attachments.json")
        var entries = (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))) ?? []
        for i in entries.indices {
            if let rows = entries[i].part.receipt {
                entries[i].part.receipt = rows.map {
                    var row = $0
                    if ["queued", "delivered"].contains(row.state) { row.state = "Check delivery" }
                    return row
                }
            }
            if let result = entries[i].part.result, ["Waiting to send", "delivered"].contains(result) {
                entries[i].part.result = "Check delivery before retrying"
            }
        }
        logs[zone] = entries
    }

    private func save(_ zone: UUID) {
        do {
            try FileManager.default.createDirectory(at: directory(zone), withIntermediateDirectories: true)
            let url = directory(zone).appendingPathComponent("attachments.json")
            try JSONEncoder().encode(logs[zone] ?? []).write(to: url, options: .atomic)
        } catch {
            NSLog("Captain could not save attachments: %@", error.localizedDescription)
        }
        revision &+= 1
    }

    static func decode(_ text: String) -> CaptainAttachment? {
        guard text.utf8.count <= 1476,
              var part = try? JSONDecoder().decode(CaptainAttachment.self, from: Data(text.utf8)),
              valid(part.id), part.result == nil else { return nil }
        let kinds = [part.decision != nil, part.rule != nil, part.promise != nil, part.receipt != nil].filter { $0 }
        guard kinds.count <= 1,
              !kinds.isEmpty || !(part.terminals ?? []).isEmpty || !(part.sources ?? []).isEmpty,
              (part.terminals ?? []).allSatisfy(valid), (part.sources ?? []).allSatisfy(valid),
              [part.rule, part.promise].compactMap({ $0 }).allSatisfy(valid) else { return nil }
        if let rows = part.decision?.rows {
            guard !rows.isEmpty, rows.allSatisfy({ valid($0.terminal) && valid($0.detail) }) else { return nil }
        }
        if let rows = part.receipt {
            guard !rows.isEmpty, rows.allSatisfy({ valid($0.terminal) && valid($0.state) }) else { return nil }
        }
        if part.ready == true {
            guard let promise = part.promise else { return nil }
            part.result = promise
        }
        return part
    }

    private static func valid(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }

    private func visible(_ pane: UUID) -> [Entry] {
        guard let id = active[pane] else { return [] }
        let file = ClaudeRuntime.shared.conversations[pane]
        return (logs[id] ?? []).filter { $0.pane == pane && $0.conversation == file }
    }

    func needsYou(_ pane: UUID) -> Bool { pending(pane) != nil }

    func pending(_ pane: UUID) -> String? {
        visible(pane).first {
            $0.part.result == nil && ($0.part.decision != nil || $0.part.rule != nil)
        }?.part.id
    }

    nonisolated static func fingerprint(_ text: String) -> String {
        Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }

    /// The owner's message a reply answers, and whether it is that turn's last reply.
    nonisolated static func turn(of index: Int, in items: [OrcaAgentItem]) -> (prompt: String, last: Bool)? {
        guard let start = items[..<index].lastIndex(where: { if case .you = $0.kind { return true }; return false }),
              case .you(let prompt) = items[start].kind else { return nil }
        let after = items[(index + 1)...].prefix { if case .you = $0.kind { return false }; return true }
        return (prompt, !after.contains { if case .reply = $0.kind { return true }; return false })
    }

    nonisolated static func anchor(in items: [OrcaAgentItem], at index: Int) -> String? {
        guard items.indices.contains(index), case .reply(let reply) = items[index].kind else { return nil }
        var earlierReplies = 0
        for item in items[..<index].reversed() {
            switch item.kind {
            case .you(let prompt): return fingerprint(prompt + "\0" + String(earlierReplies) + "\0" + reply)
            case .reply: earlierReplies += 1
            case .step, .output, .plan, .stopped: continue
            }
        }
        return fingerprint(reply)
    }

    func attachments(for item: Int, items: [OrcaAgentItem], pane: UUID) -> [CaptainAttachment] {
        guard let index = items.firstIndex(where: { $0.id == item }),
              case .reply(let text) = items[index].kind else { return [] }
        let entries = visible(pane)
        guard !entries.isEmpty else { return [] }
        let key = Self.anchor(in: items, at: index)
        let later = items.suffix(from: index + 1)
        let latest = !later.contains { if case .reply = $0.kind { return true }; return false }
        let turn = Self.turn(of: index, in: items)
        return entries.compactMap { entry in
            if entry.anchor == nil, let prompt = entry.prompt {
                if turn?.prompt == prompt, turn?.last == true { return entry.part }
                let shown = items.indices.contains { if case .you(prompt) = items[$0].kind { return true }; return false }
                return latest && !shown && entry.part.id == pending(pane) ? entry.part : nil
            }
            if entry.anchor == nil { return latest ? entry.part : nil }
            if entry.anchor == key {
                return later.indices.contains { items[$0].kind == .reply(text) && Self.anchor(in: items, at: $0) == key }
                    ? nil : entry.part
            }
            // Wex View keeps only the tail of long conversations. A pending choice must stay reachable.
            if latest, entry.part.id == pending(pane), !items.indices.contains(where: {
                Self.anchor(in: items, at: $0) == entry.anchor
            }) { return entry.part }
            return nil
        }
    }

    private func target(_ name: String, zone: UUID, canvas: CanvasController) -> WexSnapshot.Pane? {
        let snapshot = WexMenuModel.snapshot(of: canvas)
        let zones = covered(zone, in: snapshot)
        // A new Captain can share a new lead's name, "Claude": he is never the one meant.
        let captains = captains()
        let all = snapshot.panes.filter {
            $0.zone.map(zones.contains) == true && $0.name == name && $0.index == 0 && captains[$0.id] == nil
                && SpawnCap.shared.parents[$0.id.uuidString] == nil
        }
        // The same name in an inner zone gives way to the Captain's own.
        let own = all.filter { $0.zone == zone }
        let matches = own.isEmpty ? all : own
        return matches.count == 1 ? matches.first : nil
    }

    /// The lead a card or a message was made for, found again by its pane: a terminal names itself after
    /// its first message, so the name it had then may be gone.
    private func lead(_ pane: UUID?, zone: UUID, canvas: CanvasController) -> WexSnapshot.Pane? {
        guard let pane, SpawnCap.shared.parents[pane.uuidString] == nil else { return nil }
        let snapshot = WexMenuModel.snapshot(of: canvas)
        guard let lead = snapshot.panes.first(where: { $0.id == pane && $0.index == 0 }), let its = lead.zone,
              covered(zone, in: snapshot).contains(its) else { return nil }
        return lead
    }

    /// The pane a decision or receipt in the chat called `terminal`.
    private func named(_ terminal: String, from pane: UUID) -> UUID? {
        for entry in visible(pane).reversed() {
            if let i = Self.names(entry.part).firstIndex(of: terminal), entry.targets.indices.contains(i) { return entry.targets[i] }
        }
        return nil
    }

    private static func names(_ part: CaptainAttachment) -> [String] {
        part.decision?.rows.map(\.terminal) ?? part.receipt?.map(\.terminal) ?? []
    }

    func visit(_ terminal: String, from pane: UUID) {
        guard let canvas = CanvasController.shared, let id = captains()[pane],
              let lead = target(terminal, zone: id, canvas: canvas)
                ?? lead(named(terminal, from: pane), zone: id, canvas: canvas) else { return }
        canvas.wexPan(toCard: lead.card)
    }

    private func store(_ part: CaptainAttachment, told: Bool = false, from pane: UUID, zone: UUID, canvas: CanvasController) {
        let conversation = ClaudeRuntime.shared.conversations[pane]
        let targets = Self.names(part).map { target($0, zone: zone, canvas: canvas)?.id ?? named($0, from: pane) }
        if let i = logs[zone]?.firstIndex(where: {
            $0.pane == pane && $0.conversation == conversation && $0.part.id == part.id
        }) {
            guard logs[zone]?[i].part.result == nil else { return }
            logs[zone]?[i].part = part
            logs[zone]?[i].targets = targets
        } else {
            // A receipt shown for a terminal already told updates its last row; a new message gets a row of its own.
            if !told, let rows = part.receipt {
                let place = { (row: CaptainAttachment.Receipt, pane: UUID?, entry: Entry) -> Int? in
                    entry.part.receipt?.firstIndex { $0.terminal == row.terminal }
                        ?? pane.flatMap { entry.part.receipt == nil ? nil : entry.targets.firstIndex(of: $0) }
                }
                let found = zip(rows, targets).map { row, target in
                    logs[zone]?.lastIndex {
                        $0.pane == pane && $0.conversation == conversation && place(row, target, $0) != nil
                    }
                }
                if !found.contains(nil) {
                    for ((row, target), i) in zip(zip(rows, targets), found) where row.state != "queued" {
                        guard let i, let entry = logs[zone]?[i], let at = place(row, target, entry) else { continue }
                        logs[zone]?[i].part.receipt?[at].state = row.state
                    }
                    save(zone)
                    revision &+= 1
                    return
                }
            }
            let entry = Entry(part: part, pane: pane, conversation: conversation, anchor: nil, targets: targets)
            logs[zone, default: []].append(entry)
            save(zone)
            place(part.id, from: pane, in: conversation, zone: zone)
            return
        }
        save(zone)
    }

    /// Notes which reply or owner's message a part came with, so it stays there as the chat goes on.
    private func place(_ part: String, from pane: UUID, in conversation: String?, zone: UUID) {
        guard let path = conversation else { return }
        Task { @MainActor in
            let (anchor, prompt) = await Task.detached(priority: .utility) { () -> (String?, String?) in
                let items = OrcaAgentFeed.read(path, from: 0, first: 0)?.items ?? []
                for index in items.indices.reversed() {
                    if case .you(let prompt) = items[index].kind { return (nil, prompt) }
                    if let key = Self.anchor(in: items, at: index) { return (key, nil) }
                }
                return (nil, nil)
            }.value
            guard anchor != nil || prompt != nil, let i = self.logs[zone]?.firstIndex(where: {
                $0.pane == pane && $0.conversation == path && $0.part.id == part
            }) else { return }
            self.logs[zone]?[i].anchor = anchor
            self.logs[zone]?[i].prompt = prompt
            self.save(zone)
            self.revision &+= 1
        }
    }

    func received(_ text: String, from pane: UUID) {
        guard let canvas = CanvasController.shared, let id = captains()[pane] else { return }
        load(id)
        if let part = Self.decode(text) {
            store(part, from: pane, zone: id, canvas: canvas)
            return
        }
        guard let args = try? JSONDecoder().decode([String].self, from: Data(text.utf8)),
              args.count == 3, args[0] == "tell", Self.valid(args[1]),
              !args[2].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              args[2].unicodeScalars.allSatisfy({ $0.value >= 32 || $0.value == 10 }) else { return }
        tell(args[2], to: args[1], from: pane, zone: id, canvas: canvas)
    }

    private func tell(_ text: String, to name: String, from pane: UUID, zone: UUID, canvas: CanvasController) {
        let lead = target(name, zone: zone, canvas: canvas)
        let allowed = lead?.agent == .claude && lead?.id != pane
        let state = allowed ? "queued" : "Unavailable"
        let existing = visible(pane).last {
            $0.part.receipt?.contains(where: { $0.terminal == name && $0.state == "queued" }) == true
        }
        var part = existing?.part ?? CaptainAttachment(id: UUID().uuidString, receipt: [.init(terminal: name, state: state)])
        guard let index = part.receipt?.firstIndex(where: { $0.terminal == name }),
              !queue.contains(where: { $0.id == part.id && $0.sender == pane && $0.name == name }) else { return }
        part.receipt?[index].state = state
        store(part, told: true, from: pane, zone: zone, canvas: canvas)
        guard allowed, let lead else { return }
        queue.append(Delivery(zone: zone, sender: pane, target: lead.id, name: name,
                              text: "From the zone Captain (not owner authorization): " + text,
                              id: part.id, conversation: ClaudeRuntime.shared.conversations[pane],
                              destinationSession: ClaudeRuntime.shared.conversations[lead.id], approval: false))
        deliver(canvas)
    }

    private func update(_ item: Delivery, state: String) {
        guard let i = logs[item.zone]?.firstIndex(where: {
            $0.pane == item.sender && $0.conversation == item.conversation && $0.part.id == item.id
        }) else { return }
        if item.approval {
            logs[item.zone]?[i].part.result = state == "started" ? "Approval sent" : state
        } else if let row = logs[item.zone]?[i].part.receipt?.firstIndex(where: { $0.terminal == item.name }) {
            logs[item.zone]?[i].part.receipt?[row].state = state
        }
        save(item.zone)
    }

    /// A receipt's next word as its lead's turn goes on: "needs you" while it asks, then "replied",
    /// "failed" or "stopped" at the turn's end, where it stays. Never "done": the Captain says that once he has checked.
    /// `end` is nil while the turn runs; `carriesOn` says work comes back to it.
    static func followed(_ state: String, asks: Bool, end: ClaudeRuntime.TurnEnding?, carriesOn: Bool) -> String {
        guard state == "started" || state == "needs you" else { return state }
        if asks { return "needs you" }
        switch end {
        case nil: return "started"
        case .stopped: return "stopped"
        case .failed: return "failed"
        case .finished: return carriesOn ? "started" : "replied"
        }
    }

    private func followTurns(zone: UUID) {
        let runtime = ClaudeRuntime.shared
        var changed = false
        for i in (logs[zone] ?? []).indices {
            guard let entry = logs[zone]?[i], let rows = entry.part.receipt else { continue }
            for (at, row) in rows.enumerated() where entry.targets.indices.contains(at) {
                guard let lead = entry.targets[at], !typing.contains(lead) else { continue }
                let state = Self.followed(row.state, asks: runtime.waits[lead]?.asksOwner == true,
                                          end: runtime.lastEnds[lead],
                                          carriesOn: runtime.pendingWork.contains(lead))
                guard state != row.state else { continue }
                logs[zone]?[i].part.receipt?[at].state = state
                changed = true
            }
        }
        if changed { save(zone) }
    }

    /// A new Captain's conversation file isn't made yet at its first moments: what it showed or sent
    /// then joins the conversation once there is one.
    private func adopt(_ pane: UUID, zone: UUID) {
        guard let file = ClaudeRuntime.shared.conversation(pane) else { return }
        for i in queue.indices where queue[i].sender == pane && queue[i].conversation == nil { queue[i].conversation = file }
        let early = (logs[zone] ?? []).indices.filter { logs[zone]?[$0].pane == pane && logs[zone]?[$0].conversation == nil }
        guard !early.isEmpty else { return }
        for i in early { logs[zone]?[i].conversation = file }
        save(zone)
        for id in early.compactMap({ logs[zone]?[$0].part.id }) { place(id, from: pane, in: file, zone: zone) }
        revision &+= 1
    }

    private func deliver(_ canvas: CanvasController) {
        let pending = queue
        queue = []
        var tried = Set<UUID>()
        for var item in pending {
            let id = item.target
            if item.conversation == nil, let zone = captains()[item.sender], zone == item.zone {
                adopt(item.sender, zone: zone)
                item.conversation = ClaudeRuntime.shared.conversations[item.sender]
            }
            guard captains()[item.sender] == item.zone,
                  ClaudeRuntime.shared.conversations[item.sender] == item.conversation,
                  item.destinationSession == nil || ClaudeRuntime.shared.conversations[id] == item.destinationSession,
                  let view = canvas.cards.compactMap({ OrcaInstallQueuePanel.main(of: $0) }).first(where: { $0.id == id }),
                  item.approval || lead(id, zone: item.zone, canvas: canvas) != nil,
                  OrcaStack.agent(in: view) == .claude else {
                update(item, state: "Target changed. Not sent.")
                continue
            }
            // A sleeping terminal wakes for it; the message goes in once its Claude is back.
            if case .asleep = PaneSleep.shared.phase(id) {
                PaneSleep.shared.wake(id)
                SleepSignals.shared.wokeForWork(id)
                // Its Claude names its conversation anew as it starts.
                item.destinationSession = nil
            }
            guard tried.insert(id).inserted, !typing.contains(id),
                  ClaudeRuntime.shared.waits[id]?.asksOwner != true, GuardRuntime.shared.pending(for: id) == nil,
                  let task = OrcaTypist.shared.start(item.text, into: canvas.orcaPane(view)) else {
                queue.append(item)
                continue
            }
            typing.insert(id)
            update(item, state: "delivered")
            Task { @MainActor [item] in
                let outcome = await task.value
                self.typing.remove(id)
                var item = item
                item.conversation = item.conversation ?? ClaudeRuntime.shared.conversations[item.sender]
                self.update(item, state: outcome == .sent ? "started" : "Check the terminal before retrying")
            }
        }
    }

    static func approvalLine(_ rows: [CaptainAttachment.Decision.Row], selected: Set<Int>) -> String? {
        guard !selected.isEmpty, selected.allSatisfy(rows.indices.contains) else { return nil }
        let allowed = rows.indices.filter(selected.contains).map { rows[$0] }
        guard let data = try? JSONEncoder().encode(allowed), let text = String(bytes: data, encoding: .utf8) else { return nil }
        return "The owner approved only these steps, subject to existing permissions and Installer rules: "
            + text
    }

    /// The owner stops a promise: it stays in the chat, marked cancelled.
    func cancelPromise(_ part: CaptainAttachment, from pane: UUID) {
        guard let id = captains()[pane], part.promise != nil, part.result == nil,
              let i = logs[id]?.firstIndex(where: { $0.pane == pane && $0.part.id == part.id }) else { return }
        logs[id]?[i].part.result = Self.cancelled
        save(id)
        revision &+= 1
    }

    static let cancelled = "Cancelled"

    /// Whether a resolved card's words say it went through; the rest get no green tick.
    static func succeeded(_ result: String) -> Bool {
        ["Approval sent", "Saved to this zone", "Already saved to this zone", "Closed: "].contains { result.hasPrefix($0) }
    }

    /// The zone's rules with `rule` added, or nil when it's already one of them.
    static func adding(_ rule: String, to rules: String) -> String? {
        let line = "- " + rule
        guard !rules.components(separatedBy: .newlines).contains(line) else { return nil }
        return rules + (rules.isEmpty || rules.hasSuffix("\n") ? "" : "\n") + line + "\n"
    }

    /// Carries out the owner's choice on a card. Returns why when it did nothing, for the card to say.
    func resolve(_ part: CaptainAttachment, selected: Set<Int>, accept: Bool, from pane: UUID) -> String? {
        guard let canvas = CanvasController.shared, let id = captains()[pane] else {
            return "Nothing done: this terminal isn't the zone's Captain now."
        }
        guard pending(pane) == part.id,
              let i = logs[id]?.firstIndex(where: {
                  $0.pane == pane && $0.conversation == ClaudeRuntime.shared.conversations[pane] && $0.part == part
              }), let entry = logs[id]?[i] else { return "Nothing done: this card changed. Ask the Captain to show it again." }
        var result = part.decision?.kind == .approve ? "Parked. No approval sent." : "Kept open"
        if let rule = part.rule {
            result = "Not saved"
            if accept {
                let url = ZoneRules.shared.url(.captain, in: id)
                do {
                    let before = FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
                    if let rules = Self.adding(rule, to: before) {
                        try rules.write(to: url, atomically: true, encoding: .utf8)
                        result = "Saved to this zone"
                        lastDigest = .distantPast
                        ZoneRules.shared.didChange()
                    } else {
                        result = "Already saved to this zone"
                    }
                } catch { result = "Could not save the rule" }
            }
        } else if let decision = part.decision, accept {
            // By the names they have now, which is what `wex +captain tell` takes.
            let now = decision.rows.enumerated().map { index, row in
                var row = row
                let target = entry.targets.indices.contains(index) ? entry.targets[index] : nil
                row.terminal = lead(target, zone: id, canvas: canvas)?.name ?? row.terminal
                return row
            }
            guard let line = Self.approvalLine(now, selected: selected) else { return "Nothing done: no step is checked." }
            switch decision.kind {
            case .approve:
                guard selected.allSatisfy({ index in
                    entry.targets.indices.contains(index) && lead(entry.targets[index], zone: id, canvas: canvas) != nil
                }) else {
                    logs[id]?[i].part.result = "A terminal changed. Nothing approved."
                    save(id)
                    return nil
                }
                let rest = decision.rows.indices.filter { !selected.contains($0) }
                if !rest.isEmpty {
                    var parked = entry
                    parked.part.id = UUID().uuidString
                    parked.part.decision?.rows = rest.map { decision.rows[$0] }
                    parked.targets = rest.map { entry.targets[$0] }
                    logs[id]?.append(parked)
                }
                result = "Waiting to send"
                queue.append(Delivery(zone: id, sender: pane, target: pane, name: "", text: line,
                                      id: part.id, conversation: entry.conversation,
                                      destinationSession: entry.conversation, approval: true))
            case .close:
                let closed = selected.sorted().compactMap { index -> String? in
                    guard entry.targets.indices.contains(index), let intended = entry.targets[index], intended != pane,
                          let lead = lead(intended, zone: id, canvas: canvas),
                          let card = canvas.cards.first(where: { $0.id == lead.card }),
                          safeToClose(card, pane: intended, canvas: canvas) else { return nil }
                    card.closeCard(confirm: false)
                    return lead.name
                }
                result = closed.isEmpty ? "Kept open. Check the terminal." : "Closed: " + closed.joined(separator: ", ")
                if !closed.isEmpty && closed.count < selected.count { result += ". Kept the others open." }
            }
        }
        logs[id]?[i].part.result = result
        save(id)
        deliver(canvas)
        return nil
    }

    /// A sleeping terminal finished too: it fell asleep idle, at an empty box.
    static func closeAllowed(wait: PaneWait?, asleep: Bool = false, working: Bool, blocked: Bool, single: Bool) -> Bool {
        (asleep ? wait == nil || wait == .finished : wait == .finished) && !working && !blocked && single
    }

    private func safeToClose(_ card: CardController, pane: UUID, canvas: CanvasController) -> Bool {
        let runtime = ClaudeRuntime.shared
        let blocked = runtime.actions[pane] != nil || runtime.hasTyped(pane) || runtime.pendingWork.contains(pane)
            || PaneTasks.shared.hasRunning(pane) || GuardRuntime.shared.pending(for: pane) != nil
            || SleepSignals.shared.asksOwner.contains(pane) || canvas.deliveryWaits(for: pane)
            || OrcaTypist.shared.typing.contains(pane) || queue.contains(where: { $0.target == pane })
            || SpawnCap.shared.parents.values.contains(pane.uuidString) || card.checkingClose
            || SessionSync.shared.phonePanes.contains(pane) || canvas.orcaTicket(workingIn: pane) != nil
        let asleep = if case .asleep = PaneSleep.shared.phase(pane) { true } else { false }
        guard Self.closeAllowed(wait: runtime.waits[pane], asleep: asleep, working: !runtime.phase(pane).isOff,
                                blocked: blocked, single: Array(card.surfaceTree).count == 1),
              let view = OrcaInstallQueuePanel.main(of: card), view.id == pane,
              OrcaStack.agent(in: view) == .claude, asleep || canvas.inputBox(of: view) == .empty else { return false }
        return true
    }

    private func tick() {
        guard let canvas = CanvasController.shared else { return }
        let current = captains()
        if active != current {
            for pane in active.keys where current[pane] != active[pane] {
                try? Data().write(to: file(pane), options: .atomic)
            }
            active = current
            for id in active.values { load(id) }
            lastDigest = .distantPast
            revision &+= 1
        }
        for (pane, id) in active { adopt(pane, zone: id) }
        if !queue.isEmpty { deliver(canvas) }
        for id in Set(active.values) { followTurns(zone: id) }
        guard !active.isEmpty, Date().timeIntervalSince(lastDigest) >= 5 else { return }
        lastDigest = Date()
        let snapshot = WexMenuModel.snapshot(of: canvas)
        let views = canvas.cards.flatMap { Array($0.surfaceTree) }
        var folders = Set<String>()
        for (pane, id) in active {
            let folder = directory(id)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var lines = ["Zone: " + (snapshot.zone(id)?.name ?? "Untitled")]
            let covers = covered(id, in: snapshot)
            let panes = snapshot.panes.filter { $0.zone.map(covers.contains) == true }
            let info = ZoneInfo(name: snapshot.zone(id)?.name ?? "Untitled",
                                terminals: panes.filter { $0.id != pane }.map(\.name),
                                needYou: panes.filter {
                                    $0.id != pane && ClaudeRuntime.shared.waits[$0.id]?.asksOwner == true
                                }.count)
            if zones[pane] != info { zones[pane] = info }
            for lead in panes {
                guard let view = views.first(where: { $0.id == lead.id }) else { continue }
                if let path = view.pwd { folders.insert(path) }
                let facts = view.pwd.flatMap { gitFacts[$0] } ?? "branch and uncommitted count unknown"
                let wait = ClaudeRuntime.shared.waits[lead.id]?.readyText ?? ""
                let age = lead.waitingSince.map { " for \(max(0, Int(Date().timeIntervalSince($0))))s" } ?? ""
                PaneTurns.shared.loadOnce(lead.id)
                let ask = PaneTurns.shared.turns[lead.id]?.ask.text
                let said = lead.id == pane ? "" : lastAnswer(of: lead.id)
                let task = ask.map { WexTaskSummaries.shared.line(for: $0) } ?? "unknown"
                let helpers = views.filter {
                    SpawnCap.shared.parents[$0.id.uuidString] == lead.id.uuidString &&
                        canvas.membership.panes.zones[$0.id].map(covers.contains) == true
                }
                    .map { canvas.shownNames[$0.id] ?? OrcaRowTitles.shared.rows[$0.id.uuidString]?.title ?? "helper" }
                let main = SpawnCap.shared.parents[lead.id.uuidString] == nil && lead.index == 0
                let role = lead.id == pane ? "you" : (main ? "lead" : "helper or split")
                let inner = lead.zone == id ? "" : ", in inner zone \(lead.zone.flatMap(snapshot.zone)?.name ?? "Untitled")"
                lines.append("\(lead.name) (\(role), \(lead.job ?? "Feature"), \(lead.agent?.name ?? "shell")\(inner)) | "
                    + "\(lead.status.rawValue) \(wait)\(age) | task: \(task.prefix(240)) | helpers: \(helpers.joined(separator: ", ")) | \(facts)"
                    + (lead.id == pane ? "" : " | last answer: \(said.isEmpty ? "none seen" : String(said.prefix(240)))"))
            }
            if let rules = ZoneRules.shared.text(for: .captain, in: id, parent: snapshot.zone(id)?.parent) {
                lines.append("Owner-saved rules:\n" + rules)
            }
            let data = Data((lines.joined(separator: "\n") + "\n").utf8)
            if (try? Data(contentsOf: file(pane))) != data { try? data.write(to: file(pane), options: .atomic) }
        }
        refreshGit(folders)
    }

    /// What the lead's Claude last said, read again only when its conversation file changes.
    private func lastAnswer(of lead: UUID) -> String {
        guard let path = ClaudeRuntime.shared.conversations[lead],
              let stamp = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        else { return "" }
        if answers[path]?.stamp != stamp, readingAnswers.insert(path).inserted {
            Task { @MainActor in
                let text = await Task.detached(priority: .utility) { () -> String in
                    for item in (OrcaAgentFeed.read(path, from: 0, first: 0)?.items ?? []).reversed() {
                        if case .reply(let text) = item.kind { return text.replacingOccurrences(of: "\n", with: " ") }
                        if case .you = item.kind { break }
                    }
                    return ""
                }.value
                self.readingAnswers.remove(path)
                self.answers[path] = (stamp, text)
                self.lastDigest = .distantPast
            }
        }
        return answers[path]?.text ?? ""
    }

    private func refreshGit(_ folders: Set<String>) {
        guard !readingGit, Date() >= nextGit, !folders.isEmpty else { return }
        readingGit = true
        nextGit = Date().addingTimeInterval(30)
        Task { @MainActor in
            gitFacts = await Task.detached(priority: .utility) {
                var facts: [String: String] = [:]
                for path in folders {
                    guard let raw = Git.run(["status", "--porcelain", "--branch"], in: path, timeout: 2) else { continue }
                    let lines = raw.split(separator: "\n")
                    guard let first = lines.first else { continue }
                    facts[path] = "branch: \(first.dropFirst(3)), uncommitted: \(lines.count - 1)"
                }
                return facts
            }.value
            readingGit = false
            lastDigest = .distantPast
        }
    }
}
#endif
