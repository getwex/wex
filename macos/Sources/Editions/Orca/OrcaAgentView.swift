#if os(macOS)
import AppKit
import Combine
import LosttyRemote
import SwiftUI

/// Orca, a trial: a card can show its Claude as Wex draws it instead of the terminal: your messages, Claude's
/// replies, one line per step, Allow and Deny, and a box to type in. The real Claude keeps running in the
/// terminal underneath, one click away. On for a card from its header's right-click menu.
@MainActor
final class OrcaAgentViews: ObservableObject {
    static let shared = OrcaAgentViews()
    /// The panes of the cards with the trial on: a card's id is new each launch, its panes keep theirs.
    static let key = "WexAgentViewPanes"
    /// Card ids, as kept before: a new set each launch, never cleared.
    static let oldKey = "WexAgentViewCards"

    /// Cards with the trial on.
    @Published private(set) var on: Set<UUID> = []
    /// Cards with the trial on that show their terminal for now.
    @Published private(set) var terminal: Set<UUID> = []
    private var panes: Set<UUID>
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        panes = Set((defaults.stringArray(forKey: Self.key) ?? []).compactMap(UUID.init(uuidString:)))
        defaults.removeObject(forKey: Self.oldKey)
    }

    /// A card back after a restart has the trial on again when one of its panes had it.
    func restore(_ card: UUID, panes cardPanes: [UUID]) {
        guard !on.contains(card), cardPanes.contains(where: panes.contains) else { return }
        on.insert(card)
    }

    /// Switches the trial for `card`; only panes still `open` stay saved.
    func toggle(_ card: UUID, panes cardPanes: [UUID], open: [UUID]) {
        if on.remove(card) == nil {
            on.insert(card)
            panes.formUnion(cardPanes)
        } else {
            panes.subtract(cardPanes)
        }
        terminal.remove(card)
        panes.formIntersection(open + cardPanes)
        defaults.set(panes.map(\.uuidString).sorted(), forKey: Self.key)
    }

    func showTerminal(_ card: UUID, _ show: Bool) {
        if show { terminal.insert(card) } else { terminal.remove(card) }
    }

    /// Whether `card` shows the Wex view now.
    func shows(_ card: UUID) -> Bool { on.contains(card) && !terminal.contains(card) }
}

/// The Wex view over a card's terminal and the right end of its header; while the card shows its terminal,
/// only the header's end, whose terminal button switches back. A Captain keeps its own header and button.
@MainActor
final class OrcaAgentViewPanel: CanvasHostingView<OrcaAgentViewRoot> {
    let model: OrcaAgentFeed

    init(card: CardController) {
        model = OrcaAgentFeed(card: card)
        super.init(rootView: OrcaAgentViewRoot(model: model))
        isFocused = { [weak card] in card?.isFocusedCard ?? false }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The top strip whose clicks go to the card's header underneath, all but its right end.
    var passThroughTop: CGFloat = 0
    var passThroughRight: CGFloat = 140

    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // A Captain's one header is part of its chat, so a scroll there is the chat's too.
        let chatScroll = CanvasScrollView.deliveringScroll != nil && model.headerRow == 0
        if passThroughTop > 0, !chatScroll, let superview {
            let local = convert(point, from: superview)
            let scale = scale
            let fromTop = local.y / max(scale, 0.0001)
            let fromLeft = local.x / max(scale, 0.0001)
            if Self.passesThrough(x: fromLeft, y: fromTop, width: frame.width, top: passThroughTop,
                                  right: passThroughRight, row: model.headerRow) { return nil }
        }
        return super.hitTest(point)
    }

    /// A scroll the focused card claimed stays in it, as over a terminal: where nothing in the view scrolls
    /// that way, such as the box or sideways in the chat, the canvas doesn't pan instead.
    override func scrollWheel(with event: NSEvent) {
        if let canvas = enclosingScrollView as? CanvasScrollView, canvas.scrollingList === self { return }
        super.scrollWheel(with: event)
    }

    /// Whether a click in the header is the card's: all of it but its right end, `row` tall. A Captain's
    /// header has no row of its own (0): its button takes clicks over the whole strip.
    nonisolated static func passesThrough(x: CGFloat, y: CGFloat, width: CGFloat, top: CGFloat, right: CGFloat, row: CGFloat) -> Bool {
        guard y >= 0, y < top, x >= 0 else { return false }
        return x < width - right || y >= (row > 0 ? row : top)
    }

    /// Whether a click at `point` (in the window) is this view's, not the terminal's under it.
    func covers(_ point: NSPoint) -> Bool {
        guard let superview else { return false }
        return hitTest(superview.convert(point, from: nil)) != nil
    }

    /// Lays out `card`'s view over `area`, the terminal's frame, adding or removing `panel`.
    static func layOut(_ panel: inout OrcaAgentViewPanel?, card: CardController, in content: NSView, area: NSRect) {
        let views = OrcaAgentViews.shared
        let mainPane = OrcaInstallQueuePanel.main(of: card)?.id
        let isCaptain = mainPane.map { OrcaCaptain.shared.isCaptain($0) } ?? false
        guard views.on.contains(card.id) || isCaptain, area.width > 200, area.height > 120 else {
            panel?.removeFromSuperview()
            panel = nil
            if card.sidebar.agentViewShows { card.sidebar.agentViewShows = false }
            return
        }
        let view = panel ?? OrcaAgentViewPanel(card: card)
        if view.superview !== content { content.addSubview(view, positioned: .above, relativeTo: nil) }
        panel = view
        view.model.pane = OrcaStack.shown(in: card) ?? card.surfaceTree.first { _ in true }
        let showing = !views.terminal.contains(card.id)
        if isCaptain {
            view.passThroughRight = 140
            if showing {
                view.frame = area
            } else {
                let size = NSSize(width: 116, height: 26)
                view.frame = NSRect(x: area.maxX - size.width - 10, y: area.minY + 8, width: size.width, height: size.height)
            }
            view.model.setHeader(top: 0, row: 0)
            view.model.showing = showing
            return
        }
        // The view covers the header too, drawing only its right end there; the rest of the header takes
        // its own clicks. The card's bottom bar stays in view under it, as it does under the terminal.
        let top = OrcaStack.headerHeight(of: card)
        let row = min(top, CardView.headerHeight)
        view.model.setHeader(top: top, row: row)
        view.passThroughRight = OrcaAgentHeaderBar.width
        if card.sidebar.agentViewShows != showing { card.sidebar.agentViewShows = showing }
        card.sidebar.cycleAgentMode = { [weak model = view.model] in model?.cycleMode() }
        if showing {
            let bar = card.sidebar.active?.presentation == .window ? 0 : min(card.sidebar.barHeight, area.height)
            view.frame = NSRect(x: area.minX, y: area.minY - top, width: area.width, height: area.height - bar + top)
            view.passThroughTop = top
        } else {
            let width = min(OrcaAgentHeaderBar.width, area.width)
            view.frame = NSRect(x: area.maxX - width, y: area.minY - top, width: width, height: row)
            view.passThroughTop = 0
        }
        view.model.showing = showing
    }

    /// The card's keyboard goes to the view's box while it shows, not to the terminal hidden under it.
    func takeFocus() {
        // `showing` follows at the next layout: right after the switch to the terminal it still says yes.
        guard model.showing, !OrcaAgentViews.shared.terminal.contains(model.card), let window else { return }
        window.makeFirstResponder(self)
        model.focusTick += 1
    }
}

/// One thing in the conversation, as the view draws it.
struct OrcaAgentItem: Equatable, Identifiable {
    enum Kind: Equatable {
        case you(String)
        case reply(String)
        case step(String)
        /// What a slash command Claude Code ran itself printed, ANSI colors kept; its `.you` comes just before.
        case output(String)
        /// The plan Claude asks to start on (ExitPlanMode), in markdown.
        case plan(String)
        /// You stopped Claude mid-turn.
        case stopped
    }

    var id: Int
    var kind: Kind
    var at: Date?
    var toolID: String?
    var turnEnd: Date?
    /// A step's tool, the command it runs or the file it changes, why, and an edit's lines.
    var tool: String?
    var command: String?
    var why: String?
    var diff: OrcaAgentDiff?
    /// A helper's quiet notes: "background", its model.
    var tags: [String] = []
    /// What an AskUserQuestion call asks.
    var ask: OrcaAgentAsk?
    /// Where a plan's file is.
    var planFile: String?
}

/// How a tool call ended: when, whether it failed (and its output), you refused it or stopped it while it ran,
/// and the answers you gave to an AskUserQuestion call.
struct OrcaAgentResult: Equatable {
    var at: Date
    var failed = false
    var output: String?
    var declined = false
    var stopped = false
    var answers: [String]?

    /// A failed command's exit code, from its output's "Exit code 1" first line.
    var exit: Int? {
        guard failed, let first = output?.split(separator: "\n").first, first.hasPrefix("Exit code ") else { return nil }
        return Int(first.dropFirst("Exit code ".count).trimmingCharacters(in: .whitespaces))
    }
}

/// Claude's conversation file as the view's items: your prompts, its text, a line for each tool call, and
/// the output of slash commands Claude Code runs itself. Tool output (but a failure's), thinking and Claude's
/// own notes are left out; a helper's file (`sidechain`) is read the same way.
enum OrcaAgentTranscript {
    /// Claude Code can record a revised plan's call with the plan it wrote first: the newest call for a
    /// plan file takes the plan from that file, as the terminal shows it.
    static func readPlans(_ items: inout [OrcaAgentItem]) {
        // Claude Code 2.1.35x calls ExitPlanMode with no input: its plan is the file it last wrote.
        var written: String?
        for index in items.indices {
            if ["Edit", "MultiEdit", "Write"].contains(items[index].tool), let file = items[index].command,
               file.contains("/.claude/plans/") {
                written = file
            }
            if case .plan(let text) = items[index].kind, text.isEmpty, items[index].planFile == nil {
                items[index].planFile = written
            }
        }
        var seen = Set<String>()
        for index in items.indices.reversed() {
            guard case .plan = items[index].kind, let file = items[index].planFile, file.hasSuffix(".md"),
                  seen.insert(file).inserted,
                  let size = (try? FileManager.default.attributesOfItem(atPath: file))?[.size] as? Int, size < 1 << 18,
                  let text = try? String(contentsOfFile: file, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            items[index].kind = .plan(text)
        }
    }

    struct Batch {
        var items: [OrcaAgentItem] = []
        var toolResults: [String: OrcaAgentResult] = [:]
        /// The end of a turn whose prompt was in an earlier read.
        var priorEnd: Date?
        var consumed = 0
    }

    /// The most of a failure's output kept.
    static let outputKept = 8000

    static func parse(_ data: Data, first: Int = 0, sidechain: Bool = false) -> Batch {
        var batch = Batch()
        var prompt: Int?
        var start = data.startIndex
        while let newline = data[start...].firstIndex(of: 0x0A) {
            let line = data[start..<newline]
            start = data.index(after: newline)
            batch.consumed = start - data.startIndex
            guard !line.isEmpty, let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                  sidechain || object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true,
                  object["isCompactSummary"] as? Bool != true else { continue }
            let at = (object["timestamp"] as? String).flatMap(UsageCounter.date)
            let type = object["type"] as? String
            let message = object["message"] as? [String: Any]
            var advancesTurn = type == "assistant" || (type == "system" && object["subtype"] as? String == "turn_duration")
            var told: [OrcaAgentItem] = []
            if type == "user", let at, let blocks = message?["content"] as? [[String: Any]] {
                let results = blocks.filter { $0["type"] as? String == "tool_result" }
                for block in results {
                    guard let id = block["tool_use_id"] as? String else { continue }
                    var result = Self.result(block, at: at)
                    if results.count == 1 { result.answers = OrcaAgentAsk.answers(object["toolUseResult"]) }
                    if block["is_error"] as? Bool == true, let words = Self.feedback(block["content"]) {
                        told.append(OrcaAgentItem(id: 0, kind: .you(words)))
                    }
                    batch.toolResults[id] = result
                    advancesTurn = true
                }
            }
            if type == "user", Self.stops(message?["content"]) { advancesTurn = true }
            if advancesTurn, let at {
                if let prompt { batch.items[prompt].turnEnd = at } else { batch.priorEnd = at }
            }
            let local = type == "system" && object["subtype"] as? String == "local_command"
            let said = local ? object["content"] as? String : type == "user" ? message?["content"] as? String : nil
            if let said, let item = command(said) {
                var item = item
                item.at = at
                if case .you = item.kind { prompt = batch.items.count }
                append(item, to: &batch.items, first: first)
                continue
            }
            guard let message, !local else { continue }
            for var item in told + entries(type, message) {
                item.at = at
                if case .you = item.kind { prompt = batch.items.count }
                append(item, to: &batch.items, first: first)
            }
        }
        return batch
    }

    /// Adds `item`, numbered next, joining Claude's text that follows its own text.
    static func append(_ item: OrcaAgentItem, to items: inout [OrcaAgentItem], first: Int) {
        if case .reply(let text) = item.kind, let last = items.last, case .reply(let before) = last.kind {
            items[items.count - 1].kind = .reply(before + "\n\n" + text)
            items[items.count - 1].at = item.at ?? last.at
            return
        }
        var next = item
        next.id = first + items.count
        items.append(next)
    }

    /// How a tool call ended, from its result block: a refusal or a stop reads as such, not as a failure.
    /// Only an error result can be one; a successful call's output may quote the same words.
    static func result(_ block: [String: Any], at: Date) -> OrcaAgentResult {
        let text = output(block["content"])
        let error = block["is_error"] as? Bool == true
        var result = OrcaAgentResult(at: at)
        if error, let text, text.hasPrefix(refusal) || text.hasPrefix("[Request interrupted") || text.hasPrefix("[Tool call skipped") {
            if text.contains("stopped while running") || text.hasPrefix("[Request interrupted") || text.hasPrefix("[Tool call skipped") {
                result.stopped = true
            } else {
                result.declined = true
            }
        } else if error {
            result.failed = true
            result.output = text
        }
        return result
    }

    private static let refusal = "The user doesn't want to proceed with this tool use"

    /// What you told Claude when you refused a call ("Tell Claude what to change"), from its result.
    static func feedback(_ content: Any?) -> String? {
        guard let text = output(content), text.hasPrefix(refusal),
              let start = text.range(of: "the user said:\n") else { return nil }
        let rest = text[start.upperBound...]
        let end = rest.range(of: "\n\nNote:")?.lowerBound ?? rest.endIndex
        let words = rest[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? nil : words
    }

    /// Whether a user line is Claude Code's note that you stopped it.
    static func stops(_ content: Any?) -> Bool {
        let texts = (content as? String).map { [$0] }
            ?? ((content as? [[String: Any]])?.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil } ?? [])
        return texts.contains { $0.hasPrefix("[Request interrupted") }
    }

    /// A tool result's text, a string or text blocks, cut to `outputKept`.
    static func output(_ content: Any?) -> String? {
        let text = (content as? String) ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard let text, !text.isEmpty else { return nil }
        return text.count > outputKept ? String(text.prefix(outputKept)) + "\n…" : text
    }

    /// A slash command as you typed it ("/context"), or what one Claude Code ran itself printed; nil for
    /// other text. /clear is left out: it starts a new conversation.
    static func command(_ text: String) -> OrcaAgentItem? {
        let start = text.drop { $0.isWhitespace }
        guard start.hasPrefix("<command-") || start.hasPrefix("<local-command-std") else { return nil }
        func inner(_ tag: String) -> String? {
            guard let open = text.range(of: "<\(tag)>"),
                  let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else { return nil }
            return String(text[open.upperBound..<close.lowerBound])
        }
        if let printed = inner("local-command-stdout") ?? inner("local-command-stderr") {
            let trimmed = printed.split(separator: "\n", omittingEmptySubsequences: false).filter { !isHookReport($0) }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !OrcaAgentANSI.strip(trimmed).isEmpty, trimmed != "(no content)" else { return nil }
            return OrcaAgentItem(id: 0, kind: .output(trimmed))
        }
        guard let name = inner("command-name")?.trimmingCharacters(in: .whitespaces), name.hasPrefix("/"), name != "/clear" else { return nil }
        let args = (inner("command-args") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return OrcaAgentItem(id: 0, kind: .you(args.isEmpty ? name : name + " " + args))
    }

    /// Claude Code's report of a hook it ran ("PostCompact [its command] completed successfully"), printed
    /// after a command's own words.
    static func isHookReport(_ line: Substring) -> Bool {
        OrcaAgentANSI.strip(String(line)).trimmingCharacters(in: .whitespaces)
            .firstMatch(of: /^[A-Z][A-Za-z]+(?::\S+)? \[.*\] (?:completed|failed|returned|blocked|exited)/) != nil
    }

    /// A helper's model in one word: "haiku" for "claude-haiku-4-5".
    static func modelWord(_ model: String?) -> String? {
        guard let model, !model.isEmpty else { return nil }
        let lower = model.lowercased()
        return ["haiku", "sonnet", "opus", "fable"].first { lower.contains($0) } ?? lower
    }

    private static func entries(_ type: String?, _ message: [String: Any]) -> [OrcaAgentItem] {
        switch type {
        case "user":
            var raw: String
            if let text = message["content"] as? String {
                raw = text
            } else if let items = message["content"] as? [[String: Any]] {
                raw = items.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            } else {
                return []
            }
            if raw.hasPrefix("[Request interrupted") { return [OrcaAgentItem(id: 0, kind: .stopped)] }
            while let open = raw.range(of: "<system-reminder>"),
                  let close = raw.range(of: "</system-reminder>", range: open.upperBound..<raw.endIndex) {
                raw.removeSubrange(open.lowerBound..<close.upperBound)
            }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !ConversationReader.isWrapper(text), !text.hasPrefix("[Request interrupted") else { return [] }
            return [OrcaAgentItem(id: 0, kind: .you(text))]
        case "assistant":
            guard let items = message["content"] as? [[String: Any]] else { return [] }
            return items.compactMap { item in
                switch item["type"] as? String {
                case "text":
                    let text = (item["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : OrcaAgentItem(id: 0, kind: .reply(text))
                case "tool_use":
                    let name = item["name"] as? String ?? "", input = item["input"] as? [String: Any] ?? [:]
                    if name == "ExitPlanMode" {
                        return OrcaAgentItem(id: 0, kind: .plan(input["plan"] as? String ?? ""), toolID: item["id"] as? String,
                                             tool: name, planFile: input["planFilePath"] as? String)
                    }
                    let command = (input["command"] as? String) ?? (input["file_path"] as? String) ?? (input["url"] as? String)
                    var tags: [String] = []
                    if name == "Task" || name == "Agent" {
                        if input["run_in_background"] as? Bool == true { tags.append("background") }
                        if let model = modelWord(input["model"] as? String) { tags.append(model) }
                    }
                    return OrcaAgentItem(id: 0, kind: .step(step(name, input)), toolID: item["id"] as? String,
                                         tool: name, command: command,
                                         why: name == "Bash" ? input["description"] as? String : nil, diff: OrcaAgentDiff.of(name, input),
                                         tags: tags, ask: name == "AskUserQuestion" ? OrcaAgentAsk.of(input) : nil)
                default:
                    return nil
                }
            }
        default:
            return []
        }
    }

    /// A tool call in a few plain words: "Edit Foo.swift", "Run the tests".
    static func step(_ name: String, _ input: [String: Any]) -> String {
        func file(_ key: String) -> String {
            ((input[key] as? String).map { ($0 as NSString).lastPathComponent }) ?? ""
        }
        func short(_ text: String) -> String {
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            return line.count > 70 ? String(line.prefix(69)) + "…" : line
        }
        if ["Edit", "MultiEdit", "Write"].contains(name), (input["file_path"] as? String)?.contains("/.claude/plans/") == true {
            return name == "Write" ? "Write the plan" : "Edit the plan"
        }
        let words: String
        switch name {
        case "Bash": words = (input["description"] as? String).map(short) ?? "Run " + short(input["command"] as? String ?? "")
        case "Read": words = "Read " + file("file_path")
        case "Edit", "MultiEdit": words = "Edit " + file("file_path")
        case "Write": words = "Write " + file("file_path")
        case "NotebookEdit": words = "Edit " + file("notebook_path")
        case "Grep", "Glob": words = "Search for " + short(input["pattern"] as? String ?? "")
        case "WebSearch": words = "Search the web for " + short(input["query"] as? String ?? "")
        case "WebFetch": words = "Read " + (URL(string: input["url"] as? String ?? "")?.host ?? "a web page")
        case "Task", "Agent": words = "Helper · " + short(input["description"] as? String ?? "")
        case "TodoWrite": words = "Update the to-do list"
        case "ToolSearch": words = "Look up a tool"
        case "Skill": words = "Use the " + short(input["skill"] as? String ?? input["command"] as? String ?? "") + " skill"
        case "AskUserQuestion":
            let count = (input["questions"] as? [Any])?.count ?? 1
            words = count == 1 ? "Ask you a question" : "Ask you \(count) questions"
        default: words = name.hasPrefix("mcp__") ? String(name.split(separator: "_").last ?? "") : name
        }
        return words.trimmingCharacters(in: .whitespaces).isEmpty ? name : words
    }
}

/// What a card's view shows: its pane's conversation, read as Claude writes it, and the pane's state.
@MainActor
final class OrcaAgentFeed: ObservableObject {
    /// How much of a long conversation file the first read takes, from its end.
    nonisolated static let firstRead: UInt64 = 2 << 20
    static let keep = 400

    @Published private(set) var items: [OrcaAgentItem] = []
    @Published private(set) var toolResults: [String: OrcaAgentResult] = [:]
    /// Each helper's own steps, by the tool call that started it.
    @Published private(set) var helpers: [String: OrcaAgentHelper] = [:]
    private(set) var latestPromptID: Int?
    @Published var showing = false {
        didSet {
            guard showing != oldValue else { return }
            if !showing { generation += 1 }
            poll()
        }
    }
    @Published var focusTick = 0
    /// Words from the message box that answer the card Claude waits on; the card takes them.
    @Published var typedAnswer: String?
    /// The shown pane's message held until its Claude is done.
    @Published private(set) var held: String?
    /// Messages held until their pane's Claude is done, each with the pane it goes to.
    private var queue: [UUID: Queued] = [:] {
        didSet { if held != paneID.flatMap({ queue[$0]?.text }) { held = paneID.flatMap { queue[$0]?.text } } }
    }
    /// Unsent words in the box, by pane; the view keeps the shown pane's and reloads it on `draftTick`.
    private(set) var drafts: [UUID: String] = [:]
    @Published private(set) var draftTick = 0
    /// Why the last send didn't go, in a few words.
    @Published private(set) var note: String?
    @Published private(set) var file: String?
    /// The file has been read once since it became the pane's conversation.
    @Published private(set) var loaded = false
    /// Wex knows which file the pane's conversation is, made or not yet.
    @Published private(set) var named = false
    private var looking = false
    private var lookedAt = Date.distantPast
    /// Read from Claude's screen: its mode, and the menu it waits on.
    @Published private(set) var mode: OrcaAgentMode?
    @Published private(set) var options: [OrcaAgentScreen.Option] = []
    @Published private(set) var question: String?
    @Published private(set) var screenAsk: OrcaAgentScreen.Asks?
    /// Claude's box is back with no menu: a wait the hooks still report is over (a refused call can end
    /// the turn with no hook after it).
    @Published private(set) var waitOver = false
    private var boxBackSince: Date?
    /// Claude was started here but has shown no input box for a while: it asks something first, such as
    /// whether you trust the folder, on the terminal under the view.
    @Published private(set) var stuckStarting = false
    private var noBoxSince: Date?
    static let startSettles: TimeInterval = 5
    /// Claude's suggested next prompt, faint in its empty box.
    @Published private(set) var suggestion: String?
    /// When you pressed Stop, until Claude's file says so.
    @Published private(set) var stoppedAt: Date?
    /// The calls running when you pressed Stop.
    private var stoppedCalls: Set<String> = []
    /// Wex is typing answers into Claude's menu.
    @Published private(set) var answering = false
    private var screenRead = Date.distantPast
    private var suggestionRead = Date.distantPast
    private var readingSuggestion = false

    weak var pane: Ghostty.SurfaceView? {
        didSet { if pane?.id != oldValue?.id { paneChanged() } }
    }
    let card: UUID
    private weak var cardController: CardController?
    private var offset: UInt64 = 0
    private var reading = false
    private var timer: AnyCancellable?
    private var watch: AnyCancellable?
    /// Panes Wex is typing a message into now.
    private var sending: Set<UUID> = []
    /// The last message Wex typed into each pane.
    private var lastTyped: [UUID: String] = [:]
    var sendingHere: Bool { paneID.map(sending.contains) ?? false }

    convenience init(card: CardController) {
        self.init(card: card.id)
        cardController = card
    }

    init(card: UUID) {
        self.card = card
        timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect().sink { [weak self] _ in self?.poll() }
        watch = ClaudeRuntime.shared.$phases.combineLatest(ClaudeRuntime.shared.$waits)
            .receive(on: RunLoop.main).sink { [weak self] _, _ in self?.sendHeld() }
    }

    var paneID: UUID? { pane?.id }

    /// Nothing said yet: a new card, or the fresh conversation Clear starts.
    var fresh: Bool { items.isEmpty && held == nil && (loaded || (file == nil && named)) }

    private func resetTranscript() {
        loaded = false
        items = []
        toolResults = [:]
        stoppedCalls = []
        helpers = [:]
        latestPromptID = nil
        offset = 0
    }

    private func paneChanged() {
        generation += 1
        resetTranscript()
        file = nil
        named = false
        lookedAt = .distantPast
        held = paneID.flatMap { queue[$0]?.text }
        note = nil
        forgetMode()
        options = []
        question = nil
        screenAsk = nil
        waitOver = false
        boxBackSince = nil
        startSettled(boxShows: true)
        suggestion = nil
        stoppedAt = nil
        draftTick += 1
        poll()
    }

    private func poll() {
        guard showing, let id = paneID else { return }
        readScreen()
        if !queue.isEmpty { sendHeld() }
        guard !reading else { return }
        let path = ClaudeRuntime.shared.conversation(id)
        let names = ClaudeRuntime.shared.namesConversation(id)
        if named != names { named = names }
        if path != file {
            file = path
            resetTranscript()
        }
        guard let path else {
            if !names { look(for: id) }
            return
        }
        reading = true
        let start = offset, first = (items.last?.id ?? -1) + 1
        let calls = Set(items.filter { $0.tool == "Agent" || $0.tool == "Task" }.compactMap(\.toolID))
        let known = helpers
        DispatchQueue.global(qos: .utility).async {
            let read = Self.read(path, from: start, first: first)
            let helped = calls.isEmpty ? [] : OrcaAgentHelper.read(beside: path, calls: calls, from: known)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.reading = false
                    guard self?.paneID == id, self?.file == path else { return }
                    if let read { self?.received(read, from: path) }
                    if !helped.isEmpty { self?.received(helped) }
                }
            }
        }
    }

    /// No hook has named the pane's conversation: find it from the Claude running there, every few seconds
    /// until found.
    private func look(for id: UUID) {
        guard !looking, runsClaude, Date().timeIntervalSince(lookedAt) > 2 else { return }
        looking = true
        lookedAt = Date()
        let saved = LastSessionStore.shared.conversation(in: id).flatMap { $0.agent == HookAgent.claude.rawValue ? $0.id : nil }
        let roots = OrcaPastSessions.roots
        DispatchQueue.global(qos: .utility).async {
            let path = OrcaAgentConversationFile.find(inPane: id, saved: saved, roots: roots)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.looking = false
                    guard let path else { return }
                    ClaudeRuntime.shared.found(path, for: id)
                    if self?.paneID == id { self?.poll() }
                }
            }
        }
    }

    func received(_ reads: [OrcaAgentHelper.Read]) {
        var all = helpers
        for read in reads { all[read.call, default: OrcaAgentHelper()].take(read) }
        helpers = all
    }

    struct Read {
        var batch: OrcaAgentTranscript.Batch
        var offset: UInt64
        var restarted: Bool
        var items: [OrcaAgentItem] { batch.items }
    }

    func received(_ read: Read, from path: String) {
        if file == nil { file = path }
        guard file == path else { return }
        if read.restarted { resetTranscript() }
        offset = read.offset
        if !loaded { loaded = true }
        let batch = read.batch
        guard !batch.items.isEmpty || !batch.toolResults.isEmpty || batch.priorEnd != nil else { return }
        var all = items
        if let end = batch.priorEnd, let index = all.lastIndex(where: { $0.id == latestPromptID }) {
            all[index].turnEnd = end
        }
        let first = all.first?.id ?? 0
        for item in batch.items { OrcaAgentTranscript.append(item, to: &all, first: first) }
        let trimmed = all.count > Self.keep
        if trimmed { all = Array(all.suffix(Self.keep)) }
        latestPromptID = all.last { if case .you = $0.kind { return true }; return false }?.id
        if batch.items.contains(where: { if case .you = $0.kind { true } else { $0.kind == .stopped } }) { stoppedAt = nil }
        if !batch.toolResults.isEmpty || trimmed {
            let calls = Set(all.compactMap(\.toolID))
            toolResults = toolResults.merging(Self.settled(batch.toolResults, stopped: stoppedCalls)) { _, new in new }.filter { calls.contains($0.key) }
            if trimmed { helpers = helpers.filter { calls.contains($0.key) } }
        }
        items = all
    }

    /// A first read starts near the end of a long file, at a whole line.
    nonisolated static func read(_ path: String, from offset: UInt64, first: Int, sidechain: Bool = false) -> Read? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return nil }
        if end == offset || end == 0 { return Read(batch: .init(), offset: end, restarted: end < offset) }
        let restarted = end < offset
        var start = restarted ? 0 : offset
        var skipFirstLine = false
        if start == 0, end > firstRead {
            start = end - firstRead
            skipFirstLine = true
        }
        guard (try? handle.seek(toOffset: start)) != nil, var data = try? handle.readToEnd() else { return nil }
        if skipFirstLine, let newline = data.firstIndex(of: 0x0A) {
            start += UInt64(newline - data.startIndex + 1)
            data = data[data.index(after: newline)...]
        }
        var parsed = OrcaAgentTranscript.parse(Data(data), first: first, sidechain: sidechain)
        OrcaAgentTranscript.readPlans(&parsed.items)
        return Read(batch: parsed, offset: start + UInt64(parsed.consumed), restarted: restarted)
    }

    // MARK: - What Claude does now

    var working: Bool { paneID.map { ClaudeRuntime.shared.phase($0).inTurn } ?? false }
    var wait: PaneWait? { paneID.flatMap { ClaudeRuntime.shared.waits[$0] } }
    var step: String? { paneID.flatMap { ClaudeRuntime.shared.steps[$0]?.words } }
    /// Claude waits on you: the hooks say so, and the screen hasn't shown its box back since.
    var asksOwner: Bool { wait?.asksOwner == true && !waitOver }

    var asking: String? { paneID.flatMap { ClaudeRuntime.shared.actions[$0] } }
    var runsClaude: Bool { pane.map { OrcaStack.agent(in: $0) == .claude } ?? (file != nil) }

    /// The AskUserQuestion call Claude waits on.
    var asked: OrcaAgentItem? {
        guard case .question? = wait, let last = items.last(where: { $0.toolID != nil }), last.ask != nil,
              last.toolID.flatMap({ toolResults[$0] }) == nil else { return nil }
        return last
    }

    /// Whether the screen's menu `options` is `question`'s: its options in order, by their words.
    static func shows(_ question: OrcaAgentAsk.Question, in options: [OrcaAgentScreen.Option]) -> Bool {
        !question.options.isEmpty && question.options.enumerated().allSatisfy { index, option in
            options.indices.contains(index) && OrcaAgentScreen.offers(options[index], option.label)
        }
    }

    /// Claude's mode every second, and its menu at once while it waits on you.
    private func readScreen() {
        let asks = wait?.asksOwner == true
        guard let pane, runsClaude, asks || Date().timeIntervalSince(screenRead) >= 1 else {
            if !runsClaude {
                forgetMode()
                startSettled(boxShows: true)
            }
            return
        }
        screenRead = Date()
        let screen = TicketDelivery.screen(of: pane)
        startSettled(boxShows: !items.isEmpty || working || asks || PaneSleep.shared.phase(pane.id) != nil
            || TicketDelivery.input(in: screen) != .none)
        // No footer while a menu hides the box: the mode read last stays.
        if let found = OrcaAgentScreen.mode(screen) {
            if mode != found { mode = found }
            if let sidebar = cardController?.sidebar, sidebar.agentMode != found { sidebar.agentMode = found }
        }
        let menu = asks ? OrcaAgentScreen.options(screen) : []
        if options != menu { options = menu }
        // A menu takes a moment to draw over the box, so the box has to stay a second first.
        let boxBack = asks && menu.isEmpty && OrcaAgentScreen.mode(screen) != nil
        boxBackSince = boxBack ? boxBackSince ?? Date() : nil
        let over = boxBackSince.map { Date().timeIntervalSince($0) > 1.2 } ?? false
        if waitOver != over { waitOver = over }
        let asked = asks ? OrcaAgentScreen.question(screen) : nil
        if question != asked { question = asked }
        let about = OrcaAgentScreen.asks(asked, menu)
        if screenAsk != about { screenAsk = about }
        readSuggestion()
    }

    private func startSettled(boxShows: Bool, now: Date = Date()) {
        noBoxSince = boxShows ? nil : noBoxSince ?? now
        let stuck = noBoxSince.map { now.timeIntervalSince($0) >= Self.startSettles } ?? false
        if stuckStarting != stuck { stuckStarting = stuck }
    }

    private func forgetMode() {
        if mode != nil { mode = nil }
        if let sidebar = cardController?.sidebar, sidebar.agentMode != nil { sidebar.agentMode = nil }
    }

    /// The suggestion needs the screen's styles, which only tmux has: read off the main thread, every two
    /// seconds while Claude is done.
    private func readSuggestion() {
        guard !working, !asksOwner, wait != .failed, !sendingHere else {
            if suggestion != nil { suggestion = nil }
            return
        }
        guard !readingSuggestion, Date().timeIntervalSince(suggestionRead) >= 2, let pane, let canvas = cardController?.canvas,
              let session = canvas.orcaPane(pane).session else { return }
        suggestionRead = Date()
        readingSuggestion = true
        let id = pane.id
        DispatchQueue.global(qos: .utility).async {
            let styled = TmuxClient(timeout: 0.5).run(["capture-pane", "-e", "-p", "-t", session])
            let found = styled.flatMap(OrcaAgentScreen.suggestion)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.readingSuggestion = false
                    guard self.paneID == id, self.suggestion != found else { return }
                    self.suggestion = found
                }
            }
        }
    }

    // MARK: - Answering Claude's menus

    /// A sequence of keys for one pane, started while this card showed it; it ends once the card shows
    /// another pane or its terminal.
    private struct Bound {
        let pane: Ghostty.SurfaceView
        let generation: Int
    }

    private var generation = 0

    private func bind() -> Bound? { pane.map { Bound(pane: $0, generation: generation) } }

    private func holds(_ bound: Bound) -> Bool { pane === bound.pane && generation == bound.generation && showing }

    private func key(_ key: Ghostty.Input.Key, mods: Ghostty.Input.Mods = [], in pane: Ghostty.SurfaceView) {
        guard let model = pane.surfaceModel else { return }
        model.sendKeyEvent(Ghostty.Input.KeyEvent(key: key, action: .press, mods: mods))
        model.sendKeyEvent(Ghostty.Input.KeyEvent(key: key, action: .release, mods: mods))
    }

    private func write(_ text: String, in pane: Ghostty.SurfaceView) {
        _ = pane.surfaceModel?.perform(action: TicketDelivery.textAction(text))
    }

    private static let gone = "Claude's question isn't on screen. Open the terminal to answer it."
    private static let changed = "Claude's question changed. Check it and pick again."

    /// Whether the screen's menu still offers `option` as the card showed it; says why not.
    private func offered(_ option: OrcaAgentScreen.Option, in pane: Ghostty.SurfaceView) -> [OrcaAgentScreen.Option]? {
        let menu = OrcaAgentScreen.options(TicketDelivery.screen(of: pane))
        guard let now = menu.first(where: { $0.number == option.number }), OrcaAgentScreen.same(option, as: now) else {
            note = menu.isEmpty ? Self.gone : Self.changed
            screenRead = .distantPast
            return nil
        }
        return menu
    }

    /// Picks `option` in the menu Claude shows now, once the screen still offers that very option.
    @discardableResult
    func pick(_ option: OrcaAgentScreen.Option) -> Bool {
        guard let bound = bind(), !answering, offered(option, in: bound.pane) != nil else { return false }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        note = nil
        write("\(option.number)", in: bound.pane)
        return true
    }

    /// Says no to the menu: Esc, as Claude's own No does, once the screen still offers `option`.
    func deny(_ option: OrcaAgentScreen.Option) {
        guard let bound = bind(), !answering, offered(option, in: bound.pane) != nil else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        note = nil
        key(.escape, in: bound.pane)
        refused()
    }

    func cancelMenu() {
        guard wait?.asksOwner == true, !answering, let pane, !OrcaAgentScreen.options(TicketDelivery.screen(of: pane)).isEmpty else { return }
        key(.escape, in: pane)
        refused()
    }

    /// Claude Code writes the same words for a call you stopped as for one you refused: the ones running when you
    /// pressed Stop read as stopped.
    nonisolated static func settled(_ results: [String: OrcaAgentResult], stopped: Set<String>) -> [String: OrcaAgentResult] {
        var results = results
        for id in stopped where results[id]?.declined == true {
            results[id]?.declined = false
            results[id]?.stopped = true
        }
        return results
    }

    /// Stops Claude, and marks its running step stopped at once: Claude Code tells no hook. A queued
    /// message goes back into the box, as Claude Code does with its own.
    func stop() {
        guard working, !asksOwner, let pane, let bound = bind() else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        let prompts = [lastTyped[pane.id], items.last { if case .you = $0.kind { true } else { false } }.flatMap { item in
            if case .you(let text) = item.kind { text } else { nil }
        }].compactMap(\.self)
        key(.escape, in: pane)
        stoppedAt = Date()
        stoppedCalls.formUnion(items.compactMap(\.toolID).filter { toolResults[$0] == nil })
        if let text = takeHeld() { putBack(text) }
        refused()
        Task { @MainActor in await takeBack(prompts, in: bound) }
    }

    /// Claude Code puts a prompt stopped before its answer back into its own box, out of sight under the
    /// view: it comes into the view's box instead, as Claude Code shows it, and Claude's box is cleared
    /// (one Ctrl-C clears a box with text), so the next message doesn't wait behind it.
    private func takeBack(_ prompts: [String], in bound: Bound) async {
        guard !prompts.isEmpty, let canvas = cardController?.canvas else { return }
        let target = canvas.orcaPane(bound.pane)
        for _ in 0..<8 {
            await pause(0.25)
            guard holds(bound) else { return }
            let screen = target.screen()
            guard let prompt = prompts.first(where: { OrcaTypist.box(in: screen, holds: $0) }) else { continue }
            _ = bound.pane.surfaceModel?.perform(action: "text:\\x03")
            putBack(prompt)
            return
        }
    }

    /// Picks `option`, then types `words` into what it opens (a plan's "Tell Claude what to change").
    func pick(_ option: OrcaAgentScreen.Option, saying words: String) {
        guard let bound = bind(), !answering, let before = offered(option, in: bound.pane) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        note = nil
        answering = true
        write("\(option.number)", in: bound.pane)
        Task { @MainActor in
            defer { answering = false }
            await type(words, after: before, in: bound)
        }
    }

    /// Allows the call with a note for Claude: Tab turns Claude's first option, under its ❯, into a box for it.
    func amend(saying words: String) {
        guard let bound = bind(), !answering else { return }
        let menu = OrcaAgentScreen.options(TicketDelivery.screen(of: bound.pane))
        guard let first = menu.first, first.pointed, options.first.map({ OrcaAgentScreen.same($0, as: first) }) == true else {
            note = menu.isEmpty ? Self.gone : Self.changed
            return
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        note = nil
        answering = true
        key(.tab, in: bound.pane)
        Task { @MainActor in
            defer { answering = false }
            await type(words, after: menu, in: bound)
        }
    }

    /// Types `words` into the box a pick or Tab opened, then Return; stops when the card moved on, the
    /// menu `before` still shows unchanged (the box didn't open, and digits would pick options), or the
    /// words didn't land.
    private func type(_ words: String, after before: [OrcaAgentScreen.Option], in bound: Bound) async {
        await pause(0.25)
        guard holds(bound) else { return }
        guard OrcaAgentScreen.options(TicketDelivery.screen(of: bound.pane)) != before else {
            note = "Claude's box for your words didn't open. Open the terminal to answer it."
            return
        }
        write(words, in: bound.pane)
        await pause(0.25)
        guard holds(bound) else { return }
        guard Self.squeezed(TicketDelivery.screen(of: bound.pane)).contains(Self.squeezed(String(words.prefix(16)))) else {
            note = "Typed your words but didn't send them. Open the terminal to check them."
            return
        }
        key(.enter, in: bound.pane)
    }

    private static func squeezed(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "│" }))
    }

    /// Answers Claude's AskUserQuestion menu: each question's choice typed in turn, as its own keys would,
    /// then Submit when it asked more than one. Each question is checked on screen before its keys.
    func answer(_ ask: OrcaAgentAsk, with answers: [OrcaAgentAnswer]) {
        guard let bound = bind(), !answering, answers.count == ask.questions.count else { return }
        let menu = OrcaAgentScreen.options(TicketDelivery.screen(of: bound.pane))
        guard ask.questions.contains(where: { Self.shows($0, in: menu) }) else {
            note = menu.isEmpty ? Self.gone : Self.changed
            return
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        answering = true
        note = nil
        Task { @MainActor in
            defer { answering = false }
            if ask.questions.count > 1 {
                for _ in ask.questions {
                    guard holds(bound) else { return }
                    key(.arrowLeft, in: bound.pane)
                    await pause(0.06)
                }
            }
            for (question, answer) in zip(ask.questions, answers) {
                await pause(0.1)
                guard holds(bound) else { return }
                guard Self.shows(question, in: OrcaAgentScreen.options(TicketDelivery.screen(of: bound.pane))) else {
                    note = "Claude's question changed. Open the terminal to answer it."
                    return
                }
                switch answer {
                case .option(let number):
                    write("\(number)", in: bound.pane)
                case .other(let words):
                    write("\(question.options.count + 1)", in: bound.pane)
                    await pause(0.25)
                    guard holds(bound) else { return }
                    write(words, in: bound.pane)
                    await pause(0.25)
                    guard holds(bound) else { return }
                    key(.enter, in: bound.pane)
                case .many(let numbers):
                    for number in numbers.sorted() {
                        write("\(number)", in: bound.pane)
                        await pause(0.1)
                        guard holds(bound) else { return }
                    }
                    for _ in 0...question.options.count {
                        key(.arrowDown, in: bound.pane)
                        await pause(0.05)
                    }
                    guard holds(bound) else { return }
                    key(.enter, in: bound.pane)
                }
                await pause(0.25)
            }
            guard ask.questions.count > 1 else { return }
            guard holds(bound) else { return }
            let review = OrcaAgentScreen.options(TicketDelivery.screen(of: bound.pane))
            guard review.first?.label.hasPrefix("Submit") == true else {
                note = "Claude's question changed. Open the terminal to answer it."
                return
            }
            write("1", in: bound.pane)
        }
    }

    private func pause(_ seconds: TimeInterval) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    func cycleMode() {
        guard showing, runsClaude, !asksOwner, let pane else { return }
        key(.tab, mods: .shift, in: pane)
    }

    #if DEBUG
    /// Sets what the screen would show, for pictures in tests.
    func preview(mode: OrcaAgentMode?, options: [OrcaAgentScreen.Option] = [], question: String? = nil) {
        self.mode = mode
        self.options = options
        self.question = question
        screenAsk = OrcaAgentScreen.asks(question, options)
    }
    #endif

    /// The shown pane's held message, taken back to edit.
    func takeHeld() -> String? {
        guard let id = paneID, let text = queue[id]?.text else { return nil }
        queue[id] = nil
        note = nil
        return text
    }

    func dropHeld() {
        guard let id = paneID else { return }
        queue[id] = nil
        note = nil
    }

    /// The shown pane's unsent words.
    var draft: String { paneID.flatMap { drafts[$0] } ?? "" }

    func keep(draft: String) {
        guard let id = paneID else { return }
        drafts[id] = draft.isEmpty ? nil : draft
    }

    /// Puts `text` back into the box, ahead of what's typed there.
    private func putBack(_ text: String) {
        keep(draft: draft.isEmpty ? text : text + "\n" + draft)
        draftTick += 1
    }

    // MARK: - Sending

    private struct Queued {
        weak var pane: Ghostty.SurfaceView?
        var text: String
        /// After the terminal's box refused it: when to try again.
        var notBefore = Date.distantPast
    }

    /// Sends `text` into the terminal's Claude, or holds it until Claude is done; a second held message
    /// joins the first.
    @discardableResult
    func send(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let pane else { return false }
        guard runsClaude else {
            note = "Claude isn't running here. Open the terminal to start it."
            return false
        }
        note = nil
        stoppedAt = nil
        suggestion = nil
        // Asleep, reached from the keyboard with no click: it wakes, and the message waits for its box.
        PaneSleep.shared.wake(pane.id)
        if working || asksOwner || sendingHere || queue[pane.id] != nil {
            let before = queue[pane.id]?.text
            queue[pane.id] = Queued(pane: pane, text: before.map { $0 + "\n\n" + text } ?? text)
            return true
        }
        type(text, into: pane)
        return true
    }

    /// Types each held message whose pane's Claude is done and waits on nothing.
    private func sendHeld() {
        let now = Date()
        for (id, entry) in queue {
            guard let pane = entry.pane else {
                queue[id] = nil
                continue
            }
            let runtime = ClaudeRuntime.shared
            guard !runtime.phase(id).inTurn, runtime.waits[id]?.asksOwner != true || (id == paneID && waitOver), !sending.contains(id), now >= entry.notBefore,
                  OrcaStack.agent(in: pane) == .claude else { continue }
            queue[id] = nil
            type(entry.text, into: pane)
        }
    }

    private func type(_ text: String, into pane: Ghostty.SurfaceView) {
        guard let canvas = cardController?.canvas else {
            note = "The terminal isn't ready."
            return
        }
        let id = pane.id
        sending.insert(id)
        lastTyped[id] = text
        let target = canvas.orcaPane(pane)
        Task { @MainActor in
            let outcome = await OrcaTypist.shared.type(text, into: target)
            sending.remove(id)
            let here = id == paneID
            switch outcome {
            case .sent:
                if here { note = nil }
                // Compacting sends no hook as it starts: Working shows at once, and the working line ends it.
                if text == "/compact", !ClaudeRuntime.shared.phase(id).inTurn { ClaudeRuntime.shared.apply(.busy, to: id) }
            case .refused:
                let after = queue[id]?.text
                queue[id] = Queued(pane: pane, text: after.map { text + "\n\n" + $0 } ?? text, notBefore: Date().addingTimeInterval(2))
                if here, TicketDelivery.input(in: target.screen()) == .typed {
                    note = "The terminal's box has text in it. It sends once that's cleared."
                }
            case .typedNotSubmitted, .requeued:
                // /exit ends Claude, and its box with it: that's it working, not a send that stuck.
                let quits = ["/exit", "/quit"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                if here, !quits { note = "Typed into the terminal but not sent. Open the terminal to check it." }
            }
            sendHeld()
        }
    }

    // MARK: - Answering

    /// Answers Claude's permission question as its menu shows it now; false when no menu shows.
    @discardableResult
    func answer(_ allow: Bool) -> Bool {
        guard let pane else { return false }
        guard PermissionMenu.parse(screen: TicketDelivery.screen(of: pane)) != nil, let model = pane.surfaceModel else {
            note = "Claude's question isn't on screen. Open the terminal to answer it."
            return false
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        if allow {
            _ = model.perform(action: TicketDelivery.textAction("1"))
        } else {
            model.sendKeyEvent(Ghostty.Input.KeyEvent(key: .escape, action: .press, mods: []))
            model.sendKeyEvent(Ghostty.Input.KeyEvent(key: .escape, action: .release, mods: []))
            refused()
        }
        return true
    }

    /// Claude's turn ends when you refuse it, with no hook to say so.
    private func refused() {
        guard let paneID else { return }
        ClaudeRuntime.shared.apply(.idle, to: paneID, wait: .finished)
    }

    /// Start Claude was pressed, until Claude shows or a while passes.
    @Published private(set) var starting = false

    /// Starts Claude at the pane's free shell; one running something else shows its terminal instead.
    func startClaude() {
        guard !runsClaude, !starting, let pane else { return }
        guard !pane.needsConfirmQuit else { return showTerminal() }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        starting = true
        PaneTyping.type(pane.id, [.clearLine, .text(TerminalAgent.claude.commandLine([])), .enter])
        Task { @MainActor [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !self.runsClaude else { break }
            }
            self?.starting = false
        }
    }

    func showTerminal() {
        // What it asked for: the terminal shows what was typed.
        note = nil
        OrcaAgentViews.shared.showTerminal(card, true)
        if let pane { cardController?.focusSurface(pane) }
    }

    func showView() {
        OrcaAgentViews.shared.showTerminal(card, false)
    }

    // MARK: - The top bar

    /// How tall the card's header is above the view, and its first row, where the view's top bar sits.
    @Published private(set) var headerTop: CGFloat = 0
    @Published private(set) var headerRow: CGFloat = 0

    func setHeader(top: CGFloat, row: CGFloat) {
        if headerTop != top { headerTop = top }
        if headerRow != row { headerRow = row }
    }

    var status: OrcaAgentStatus {
        guard runsClaude else { return .quit }
        if asksOwner { return .needsYou }
        if working { return .working }
        if stoppedAt != nil { return .stopped }
        if wait == .failed { return .failed }
        guard let last = items.last else { return .ready }
        switch last.kind {
        case .output: return .ready
        case .stopped: return .stopped
        case .you: return latestPromptID == last.id && last.turnEnd == nil ? .ready : .done
        default: return .done
        }
    }

    /// Claude's last reply in the shown pane's conversation, read from its file now: the view stops
    /// reading while the terminal shows.
    func freshLastReply() -> String? {
        guard let id = paneID, let path = ClaudeRuntime.shared.conversation(id), let read = Self.read(path, from: 0, first: 0) else { return nil }
        for item in read.items.reversed() { if case .reply(let text) = item.kind { return text } }
        return nil
    }

    /// Compact and Clear type into Claude only while it's idle with nothing held.
    var takesCommands: Bool { runsClaude && !working && !asksOwner && held == nil && !sendingHere }

    /// The card's menu at the pointer, with the Wex view's own items.
    func openCardMenu() {
        guard let card = cardController, let cardView = card.canvas?.views[card.id] else { return }
        let menu = cardView.cardMenu
        let point = NSApp.currentEvent.map { cardView.convert($0.locationInWindow, from: nil) }
            ?? NSPoint(x: cardView.bounds.maxX - 40, y: headerRow)
        menu.popUp(positioning: nil, at: point, in: cardView)
    }
}

// MARK: - The view

struct OrcaAgentViewRoot: View {
    @ObservedObject var model: OrcaAgentFeed
    @ObservedObject var captain = OrcaCaptain.shared

    private var isCaptain: Bool { model.paneID.map { captain.isCaptain($0) } ?? false }

    var body: some View {
        if isCaptain {
            if model.showing {
                OrcaAgentConversation(model: model)
            } else {
                Button { model.showView() } label: {
                    HStack(spacing: 6) {
                        OrcaCaptainCompass(size: 12)
                        Text("Show chat")
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OrcaCaptainPalette.amberBright)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Capsule().fill(WexTheme.surfaceRaised))
                    .overlay(Capsule().stroke(OrcaCaptainPalette.amberBorder))
                }
                .buttonStyle(OrcaMonitorPressStyle())
                .help("Return to Captain chat")
                .accessibilityLabel("Show Captain chat")
            }
        } else if model.showing {
            VStack(spacing: 0) {
                OrcaAgentHeaderBar(model: model)
                    .frame(height: model.headerRow)
                    .frame(maxWidth: .infinity, minHeight: model.headerTop, maxHeight: model.headerTop, alignment: .top)
                OrcaAgentConversation(model: model)
            }
        } else {
            OrcaAgentHeaderBar(model: model)
        }
    }
}

struct OrcaAgentConversation: View {
    @ObservedObject var model: OrcaAgentFeed
    @ObservedObject var runtime = ClaudeRuntime.shared
    @ObservedObject var captain = OrcaCaptain.shared
    @State private var draft = ""
    @State private var opened: Set<Int> = []
    /// The steps whose patch or output card is open, by tool call.
    @State private var cards: Set<String> = []
    /// The card just opened, to scroll into view.
    @State private var reveal: String?
    /// Bumped by each change of the room above the box; only the last one scrolls.
    @State private var settling = 0
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isCaptain: Bool { model.paneID.map { captain.isCaptain($0) } ?? false }
    private var zone: String? { model.paneID.flatMap { captain.zones[$0]?.name } }
    private var needYou: Int { model.paneID.flatMap { captain.zones[$0]?.needYou } ?? 0 }
    private var zoneTerminals: [String] { model.paneID.flatMap { captain.zones[$0]?.terminals } ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            if isCaptain {
                OrcaCaptainHeaderView(zone: zone) { model.showTerminal() }
                Rectangle().fill(OrcaCaptainMetrics.barRule).frame(height: 1)
            }
            conversation
            bottom
        }
        .modifier(OrcaAgentTerminalFrame(on: !isCaptain))
        .background(isCaptain ? OrcaCaptainMetrics.pane : OrcaAgentLook.surface)
        .onChange(of: model.focusTick) { _, _ in
            // The card above the box takes the keyboard while Claude asks.
            guard isCaptain || !model.asksOwner else { return }
            // Set again even when SwiftUI still thinks the box has it: AppKit may have moved the keyboard.
            focused = false
            DispatchQueue.main.async { focused = true }
        }
        .onAppear {
            draft = model.draft
            focused = true
        }
        .onChange(of: draft) { _, words in model.keep(draft: words) }
        .onChange(of: model.draftTick) { _, _ in draft = model.draft }
        .onChange(of: model.asksOwner) { _, asks in
            if asks, !isCaptain { focused = false }
        }
    }

    @ViewBuilder
    private var conversation: some View {
        if !model.runsClaude {
            if isCaptain {
                OrcaCaptainEmptyView(state: .notRunning, starting: model.starting) { model.startClaude() }
            } else {
                notRunning
            }
        } else if isCaptain, model.stuckStarting, model.held == nil {
            OrcaCaptainEmptyView(state: .asksFirst)
        } else if model.fresh {
            if isCaptain {
                OrcaCaptainEmptyView(state: .ready, zone: zone, needYou: needYou)
            } else {
                ready
            }
        } else if isCaptain && model.items.isEmpty && model.held == nil {
            OrcaCaptainEmptyView(state: .ready, zone: zone, needYou: needYou)
        } else if model.items.isEmpty && model.held == nil {
            reading
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    let all = groups, gap = isCaptain ? 18 : OrcaAgentLook.section
                    // The gaps go above each row, so none is left under the last line. The end stays in the
                    // stack: a jump to it finds its rows, where one outside lands on the stack's guessed height.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(all, id: \.id) { group($0).padding(.top, $0.id == all.first?.id ? 0 : gap) }
                        if let held = model.held {
                            SwiftUI.Group {
                                if isCaptain { heldRow(held) } else { queuedPrompt(held) }
                            }
                            .padding(.top, all.isEmpty ? 0 : gap)
                        }
                        Color.clear.frame(height: 1).padding(.top, isCaptain ? 18 : 0).id("end")
                    }
                    .padding(isCaptain ? EdgeInsets(top: 22, leading: 28, bottom: 12, trailing: 28)
                        : EdgeInsets(top: OrcaAgentLook.halfGap, leading: OrcaAgentLook.halfGap, bottom: 0, trailing: OrcaAgentLook.halfGap))
                    .frame(maxWidth: isCaptain ? 760 : .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .modifier(OrcaAgentKeepsEnd { reader.scrollTo("end", anchor: .bottom) })
                .onAppear { reader.scrollTo("end", anchor: .bottom) }
                .onChange(of: model.items.last) { _, _ in
                    reader.scrollTo("end", anchor: .bottom)
                    // Back from the terminal, a folded ask and the new rows change the room after this scroll.
                    if !model.asksOwner { settle(reader) }
                }
                .onChange(of: model.showing) { _, showing in
                    if showing { settle(reader) }
                }
                .onChange(of: model.held) { _, _ in reader.scrollTo("end", anchor: .bottom) }
                .onChange(of: model.status) { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { reader.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: model.wait) { _, _ in
                    // After the card above the box has taken its room.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { reader.scrollTo("end", anchor: .bottom) }
                }
                // The ask card grows as Claude's menu is read: once it settles, the asking step sits just above it.
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                    if model.asksOwner, !isCaptain { settle(reader) }
                }
                .onChange(of: model.asksOwner) { _, asks in
                    if asks, !isCaptain { settle(reader) }
                }
                .onChange(of: model.helpers) { _, _ in
                    DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: captain.revision) { _, _ in
                    DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: reveal) { _, card in
                    // A card opened near the bottom comes into view, without jumping to the end.
                    guard let card else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo(card, anchor: nil) }
                        reveal = nil
                    }
                }
                // A click in the conversation while Claude asks gives the keyboard back to the card.
                .simultaneousGesture(TapGesture().onEnded {
                    if model.asksOwner, !isCaptain { model.focusTick += 1 }
                })
            }
        }
    }

    /// Scrolls to the end once the room above the box stops changing: a scroll in the middle of the ask
    /// card's own animation can leave the conversation blank.
    private func settle(_ reader: ScrollViewProxy) {
        settling += 1
        let tick = settling
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard tick == settling else { return }
            // A plan is read from its top: a short one ends just above the card, a long one starts at its first line.
            if case .plan(let item)? = OrcaAgentAskKind.of(model) {
                reader.scrollTo(item.id, anchor: .top)
            } else {
                reader.scrollTo("end", anchor: .bottom)
            }
        }
    }

    /// A new card: Claude waits, with a few things to ask it.
    private var ready: some View { OrcaAgentStart(model: model) }

    /// Claude runs here, and its conversation isn't read yet.
    private var reading: some View {
        Text("Reading the conversation…").font(OrcaAgentLook.mono).foregroundStyle(WexTheme.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The terminal runs no Claude: it quit, crashed, or never started.
    private var notRunning: some View {
        VStack(spacing: 10) {
            Text("Claude isn't running here").font(OrcaAgentLook.mono).foregroundStyle(WexTheme.textPrimary)
            Text("It quit or hasn't started. Its conversation is saved; start it again in the terminal.")
                .orcaAgentLines().foregroundStyle(WexTheme.textSecondary).multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button { model.showTerminal() } label: { Label("Open terminal", systemImage: "terminal") }
                .buttonStyle(OrcaAgentActionStyle(kind: .neutral))
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Steps in a row fold into one line.
    private struct Group: Identifiable {
        let id: Int
        var item: OrcaAgentItem?
        var steps: [String] = []
        var stepItems: [OrcaAgentItem] = []
    }

    private var groups: [Group] {
        var groups: [Group] = []
        for item in model.items {
            if isCaptain, case .reply = item.kind, let last = groups.last, last.item == nil {
                groups[groups.count - 1] = Group(id: last.id, item: item, steps: last.steps)
                continue
            }
            if case .step(let words) = item.kind {
                if let last = groups.last, last.item == nil {
                    groups[groups.count - 1].steps.append(words)
                    groups[groups.count - 1].stepItems.append(item)
                } else {
                    groups.append(Group(id: item.id, steps: [words], stepItems: [item]))
                }
            } else {
                groups.append(Group(id: item.id, item: item))
            }
        }
        return groups
    }

    @ViewBuilder
    private func group(_ group: Group) -> some View {
        if let item = group.item {
            switch item.kind {
            case .you(let text):
                if isCaptain { you(text) } else { OrcaAgentRequest(text: text, time: requestTime(item)) }
            case .reply(let text):
                if let pane = model.paneID, isCaptain {
                    captainReply(text, group: group, item: item, pane: pane)
                } else {
                    reply(text)
                }
            case .output(let printed):
                if !isCaptain { output(printed) }
            case .plan(let text):
                if !isCaptain {
                    let result = item.toolID.flatMap { model.toolResults[$0] }
                    OrcaAgentPlanCard(text: text, file: item.planFile, approved: result.map { !$0.declined && !$0.stopped && !$0.failed } ?? false)
                }
            case .stopped:
                if !isCaptain { stoppedNote }
            case .step: EmptyView()
            }
        } else if !isCaptain {
            steps(group)
        }
    }

    /// The mockup's reply: promises pinned on the right above it, the Captain's mark and name, the words
    /// indented under them with terminal chips, then cards and the folded steps as sources.
    private func captainReply(_ text: String, group: Group, item: OrcaAgentItem, pane: UUID) -> some View {
        let parts = captain.attachments(for: item.id, items: model.items, pane: pane)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(parts.filter { $0.promise != nil }) { part in
                HStack {
                    Spacer(minLength: 40)
                    OrcaCaptainAttachmentView(part: part, pane: pane, captain: captain, extras: false)
                }
                .padding(.bottom, 18)
            }
            OrcaCaptainSpeakerHeader().padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 0) {
                OrcaCaptainWords(text: text, terminals: zoneTerminals) { captain.visit($0, from: pane) }
                let cards = parts.filter { $0.promise == nil && ($0.decision != nil || $0.rule != nil || $0.receipt != nil || $0.result != nil) }
                ForEach(cards) { part in
                    OrcaCaptainAttachmentView(part: part, pane: pane, captain: captain, extras: false).padding(.top, 12)
                }
                let named = parts.flatMap { $0.terminals ?? [] }.filter { OrcaCaptainWords.whole($0, in: text[...]) == nil }
                if !named.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(named, id: \.self) { name in OrcaCaptainTerminalChip(name: name) { captain.visit(name, from: pane) } }
                    }
                    .padding(.top, 10)
                }
                let found = group.steps + parts.flatMap { $0.sources ?? [] }
                if !found.isEmpty { sources(group.id, found) }
            }
            .padding(.leading, 30)
        }
    }

    private func sources(_ id: Int, _ lines: [String]) -> some View {
        let open = opened.contains(id)
        let toggle = { if open { opened.remove(id) } else { opened.insert(id) } }
        return VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) {
                HStack(spacing: 5) {
                    Text("Show sources")
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(OrcaCaptainPalette.textTertiary)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(OrcaMonitorPressStyle())
            .modifier(WexKeyFocus(radius: 6, action: toggle))
            .accessibilityLabel(open ? "Hide sources" : "Show sources")
            if open {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, step in
                        Text(step).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(WexTheme.textSecondary)
                .lineSpacing(4)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 8).fill(WexTheme.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(WexTheme.rowRule))
            }
        }
        .padding(.top, 8)
    }

    private func you(_ text: String) -> some View {
        HStack {
            Spacer(minLength: 60)
            if isCaptain {
                let shape = UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14,
                                                   bottomTrailingRadius: 4, topTrailingRadius: 14, style: .continuous)
                Text(text).font(.system(size: 13.5)).foregroundStyle(WexTheme.textPrimary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .lineLimit(12)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(shape.fill(OrcaCaptainMetrics.raised))
                    .overlay(shape.strokeBorder(WexTheme.rowRule))
            }
        }
    }

    /// What the request row says on its right: the turn's time, live while it runs.
    private func requestTime(_ item: OrcaAgentItem) -> OrcaAgentRequest.Time {
        if let index = model.items.firstIndex(where: { $0.id == item.id }), model.items.indices.contains(index + 1),
           case .output = model.items[index + 1].kind { return .local }
        let latest = item.id == model.latestPromptID
        guard let start = item.at else { return .none }
        if latest, !model.working, model.stoppedAt != nil || Self.stopped(after: item, in: model.items) {
            return .stopped(OrcaAgentElapsed.turn(from: start, to: item.turnEnd ?? model.stoppedAt ?? start))
        }
        if latest, model.asksOwner { return .waiting(start) }
        if latest, model.working { return .live(start) }
        return item.turnEnd.map { .took(OrcaAgentElapsed.turn(from: start, to: $0)) } ?? .none
    }

    /// Whether the turn `prompt` starts ended with you stopping it.
    static func stopped(after prompt: OrcaAgentItem, in items: [OrcaAgentItem]) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == prompt.id }) else { return false }
        return items[(index + 1)...].prefix { if case .you = $0.kind { false } else { true } }.contains { $0.kind == .stopped }
    }

    /// A row on the icon column's grid: its mark centred in the column, its content at the text inset.
    private func row<Mark: View, Content: View>(@ViewBuilder mark: () -> Mark, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: OrcaAgentLook.iconGap) {
            OrcaAgentIconColumn { mark() }.frame(height: OrcaAgentLook.line)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, OrcaAgentLook.gutter).padding(.trailing, OrcaAgentLook.trailing)
    }

    private func reply(_ text: String) -> some View {
        row {
            OrcaAgentReplyDot()
        } content: {
            OrcaAgentReply(text: text)
        }
    }

    /// The quiet line after a turn you stopped.
    private var stoppedNote: some View {
        row {
            RoundedRectangle(cornerRadius: 2).fill(OrcaAgentLook.faint).frame(width: 8, height: 8)
        } content: {
            Text("You stopped Claude.").orcaAgentLines().foregroundStyle(OrcaAgentLook.faint)
        }
    }

    /// What a slash command printed: /context as its chart, anything else as plain words.
    private func output(_ printed: String) -> some View {
        row {
            OrcaAgentReplyDot()
        } content: {
            if let context = OrcaAgentContext.parse(printed), !context.parts.isEmpty {
                OrcaAgentContextView(context: context)
            } else {
                Text(OrcaAgentANSI.strip(printed)).orcaAgentLines()
                    .foregroundStyle(OrcaAgentLook.body).textSelection(.enabled)
            }
        }
    }

    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private func steps(_ group: Group) -> some View {
        let live = (model.working || model.asksOwner) && group.stepItems.last?.id == model.items.last?.id
        let folds = group.stepItems.count > 2 && !live
        let open = opened.contains(group.id) || !folds
        let edit = group.stepItems.last { $0.diff?.hasChanges == true }
        let toggle = {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            if open { opened.remove(group.id) } else { opened.insert(group.id) }
        }
        return VStack(alignment: .leading, spacing: 0) {
            if folds {
                HStack(spacing: OrcaAgentLook.halfGap) {
                    Button(action: toggle) {
                        HStack(spacing: OrcaAgentLook.stepGap) {
                            OrcaAgentIconColumn {
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                                    .rotationEffect(.degrees(open ? 90 : 0))
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: open)
                            }
                            Text("\(group.stepItems.count) steps").fixedSize()
                            if !open {
                                Text("· " + TurnMask.masked(group.steps.last ?? "")).foregroundStyle(OrcaAgentLook.faint).lineLimit(1)
                            }
                        }
                        .font(OrcaAgentLook.mono).foregroundStyle(OrcaAgentLook.muted)
                        .padding(.leading, OrcaAgentLook.gutter).padding(.trailing, OrcaAgentLook.halfGap)
                        .frame(height: OrcaAgentLook.row)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(OrcaAgentHoverStyle(tone: OrcaAgentLook.panel))
                    .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner, action: toggle))
                    .accessibilityLabel(open ? "Fold \(group.stepItems.count) steps" : "Show \(group.stepItems.count) steps")
                    .help(open ? "Fold the steps" : "Show each step")
                    if !open, let edit { diffChip(edit).padding(.leading, 6) }
                }
                if !open, let edit { cardsUnder(edit, result: nil) }
            }
            if open {
                ForEach(group.stepItems) { item in
                    let last = item.id == group.stepItems.last?.id
                    let result = item.toolID.flatMap { model.toolResults[$0] }
                    let helper = item.toolID.flatMap { model.helpers[$0] }
                    let helping = helper.map { Self.helperRunning($0, result: result) } ?? false
                    let stopped = last && result == nil && model.stoppedAt != nil && group.stepItems.last?.id == model.items.last?.id
                    stepLine(item, running: !stopped && (helping || (live && last && result == nil)), result: result, last: last, stopped: stopped,
                             tags: Self.tags(item, helper), end: helper.flatMap { Self.helperEnd($0, result: result) })
                    cardsUnder(item, result: result)
                    if let helper, !helper.steps.isEmpty { helperSteps(helper, running: helping) }
                }
            }
        }
        // A step's row is taller than its line: this keeps the gaps around the steps the same as between words.
        .padding(.vertical, (OrcaAgentLook.line - OrcaAgentLook.row) / 2)
        .padding(.leading, OrcaAgentLook.stepIndent)
    }

    /// Whether a helper still works: its meta file says so, or, when it doesn't, its call has no result yet.
    static func helperRunning(_ helper: OrcaAgentHelper, result: OrcaAgentResult?) -> Bool {
        helper.finished.map { !$0 } ?? (result == nil)
    }

    private static func helperEnd(_ helper: OrcaAgentHelper, result: OrcaAgentResult?) -> Date? {
        helper.results.values.map(\.at).max() ?? result?.at
    }

    /// A helper's quiet notes: "background" and its model, once each.
    private static func tags(_ item: OrcaAgentItem, _ helper: OrcaAgentHelper?) -> [String] {
        var tags = item.tags
        if helper?.background == true, !tags.contains("background") { tags.insert("background", at: 0) }
        if let model = helper?.model, !tags.contains(model) { tags.append(model) }
        return tags
    }

    /// One step: its icon, its words (red when it failed), its chips, and its time on the right.
    private func stepLine(_ item: OrcaAgentItem, running: Bool, result: OrcaAgentResult?, last: Bool, stopped: Bool = false,
                          tags: [String] = [], end: Date? = nil) -> some View {
        let failed = result?.failed == true
        let halted = stopped || result?.stopped == true || result?.declined == true
        return HStack(spacing: OrcaAgentLook.stepGap) {
            OrcaAgentStepIcon(tool: item.tool, running: running, failed: failed, stopped: halted)
            if let answers = result?.answers, let ask = item.ask {
                (Text(ask.questions.count == 1 ? "Asked a question" : "Asked \(ask.questions.count) questions")
                    .foregroundStyle(OrcaAgentLook.muted)
                    + Text(" · " + answers.joined(separator: ", ")).foregroundStyle(OrcaAgentLook.amber))
                    .font(OrcaAgentLook.mono).lineLimit(1).truncationMode(.tail)
            } else if case .step(let words) = item.kind {
                Text(TurnMask.masked(words)).font(OrcaAgentLook.mono)
                    .strikethrough(halted, color: OrcaAgentLook.muted.opacity(0.35))
                    .foregroundStyle(failed ? OrcaAgentLook.red : running ? OrcaAgentLook.text : OrcaAgentLook.muted)
                    .lineLimit(1).truncationMode(.tail)
            }
            HStack(spacing: OrcaAgentLook.halfGap) {
                ForEach(tags, id: \.self) { tag in
                    Text("· " + tag).font(OrcaAgentLook.small).foregroundStyle(OrcaAgentLook.faint).fixedSize()
                }
                SwiftUI.Group {
                    diffChip(item)
                    if failed, result?.output != nil { outputChip(item) }
                }
                .padding(.leading, OrcaAgentLook.gutter)
            }
            .padding(.leading, OrcaAgentLook.halfGap - OrcaAgentLook.stepGap + 4)
            Spacer(minLength: 0)
            SwiftUI.Group {
                if halted {
                    Text(result?.declined == true ? "declined" : "stopped").foregroundStyle(OrcaAgentLook.faint)
                } else if running, let start = item.at {
                    OrcaAgentCountUp(start: start).foregroundStyle(OrcaAgentLook.muted)
                } else if failed, let exit = result?.exit {
                    Text("exit \(exit)").foregroundStyle(OrcaAgentLook.red)
                } else if let start = item.at, let end = end ?? result?.at {
                    Text(OrcaAgentElapsed.step(from: start, to: end)).foregroundStyle(failed ? OrcaAgentLook.red : OrcaAgentLook.faint)
                }
            }
            .font(OrcaAgentLook.small).monospacedDigit().fixedSize()
        }
        .frame(height: OrcaAgentLook.row)
        .padding(.leading, OrcaAgentLook.gutter).padding(.trailing, OrcaAgentLook.trailing)
        .overlay(alignment: .topLeading) {
            if !last {
                Rectangle().fill(OrcaAgentLook.line2).frame(width: 1, height: 8)
                    .offset(x: OrcaAgentLook.gutter + OrcaAgentLook.iconColumn / 2 - 0.5, y: 20)
            }
        }
    }

    /// A helper's own steps, nested under its row on a quiet rail.
    private func helperSteps(_ helper: OrcaAgentHelper, running: Bool) -> some View {
        let shown = helper.steps.suffix(6)
        return VStack(alignment: .leading, spacing: 0) {
            if helper.total > shown.count {
                Text("\(helper.total - shown.count) earlier steps").font(OrcaAgentLook.mono).foregroundStyle(OrcaAgentLook.faint)
                    .frame(height: OrcaAgentLook.row).padding(.leading, OrcaAgentLook.stepInset)
            }
            ForEach(shown) { step in
                let last = step.id == helper.steps.last?.id
                let result = step.toolID.flatMap { helper.results[$0] }
                stepLine(step, running: running && last && result == nil, result: result, last: last)
                cardsUnder(step, result: result)
            }
        }
        // The rail runs under its helper's mark, and its steps' marks start in the text column.
        .padding(.leading, OrcaAgentLook.stepInset - OrcaAgentLook.gutter - Self.rail)
        .overlay(alignment: .leading) { Rectangle().fill(OrcaAgentLook.line2).frame(width: 1) }
        .padding(.leading, Self.rail)
    }

    private static let rail = OrcaAgentLook.gutter + OrcaAgentLook.iconColumn / 2 - 0.5

    private static func key(_ item: OrcaAgentItem) -> String { item.toolID ?? "item-\(item.id)" }

    private func toggleCard(_ key: String) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            if cards.contains(key) { cards.remove(key) } else { cards.insert(key) }
        }
        if cards.contains(key) { reveal = "card:" + key }
    }

    @ViewBuilder
    private func diffChip(_ item: OrcaAgentItem) -> some View {
        if let diff = item.diff, diff.hasChanges {
            let key = "diff:" + Self.key(item)
            let open = cards.contains(key)
            OrcaAgentChip(open: open, tone: nil, help: open ? "Hide the change" : "Show the change", action: { toggleCard(key) }, label: {
                HStack(spacing: 4) {
                    Text("+\(diff.added)").foregroundStyle(OrcaAgentLook.green)
                    if diff.removed > 0 { Text("−\(diff.removed)").foregroundStyle(OrcaAgentLook.red) }
                }
            })
            .accessibilityLabel(open ? "Hide the change" : "Show \(diff.added) additions and \(diff.removed) removals")
        }
    }

    private func outputChip(_ item: OrcaAgentItem) -> some View {
        let key = "out:" + Self.key(item)
        let open = cards.contains(key)
        return OrcaAgentChip(open: open, tone: OrcaAgentLook.red, help: open ? "Hide the output" : "Show the output",
                             action: { toggleCard(key) }, label: { Text(open ? "Hide output" : "Output") })
        .accessibilityLabel(open ? "Hide the output" : "Show the output")
    }

    /// The patch or output card a step's chip opened.
    @ViewBuilder
    private func cardsUnder(_ item: OrcaAgentItem, result: OrcaAgentResult?) -> some View {
        let key = Self.key(item)
        if cards.contains("diff:" + key), let diff = item.diff {
            OrcaAgentPatchCard(diff: diff).modifier(OrcaAgentUnderStep())
                .id("card:diff:" + key)
                .transition(.opacity.combined(with: .offset(y: -3)))
        }
        if cards.contains("out:" + key), let output = result?.output {
            OrcaAgentOutputCard(title: "Output", output: output).modifier(OrcaAgentUnderStep())
                .id("card:out:" + key)
                .transition(.opacity.combined(with: .offset(y: -3)))
        }
    }

    /// Your next message, waiting until Claude is done, with Edit and Cancel.
    private func queuedPrompt(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: OrcaAgentLook.bandCorner)
        return HStack(spacing: OrcaAgentLook.iconGap) {
            Text("❯").fontWeight(.medium).foregroundStyle(OrcaAgentLook.orange).frame(width: OrcaAgentLook.iconColumn)
            Text(text).foregroundStyle(OrcaAgentLook.muted).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(text)
            HStack(spacing: 2) {
                Text("Queued").font(OrcaAgentLook.small).foregroundStyle(OrcaAgentLook.faint).padding(.trailing, OrcaAgentLook.halfGap)
                OrcaAgentMiniLink(title: "Edit", help: "Edit the queued message") {
                    if let held = model.takeHeld() { draft = draft.isEmpty ? held : held + "\n" + draft }
                    focused = true
                }
                OrcaAgentMiniLink(title: "Cancel", help: "Don't send the queued message", danger: true) { model.dropHeld() }
            }
        }
        .font(OrcaAgentLook.mono)
        .padding(.leading, OrcaAgentLook.gutter).padding(.trailing, OrcaAgentLook.halfGap)
        .frame(height: OrcaAgentLook.bar)
        .overlay(shape.strokeBorder(OrcaAgentLook.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        .transition(.opacity.combined(with: .offset(y: 4)))
    }

    private func heldRow(_ text: String) -> some View {
        HStack {
            Spacer(minLength: 60)
            VStack(alignment: .trailing, spacing: 4) {
                Text(text).font(.system(size: 13)).foregroundStyle(WexTheme.textSecondary).lineLimit(6)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12).stroke(isCaptain ? WexTheme.rowRule : OrcaAgentLook.ruleStrong, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                HStack(spacing: 8) {
                    Text(isCaptain ? "Sends when Claude is done" : "Queued · sends when Claude finishes").font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary)
                    if !isCaptain {
                        Button("Edit") {
                            if let held = model.takeHeld() { draft = draft.isEmpty ? held : held + "\n" + draft }
                            focused = true
                        }
                        .buttonStyle(OrcaAgentHoverStyle())
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(WexTheme.textPrimary)
                    }
                    Button("Cancel") { model.dropHeld() }
                        .buttonStyle(OrcaMonitorPressStyle())
                        .font(.system(size: 10.5)).foregroundStyle(WexTheme.accent)
                }
            }
        }
    }

    // MARK: - Bottom

    @ViewBuilder
    private var bottom: some View {
        if isCaptain { captainBottom } else { plainBottom }
    }

    /// The mockup's dock: suggestions, then one box with the amber send inside it.
    private var captainBottom: some View {
        VStack(alignment: .leading, spacing: 9) {
            status
            if let pane = model.paneID, captain.pending(pane) == nil, !model.working, !model.stuckStarting, model.held == nil {
                OrcaCaptainSuggestionsView(quiet: model.items.isEmpty) { model.send($0) }
            }
            HStack(spacing: 8) {
                TextField("", text: $draft, prompt: Text("Ask Captain or give a direction…")
                    .foregroundStyle(OrcaCaptainPalette.textTertiary), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .lineLimit(1...8)
                    .focused($focused)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(OrcaCaptainPalette.amberInk)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(OrcaCaptainPalette.amber))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(OrcaCaptainPalette.amberBright))
                }
                .buttonStyle(OrcaMonitorPressStyle())
                .help("Send (Return)")
                .accessibilityLabel("Send message")
            }
            .padding(.leading, 14).padding([.trailing, .vertical], 6)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(OrcaCaptainMetrics.inset))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(focused ? OrcaCaptainPalette.amber : OrcaCaptainMetrics.hairline))
            .background(RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                .stroke(OrcaCaptainPalette.amber.opacity(focused ? 0.2 : 0), lineWidth: 2.5).padding(-1.25))
            if let note = model.note {
                Text(note).font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 24, bottom: 18, trailing: 24))
        .disabled(!model.runsClaude)
    }

    /// Claude's ask or error, a note on why a send didn't go, then the box: the box keeps its place.
    private var plainBottom: some View {
        VStack(alignment: .leading, spacing: OrcaAgentLook.gap) {
            status
            if let note = model.note {
                Text(note).orcaAgentLines().foregroundStyle(OrcaAgentLook.muted).padding(.leading, OrcaAgentLook.textInset)
            }
            OrcaAgentComposer(model: model, draft: $draft, focus: $focused,
                              busy: model.working && !model.asksOwner, send: send)
                .disabled(!model.runsClaude)
                .opacity(model.runsClaude ? 1 : 0.5)
        }
        .padding(EdgeInsets(top: 13, leading: OrcaAgentLook.halfGap, bottom: OrcaAgentLook.halfGap, trailing: OrcaAgentLook.halfGap))
    }

    @ViewBuilder
    private var status: some View {
        if isCaptain {
            captainStatus
        } else {
            switch model.wait {
            case .permission?, .question?:
                if let kind = OrcaAgentAskKind.of(model) { OrcaAgentDock(model: model, kind: kind).id(kind.key) }
            case .failed? where !model.working:
                HStack(spacing: OrcaAgentLook.iconGap) {
                    OrcaAgentIconColumn { Image(systemName: "exclamationmark.octagon.fill").font(.system(size: 12)).foregroundStyle(OrcaAgentLook.red) }
                    Text("Claude's turn ended with an error.").font(OrcaAgentLook.mono).foregroundStyle(WexTheme.textPrimary)
                    Spacer(minLength: 4)
                    Button("Show output") { model.showTerminal() }.buttonStyle(OrcaAgentActionStyle(kind: .quiet))
                }
                .padding(.leading, OrcaAgentLook.gutter).padding(.trailing, OrcaAgentLook.halfGap).padding(.vertical, OrcaAgentLook.halfGap)
                .background(RoundedRectangle(cornerRadius: OrcaAgentLook.cardCorner).fill(OrcaAgentLook.red.opacity(0.11)))
            default: EmptyView()
            }
        }
    }

    @ViewBuilder
    private var captainStatus: some View {
        switch model.wait {
        case .permission?:
            HStack(spacing: 8) {
                Circle().fill(Color.orange).frame(width: 7, height: 7)
                Text("Claude asks: \(model.asking ?? "may it go on?")").font(.system(size: 12)).foregroundStyle(WexTheme.textPrimary)
                    .lineLimit(2)
                Spacer()
                Button("Deny") { model.answer(false) }.buttonStyle(OrcaAgentChoiceStyle(primary: false))
                Button("Allow") { model.answer(true) }.buttonStyle(OrcaAgentChoiceStyle(primary: true))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
        case .question?:
            HStack(spacing: 8) {
                Circle().fill(Color.orange).frame(width: 7, height: 7)
                Text("Claude has a question for you.").font(.system(size: 12)).foregroundStyle(WexTheme.textPrimary)
                Spacer()
                Button("Answer in the terminal") { model.showTerminal() }.buttonStyle(OrcaAgentChoiceStyle(primary: true))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
        default:
            if model.stuckStarting {
                HStack(spacing: 8) {
                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                    Text("Claude hasn't started. It may be asking you something.").font(.system(size: 12)).foregroundStyle(WexTheme.textPrimary)
                    Spacer()
                    Button("Answer in the terminal") { model.showTerminal() }.buttonStyle(OrcaAgentChoiceStyle(primary: true))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
            } else if model.working {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text(model.step ?? "Thinking…").font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary).lineLimit(1)
                }
            }
        }
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        // While Claude asks, the words answer it: a message would only wait for the answer.
        if !isCaptain, model.asksOwner, OrcaAgentAskKind.of(model)?.takesWords == true {
            model.typedAnswer = text.trimmingCharacters(in: .whitespacesAndNewlines)
            draft = ""
            return
        }
        if model.send(text) { draft = "" }
    }
}

/// The frame a terminal has in its card: space all round, a thin edge and the shell's dark inside.
struct OrcaAgentTerminalFrame: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: on ? OrcaAgentLook.frameCorner : 0, style: .circular)
        content
            .padding(on ? 1 : 0)
            .background(shape.fill(on ? OrcaAgentLook.shell : .clear))
            .clipShape(shape)
            .overlay(shape.strokeBorder(on ? OrcaAgentLook.text.opacity(0.06) : .clear))
            .padding(on ? OrcaAgentLook.frameInset : 0)
    }
}

/// Keeps the last line above the box when the box grows as you type, unless you've scrolled up, and brings
/// it back when the conversation turns out shorter than guessed: a long one's rows are measured only as they
/// show, so the first jump to the end can land past it, on nothing.
struct OrcaAgentKeepsEnd: ViewModifier {
    let toEnd: () -> Void

    private struct Place: Equatable {
        var height: CGFloat
        var atEnd: Bool
        var pastEnd: Bool
    }

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: Place.self) { scroll in
                Place(height: scroll.containerSize.height, atEnd: scroll.visibleRect.maxY >= scroll.contentSize.height - 2,
                      pastEnd: scroll.visibleRect.maxY > scroll.contentSize.height + 2)
            } action: { old, new in
                if new.pastEnd || old.atEnd && new.height < old.height { DispatchQueue.main.async(execute: toEnd) }
            }
        } else {
            content
        }
    }
}

/// A card a step's chip opened: from the step's text to where every row ends.
struct OrcaAgentUnderStep: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.leading, OrcaAgentLook.stepInset).padding(.trailing, OrcaAgentLook.trailing)
            .padding(.vertical, OrcaAgentLook.halfGap)
    }
}

/// Allow and Deny: a filled button and a quiet one, lighter on hover and smaller pressed.
struct OrcaAgentChoiceStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        Choice(configuration: configuration, primary: primary)
    }

    private struct Choice: View {
        let configuration: Configuration
        let primary: Bool
        @State private var hovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(primary ? Color.white : WexTheme.textPrimary)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(primary ? WexTheme.accent : WexTheme.surfaceRaised))
                .brightness(hovered ? 0.1 : 0)
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
        }
    }
}
#endif
