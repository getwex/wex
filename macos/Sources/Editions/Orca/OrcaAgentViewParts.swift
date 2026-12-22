#if os(macOS)
import AppKit
import SwiftUI

/// Claude's permission mode, as its footer says it ("⏸ plan mode on").
enum OrcaAgentMode: Equatable {
    case normal, acceptEdits, plan, auto, bypass
}

/// The approved mockup's tokens (Gemini r5): colors, one mono face at one size, and the corner scale.
enum OrcaAgentLook {
    static let header = Color(losttyHex: 0x141218)
    static let surface = Color(losttyHex: 0x17151B)
    static let raised = Color(losttyHex: 0x1D1A23)
    static let hover = Color(losttyHex: 0x24202C)
    static let press = Color(losttyHex: 0x2A2533)
    static let well = Color(losttyHex: 0x100E14)
    static let rule = Color(losttyHex: 0x2C2833)
    static let ruleStrong = Color(losttyHex: 0x3E3949)
    static let text = Color(losttyHex: 0xF4F1F6)
    static let body = Color(losttyHex: 0xEAE5EF)
    static let muted = Color(losttyHex: 0xA39CAA)
    static let step = muted
    static let faint = Color(losttyHex: 0x6F6978)
    static let icon = Color(losttyHex: 0x8F8899)
    static let amber = Color(losttyHex: 0xE0A93B)
    static let green = Color(losttyHex: 0x3DD68C)
    static let red = Color(losttyHex: 0xF25C69)
    static let orange = Color(losttyHex: 0xD97757)
    static let codeBack = Color(losttyHex: 0x110F15)
    static let codeBar = Color(losttyHex: 0x1F1C25)
    static let tableBand = Color(losttyHex: 0x201D25)
    static let boxBack = Color(losttyHex: 0x1E1B24)
    static let boxRule = Color(losttyHex: 0x3B3544)
    static let boxHover = Color(losttyHex: 0x595167)
    static let boxFocus = Color(losttyHex: 0xAF674F)

    /// Corners: tags, controls, cards.
    static let tagCorner: CGFloat = 4
    static let controlCorner: CGFloat = 6
    static let cardCorner: CGFloat = 8

    static let mono = Font.system(size: 12, design: .monospaced)
    static let monoBold = Font.system(size: 12, weight: .semibold, design: .monospaced)
    static let small = Font.system(size: 10.5, design: .monospaced)
    static let tag = Font.system(size: 11, design: .monospaced)
    static let code = Font.system(size: 11.5, design: .monospaced)
    /// Added to the mono face's own line height for the mockup's 18-point lines.
    static let leading: CGFloat = 3.7
    /// Where every row's icon column starts, its width, and the gap to its text: the text starts at 30.
    static let gutter: CGFloat = 8
    static let iconColumn: CGFloat = 14
    static let iconGap: CGFloat = 8
    static let textInset: CGFloat = gutter + iconColumn + iconGap
}

/// What Claude's screen shows that its files don't: its mode and the menu it waits on.
enum OrcaAgentScreen {
    struct Option: Equatable, Identifiable {
        let number: Int
        let label: String
        /// The option's own lines under it: the rest of a long label, or its hint.
        var more: String?
        /// Claude's ❯ is on it.
        var pointed = false
        var id: Int { number }
    }

    /// What a menu asks about, from its question and options.
    enum Asks: Equatable {
        case plan
        /// An edit to the file it names, by its last path part.
        case edit(String)
        case command
    }

    /// The mode in the footer under Claude's input box; nil when no box shows (a menu hides it), so the
    /// last mode read stays.
    static func mode(_ screen: String) -> OrcaAgentMode? {
        let lines = TicketDelivery.lines(of: screen)
        guard let row = TicketDelivery.boxRow(in: lines),
              let close = lines[(row + 1)...].firstIndex(where: { TicketDelivery.isRule($0.text) }) else { return nil }
        for line in lines[(close + 1)...].map({ $0.text.lowercased() }) {
            if line.contains("⏸ plan mode on") { return .plan }
            guard line.contains("⏵") else { continue }
            if line.contains("accept edits on") { return .acceptEdits }
            if line.contains("bypass permissions on") { return .bypass }
            if line.contains("auto mode on") { return .auto }
        }
        return .normal
    }

    /// The numbered menu Claude waits on at the bottom of `screen`: "1. Yes", "2. Yes, and don't ask
    /// again…", "3. No". Only a live one: Claude's ❯ on one of its options, and no input box under it,
    /// which Claude hides while a menu waits; a numbered list in a reply is no menu.
    static func options(_ screen: String) -> [Option] { menu(screen)?.options ?? [] }

    /// The question above the live menu: "Do you want to proceed?", or the line that asks.
    static func question(_ screen: String) -> String? { menu(screen)?.question }

    private static func menu(_ screen: String) -> (options: [Option], question: String?)? {
        let raw = screen.split(separator: "\n", omittingEmptySubsequences: false).suffix(40).map(String.init)
        let lines = raw.map(option)
        guard let first = lines.lastIndex(where: { $0.number == 1 }) else { return nil }
        var options: [Option] = []
        for line in lines[first...] {
            if line.number == options.count + 1 {
                options.append(Option(number: options.count + 1, label: line.label, pointed: line.pointed))
            } else if line.number == nil, !line.text.isEmpty, !isFooter(line.text), let last = options.indices.last {
                options[last].more = options[last].more.map { $0 + " " + line.text } ?? line.text
            } else {
                break
            }
        }
        guard options.count >= 2, options.contains(where: \.pointed) else { return nil }
        let below = raw[first...].map { $0.trimmingCharacters(in: .whitespaces) }
        let box = below.indices.dropFirst().contains { below[$0].hasPrefix("❯") && TicketDelivery.isRule(below[$0 - 1]) }
        guard !box else { return nil }
        let question = lines[..<first].last { $0.number == nil && $0.text.hasSuffix("?") }?.text
        return (options, question)
    }

    private static func isFooter(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("esc to") || lower.contains("to navigate") || lower.hasPrefix("submit") || lower.hasPrefix("ctrl+")
            || lower.contains("tab to amend") || lower.hasPrefix("enter to")
    }

    /// What the menu asks about: a plan's start, an edit to a file, or a command; nil for no menu.
    static func asks(_ question: String?, _ options: [Option]) -> Asks? {
        guard !options.isEmpty else { return nil }
        let words = options.map { ($0.label + " " + ($0.more ?? "")).lowercased() }
        if words.contains(where: { $0.contains("manually approve") || $0.contains("keep planning") || $0.contains("clear context") }) {
            return .plan
        }
        if let question, let found = question.firstMatch(of: /^Do you want to (?:make this edit to|create|overwrite) (.+)\?$/) {
            return .edit((String(found.1) as NSString).lastPathComponent)
        }
        return .command
    }

    /// Whether `now`, read from the screen just before acting, is the very option `shown` was: its number
    /// and its words, spacing aside.
    static func same(_ shown: Option, as now: Option) -> Bool {
        shown.number == now.number && squeezed(shown.label + (shown.more ?? "")) == squeezed(now.label + (now.more ?? ""))
    }

    /// Whether the screen's `option` is the one labelled `label` (an AskUserQuestion option): its first
    /// line is the label's start, and its lines together begin with the whole label.
    static func offers(_ option: Option, _ label: String) -> Bool {
        let want = squeezed(label), first = squeezed(option.label)
        let cut = first.hasSuffix("…") ? String(first.dropLast()) : first
        return !want.isEmpty && squeezed(option.label + (option.more ?? "")).hasPrefix(want)
            && (want.hasPrefix(cut) || first == want)
    }

    private static func squeezed(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }))
    }

    /// A permission option in the card's words: a short label and a hint ("This once", "For touch").
    static func choice(_ option: Option) -> (label: String, hint: String?) {
        let label = option.label.replacingOccurrences(of: #"\s*\((esc|shift\+tab)\)$"#, with: "", options: .regularExpression)
        let full = option.more.map { label + " " + $0 } ?? label
        let lower = full.lowercased()
        if lower == "yes" { return ("Yes", "This once") }
        if lower.hasPrefix("no") { return ("No", "Tell Claude what to do instead") }
        if lower.contains("auto mode") { return ("Yes, and switch to auto mode", "Claude stops asking") }
        if lower.contains("accept edits") || lower.contains("allow all edits") { return ("Yes, and accept edits from now on", "For this session") }
        if let found = full.firstMatch(of: /(?i)don['’]t ask again for:? (.+?)(?: commands)?(?: in .*)?$/) {
            return ("Yes, and don't ask again", "For " + found.1.trimmingCharacters(in: CharacterSet(charactersIn: "` ")))
        }
        if let found = full.firstMatch(of: /(?i)always allow access to (.+?)(?: from this project)?$/) {
            return ("Yes, and don't ask again", "For " + (String(found.1) as NSString).lastPathComponent + "/")
        }
        let parts = full.components(separatedBy: " · ")
        return (parts[0], parts.count > 1 ? parts.dropFirst().joined(separator: " · ") : nil)
    }

    /// A plan's option in the card's words.
    static func planChoice(_ option: Option) -> (label: String, hint: String?) {
        let lower = option.label.lowercased()
        if lower.hasPrefix("tell claude") || lower.hasPrefix("no") { return ("Tell Claude what to change", "Write your own") }
        if lower.contains("clear context") { return (option.label, "Starts with a fresh context") }
        if lower.contains("bypass") { return ("Yes, and bypass permissions", "Claude stops asking") }
        if lower.contains("auto mode") { return ("Yes, and use auto mode", "Claude stops asking") }
        if lower.contains("accept edits") || lower.contains("auto-accept") { return ("Yes, and accept edits", "Claude edits without asking") }
        if lower.contains("manually") { return ("Yes, ask before each edit", "You approve each edit") }
        return (option.label, nil)
    }

    /// Claude's suggested next prompt: faint text alone in its empty input box, on a screen read with styles.
    static func suggestion(_ styled: String) -> String? {
        guard TicketDelivery.input(in: styled) == .empty else { return nil }
        let lines = TicketDelivery.lines(of: styled)
        guard let row = lines.indices.last(where: { $0 > 0 && lines[$0].text.hasPrefix("❯") && TicketDelivery.isRule(lines[$0 - 1].text) })
        else { return nil }
        let text = lines[row].text.dropFirst().trimmingCharacters(in: .whitespaces)
        // After a failed turn the box's faint text is Claude's hint, not a prompt.
        return text.isEmpty || text.hasPrefix("Try \"") || text.hasPrefix("Send a message to try again") ? nil : text
    }

    /// The option for "don't ask again", when the menu has one.
    static func always(_ options: [Option]) -> Option? {
        options.first { $0.number > 1 && $0.label.hasPrefix("Yes") }
    }

    /// A screen line read as an option: its number and label when it has them, and whether ❯ is on it.
    private struct Line {
        var text: String
        var number: Int?
        var label = ""
        var pointed = false
    }

    private static func option(_ line: String) -> Line {
        let lead = line.trimmingCharacters(in: CharacterSet(charactersIn: "│").union(.whitespaces))
        let text = line.trimmingCharacters(in: CharacterSet(charactersIn: "│❯›>☐☒✔ ").union(.whitespaces))
        guard let dot = text.firstIndex(of: "."), dot != text.startIndex, text.distance(from: text.startIndex, to: dot) <= 2,
              let number = Int(text[..<dot]) else { return Line(text: text) }
        var label = text[text.index(after: dot)...].trimmingCharacters(in: .whitespaces)
        if let box = label.firstMatch(of: /^\[[ ✔x]\]\s*/) { label.removeSubrange(box.range) }
        guard !label.isEmpty else { return Line(text: text) }
        return Line(text: text, number: number, label: label, pointed: lead.hasPrefix("❯") || lead.hasPrefix("›"))
    }
}

/// A reply in parts: headings, tables, lists, words, and code between ``` fences.
enum OrcaAgentBlocks {
    enum Block: Equatable {
        case words(String)
        case heading(String)
        case list([String], ordered: Bool)
        case table(header: [String], rows: [[String]])
        case code(language: String, body: String)
    }

    static func split(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var words: [Substring] = [], code: [Substring] = [], table: [Substring] = []
        var items: [String] = [], ordered = false
        var language: String?
        func flush() {
            let joined = words.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.trimmingCharacters(in: .whitespaces).isEmpty { blocks.append(.words(joined)) }
            words = []
            if !items.isEmpty { blocks.append(.list(items, ordered: ordered)) }
            items = []
            if !table.isEmpty { blocks.append(contentsOf: Self.table(table)) }
            table = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = language {
                if trimmed.hasPrefix("```") {
                    blocks.append(.code(language: open, body: code.joined(separator: "\n")))
                    code = []
                    language = nil
                } else {
                    code.append(line)
                }
                continue
            }
            if trimmed.hasPrefix("|") {
                if table.isEmpty { flush() }
                table.append(Substring(trimmed))
                continue
            }
            if !table.isEmpty { flush() }
            if trimmed.hasPrefix("```") {
                flush()
                language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else if let heading = Self.heading(trimmed) {
                flush()
                blocks.append(.heading(heading))
            } else if let (item, numbered) = Self.item(trimmed) {
                if !words.isEmpty || (!items.isEmpty && numbered != ordered) { flush() }
                items.append(item)
                ordered = numbered
            } else if !items.isEmpty, !trimmed.isEmpty, line.first == " " {
                items[items.count - 1] += " " + trimmed
            } else {
                if !items.isEmpty { flush() }
                words.append(line)
            }
        }
        if let open = language { blocks.append(.code(language: open, body: code.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    private static func heading(_ line: String) -> String? {
        guard line.hasPrefix("#"), let space = line.firstIndex(of: " "), line[..<space].allSatisfy({ $0 == "#" }) else { return nil }
        let words = line[space...].trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? nil : words
    }

    private static func item(_ line: String) -> (String, Bool)? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") { return (String(line.dropFirst(2)), false) }
        guard let dot = line.firstIndex(of: "."), line.distance(from: line.startIndex, to: dot) <= 3,
              Int(line[..<dot]) != nil, line[line.index(after: dot)...].hasPrefix(" ") else { return nil }
        return (line[line.index(dot, offsetBy: 2)...].trimmingCharacters(in: .whitespaces), true)
    }

    /// The most columns and cells a table draws as one; a bigger one stays text.
    static let mostColumns = 12
    static let mostCells = 2_000

    /// `| a | b |` rows with a `|---|` rule under the first; lines without the rule, a row with more cells
    /// than the header, or a table too big to draw stay words.
    private static func table(_ lines: [Substring]) -> [Block] {
        let words: [Block] = [.words(lines.joined(separator: "\n"))]
        let isRule = { (line: Substring) in
            let row = cells(line)
            return !row.isEmpty && row.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-: ".contains($0) } }
        }
        guard lines.count >= 2, isRule(lines[1]) else { return words }
        let header = cells(lines[0])
        guard header.count <= mostColumns, header.count * (lines.count - 2) <= mostCells else { return words }
        var rows: [[String]] = []
        for line in lines.dropFirst(2) {
            let row = cells(line)
            guard row.count <= header.count else { return words }
            rows.append(row + Array(repeating: "", count: header.count - row.count))
        }
        return [.table(header: header, rows: rows)]
    }

    /// A table row's cells; `\|` is a pipe in a cell.
    private static func cells(_ line: Substring) -> [String] {
        var inner = Substring(line.trimmingCharacters(in: .whitespaces))
        if inner.hasPrefix("|") { inner = inner.dropFirst() }
        if inner.hasSuffix("|"), !inner.hasSuffix("\\|") { inner = inner.dropLast() }
        var cells: [String] = [], cell = "", escaped = false
        for char in inner {
            if escaped {
                if char != "|" { cell.append("\\") }
                cell.append(char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == "|" {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else {
                cell.append(char)
            }
        }
        if escaped { cell.append("\\") }
        cells.append(cell.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

/// What an edit took out and put in, line by line, in the file's order.
struct OrcaAgentDiff: Equatable {
    enum Line: Equatable {
        case removed(String)
        case added(String)

        var isAdded: Bool { if case .added = self { true } else { false } }
        var text: String {
            switch self {
            case .added(let text), .removed(let text): text
            }
        }
    }

    static let shown = 200

    var file: String?
    var lines: [Line]
    var added: Int { lines.filter(\.isAdded).count }
    var removed: Int { lines.count - added }
    var hasChanges: Bool { !lines.isEmpty }
    /// What a preview leaves out past `shown` lines, in words.
    var more: String? {
        lines.count > Self.shown ? "\(lines.count - Self.shown) more lines not shown · open the terminal to see them" : nil
    }

    /// The change in an Edit, MultiEdit or Write call; nil for other tools.
    static func of(_ name: String, _ input: [String: Any]) -> OrcaAgentDiff? {
        // CRLF is one Character, so split on any line end rather than on "\n".
        func lines(_ key: String, in object: [String: Any]) -> [String] {
            guard let text = object[key] as? String, !text.isEmpty else { return [] }
            return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        }
        let file = (input["file_path"] as? String).map { ($0 as NSString).lastPathComponent }
        switch name {
        case "Edit":
            return OrcaAgentDiff(file: file, lines: changes(from: lines("old_string", in: input), to: lines("new_string", in: input)))
        case "MultiEdit":
            let edits = input["edits"] as? [[String: Any]] ?? []
            return OrcaAgentDiff(file: file, lines: edits.flatMap { changes(from: lines("old_string", in: $0), to: lines("new_string", in: $0)) })
        case "Write":
            var written = lines("content", in: input)
            if written.last == "" { written.removeLast() }
            return OrcaAgentDiff(file: file, lines: written.map(Line.added))
        default:
            return nil
        }
    }

    /// The lines that differ between `old` and `new`, those unchanged left out. Compared by their exact
    /// characters: String equality calls é and e + ◌́ the same.
    static func changes(from old: [String], to new: [String]) -> [Line] {
        let difference = new.map { Array($0.unicodeScalars) }.difference(from: old.map { Array($0.unicodeScalars) })
        var gone = Set<Int>(), came = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): came.insert(offset)
            }
        }
        var lines: [Line] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, gone.contains(i) {
                lines.append(.removed(old[i]))
                i += 1
            } else if j < new.count, came.contains(j) {
                lines.append(.added(new[j]))
                j += 1
            } else {
                i += 1
                j += 1
            }
        }
        return lines
    }
}

// MARK: - Views

enum OrcaAgentStepKind: String {
    case read = "book"
    case edit = "pencil"
    case search = "magnifyingglass"
    case web = "globe"
    case shell = "terminal"
    case agent = "person.2"
    case todo = "checklist"
    case ask = "bubble.left"
    case other = "wrench"

    init(_ tool: String?) {
        switch tool {
        case "Read": self = .read
        case "Edit", "MultiEdit", "Write", "NotebookEdit": self = .edit
        case "AskUserQuestion": self = .ask
        case "Grep", "Glob": self = .search
        case "WebSearch", "WebFetch": self = .web
        case "Bash": self = .shell
        case "Task", "Agent": self = .agent
        case "TodoWrite": self = .todo
        default: self = .other
        }
    }
}

enum OrcaAgentElapsed {
    static func turn(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        return seconds < 60 ? "\(seconds)s" : String(format: "%dm %02ds", seconds / 60, seconds % 60)
    }

    static func step(from start: Date, to end: Date) -> String {
        let seconds = max(0, end.timeIntervalSince(start))
        return seconds < 60 ? String(format: "%.1fs", seconds) : turn(from: start, to: end)
    }
}

/// A row's icon column: 14 points wide, its mark centred 15 points in from the row's edge.
struct OrcaAgentIconColumn<Mark: View>: View {
    @ViewBuilder let mark: Mark

    var body: some View {
        mark.frame(width: OrcaAgentLook.iconColumn, height: OrcaAgentLook.iconColumn).accessibilityHidden(true)
    }
}

/// Your request: ❯ in the icon column, your words, and the turn's time on the right.
struct OrcaAgentRequest: View {
    enum Time {
        case live(Date)
        /// Waiting on you since the turn began at this time.
        case waiting(Date)
        case took(String)
        case stopped(String)
        case local
        case none
    }

    let text: String
    let time: Time

    var body: some View {
        HStack(alignment: .top, spacing: OrcaAgentLook.iconGap) {
            Text("❯").font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(OrcaAgentLook.orange)
                .frame(width: OrcaAgentLook.iconColumn, height: 18)
            Text(text).font(OrcaAgentLook.mono).lineSpacing(OrcaAgentLook.leading)
                .foregroundStyle(OrcaAgentLook.text).textSelection(.enabled)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
            duration
                .font(OrcaAgentLook.small).monospacedDigit()
                .frame(height: 18)
                .padding(.leading, 12)
                .fixedSize()
        }
        .padding(.vertical, 4)
        .padding(.leading, OrcaAgentLook.gutter).padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner, style: .continuous).fill(OrcaAgentLook.raised))
    }

    @ViewBuilder
    private var duration: some View {
        switch time {
        case .live(let start):
            HStack(spacing: 6) {
                Circle().fill(OrcaAgentLook.orange).frame(width: 6, height: 6)
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    Text(OrcaAgentElapsed.turn(from: start, to: tick.date))
                }
            }
            .foregroundStyle(OrcaAgentLook.muted)
        case .waiting(let start):
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                Text(OrcaAgentElapsed.turn(from: start, to: tick.date) + " · waiting on you")
            }
            .foregroundStyle(OrcaAgentLook.amber)
        case .took(let took): Text(took).foregroundStyle(OrcaAgentLook.faint)
        case .stopped(let took): Text("stopped · " + took).foregroundStyle(OrcaAgentLook.faint)
        case .local: Text("not sent to Claude").foregroundStyle(OrcaAgentLook.faint)
        case .none: EmptyView()
        }
    }
}

/// The running step's mark: today's turning dots. Only the running step moves; Reduce Motion holds it.
struct OrcaAgentSpinner: View {
    static let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { tick in
            let index = reduceMotion ? 0 : Int(tick.date.timeIntervalSinceReferenceDate * 10) % Self.frames.count
            Text(Self.frames[index]).font(.system(size: 13, design: .monospaced)).foregroundStyle(OrcaAgentLook.muted)
        }
        .frame(width: 9, height: 14)
    }
}

/// A time that counts up while its step runs.
struct OrcaAgentCountUp: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { tick in
            Text(OrcaAgentElapsed.step(from: start, to: tick.date))
        }
    }
}

struct OrcaAgentStepIcon: View {
    /// The mockup's marks: a pencil on its line for an edit, a folded page for a new file, one person for a helper.
    static func symbol(_ tool: String?) -> String {
        switch tool {
        case "Write": "doc"
        case "Edit", "MultiEdit", "NotebookEdit": "pencil.line"
        case "Task", "Agent": "person"
        default: OrcaAgentStepKind(tool).rawValue
        }
    }

    let tool: String?
    let running: Bool
    var failed = false
    var stopped = false

    var body: some View {
        OrcaAgentIconColumn {
            if running {
                OrcaAgentSpinner()
            } else if stopped {
                Image(systemName: "stop").font(.system(size: 9)).foregroundStyle(OrcaAgentLook.faint)
            } else if failed {
                Image(systemName: "xmark.circle").font(.system(size: 11)).foregroundStyle(OrcaAgentLook.red)
            } else {
                Image(systemName: Self.symbol(tool)).font(.system(size: 10.5)).foregroundStyle(OrcaAgentLook.icon)
            }
        }
    }
}

/// A reply's mark: a 7-point dot with a faint halo.
struct OrcaAgentReplyDot: View {
    var body: some View {
        Circle().fill(OrcaAgentLook.text).frame(width: 7, height: 7)
            .background(Circle().fill(OrcaAgentLook.text.opacity(0.14)).frame(width: 11, height: 11))
    }
}

/// A small chip on a step row (the +3 −2 of an edit, a failure's Output) that opens a card under it.
struct OrcaAgentChip<Label: View>: View {
    let open: Bool
    let tone: Color?
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: act) {
            HStack(spacing: 4) {
                label
                Image(systemName: tone == nil ? "arrowtriangle.down.fill" : "chevron.down").font(.system(size: tone == nil ? 6 : 7, weight: .semibold))
                    .foregroundStyle(tone == nil && open ? OrcaAgentLook.amber : Color.primary)
                    .rotationEffect(.degrees(open ? 180 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: open)
            }
            .font(OrcaAgentLook.small)
        }
        .buttonStyle(Face(tone: tone, open: open))
        .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner, action: act))
        .fixedSize()
        .help(help)
    }

    private func act() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        action()
    }

    private struct Face: ButtonStyle {
        let tone: Color?
        let open: Bool

        func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration, tone: tone, open: open) }

        private struct Tile: View {
            let configuration: Configuration
            let tone: Color?
            let open: Bool
            @State private var hovered = false
            @Environment(\.accessibilityReduceMotion) private var reduceMotion

            var body: some View {
                let shape = RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner, style: .continuous)
                let lit = hovered || open
                configuration.label
                    .foregroundStyle(tone.map { _ in Color(losttyHex: 0xF0A1A9) } ?? (lit ? OrcaAgentLook.text : OrcaAgentLook.muted))
                    .padding(.horizontal, tone == nil ? 5 : 8)
                    .frame(height: tone == nil ? 16 : 20)
                    .background(shape.fill(fill(lit)))
                    .overlay(shape.strokeBorder(edge(lit)))
                    .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                    .onHover { hovered = $0 }
                    .backport.pointerStyle(.link)
                    .animation(.easeOut(duration: 0.12), value: hovered)
                    .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            }

            private func fill(_ lit: Bool) -> Color {
                if let tone { return tone.opacity(configuration.isPressed ? 0.24 : lit ? 0.18 : 0.11) }
                if open { return OrcaAgentLook.amber.opacity(configuration.isPressed ? 0.18 : 0.12) }
                return configuration.isPressed ? OrcaAgentLook.press : lit ? OrcaAgentLook.hover : OrcaAgentLook.raised
            }

            private func edge(_ lit: Bool) -> Color {
                if let tone { return tone.opacity(lit ? 0.55 : 0.35) }
                if open { return OrcaAgentLook.amber.opacity(0.42) }
                return lit ? OrcaAgentLook.ruleStrong : OrcaAgentLook.rule
            }
        }
    }
}

/// A card under a step or in a reply: a bar with its name and a Copy button, then its lines.
struct OrcaAgentCard<Bar: View, Content: View>: View {
    var barHeight: CGFloat = 24
    @ViewBuilder let bar: Bar
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OrcaAgentLook.cardCorner, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) { bar }
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(OrcaAgentLook.faint)
                .padding(.leading, 11).padding(.trailing, 8).padding(.vertical, 2)
                .frame(minHeight: barHeight)
                .background(OrcaAgentLook.codeBar)
            content
        }
        .background(OrcaAgentLook.codeBack)
        .clipShape(shape)
        .overlay(shape.strokeBorder(OrcaAgentLook.ruleStrong))
    }
}

/// Copy, on a card's bar: it says Copied for a moment.
struct OrcaAgentCopyButton: View {
    let text: String
    @State private var copied = false
    @State private var hovered = false

    var body: some View {
        Button(action: copy) {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 9.5))
                Text(copied ? "Copied" : "Copy")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(copied ? OrcaAgentLook.green : hovered ? OrcaAgentLook.text : OrcaAgentLook.muted)
            .padding(.horizontal, 8).frame(height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrcaAgentHoverStyle(radius: OrcaAgentLook.controlCorner))
        .onHover { hovered = $0 }
        .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner, action: copy))
        .help("Copy")
        .accessibilityLabel(copied ? "Copied" : "Copy")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
    }
}

/// The box you type in, Astra's style, with the round send button outside it on the right (Stop while
/// Claude works and the box is empty).
struct OrcaAgentComposer: View {
    @ObservedObject var model: OrcaAgentFeed
    @Binding var draft: String
    let focus: FocusState<Bool>.Binding
    let busy: Bool
    let send: () -> Void
    @State private var hovered = false
    @State private var tabMonitor: Any?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var typed: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var stopping: Bool { busy && !typed }
    private var border: Color {
        if focus.wrappedValue { return OrcaAgentLook.boxFocus }
        return hovered ? OrcaAgentLook.boxHover : OrcaAgentLook.boxRule
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("❯").font(OrcaAgentLook.mono).foregroundStyle(OrcaAgentLook.orange)
                TextField("", text: $draft, prompt: Text(placeholder).foregroundStyle(OrcaAgentLook.faint), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(OrcaAgentLook.mono)
                    .lineSpacing(OrcaAgentLook.leading)
                    .foregroundStyle(OrcaAgentLook.text)
                    .lineLimit(1...6)
                    .frame(minHeight: 18)
                    .focused(focus)
                    .accessibilityLabel(placeholder)
                    .onSubmit(send)
                    .backport.onKeyPress(.tab) { modifiers in
                        if modifiers == .shift {
                            model.cycleMode()
                            return .handled
                        }
                        return takeSuggestion() ? .handled : .ignored
                    }
                    .onChange(of: focus.wrappedValue, initial: true) { _, focused in watchTab(focused) }
                    .onDisappear { watchTab(false) }
                    .onExitCommand {
                        if model.asksOwner { model.cancelMenu() } else { model.stop() }
                    }
            }
            .padding(.vertical, 8).padding(.leading, 11).padding(.trailing, 6)
            .background(shape.fill(OrcaAgentLook.boxBack))
            .overlay(shape.strokeBorder(border))
            .contentShape(shape)
            .onTapGesture { focus.wrappedValue = true }
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.18), value: border)
            Button(action: act) {
                ZStack {
                    if stopping {
                        RoundedRectangle(cornerRadius: 1.6).fill(OrcaAgentLook.orange).frame(width: 7, height: 7)
                    } else {
                        Image(systemName: "arrow.up").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(typed ? Color.white : OrcaAgentLook.faint)
                    }
                }
                .frame(width: 28, height: 28)
                .background(Circle().fill(fill))
                .contentShape(Circle())
            }
            .buttonStyle(OrcaAgentRoundStyle())
            .modifier(WexKeyFocus(radius: 14, action: act))
            .help(stopping ? "Stop (Esc)" : "Send (Return)")
            .accessibilityLabel(stopping ? "Stop Claude" : busy ? "Queue message" : "Send message")
            .disabled(!typed && !busy)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: stopping)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: typed)
        }
    }

    /// What the empty box says: Claude's suggestion (Tab takes it), or what to type now.
    private var placeholder: String {
        if !model.runsClaude { return "Claude isn't running · open the terminal to start it" }
        if busy { return "Queue a message for when Claude is done" }
        if let suggestion = model.suggestion { return suggestion + "   ⇥ tab" }
        if model.status == .stopped { return "What should Claude do instead?" }
        return "Message Claude"
    }

    /// Tab in the empty box takes Claude's suggestion.
    private func takeSuggestion() -> Bool {
        guard draft.isEmpty, !busy, let suggestion = model.suggestion else { return false }
        draft = suggestion
        return true
    }

    /// The Mac field editor can take Tab and Shift-Tab for focus traversal before SwiftUI sees them.
    private func watchTab(_ focused: Bool) {
        if let tabMonitor { NSEvent.removeMonitor(tabMonitor) }
        tabMonitor = nil
        guard focused else { return }
        let draft = $draft
        let busy = busy
        tabMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model] event in
            let mods = event.modifierFlags.intersection([.shift, .control, .option, .command])
            guard event.keyCode == 48, mods.isEmpty || mods == .shift,
                  let model, let window = model.pane?.window, event.window === window else { return event }
            if mods.isEmpty {
                guard draft.wrappedValue.isEmpty, !busy, let suggestion = model.suggestion else { return event }
                draft.wrappedValue = suggestion
                return nil
            }
            if !event.isARepeat { model.cycleMode() }
            return nil
        }
    }

    private var fill: Color {
        if stopping { return OrcaAgentLook.orange.opacity(0.14) }
        return typed ? OrcaAgentLook.orange : OrcaAgentLook.raised
    }

    private func act() {
        if stopping {
            model.stop()
            // The button took the keyboard on its click; the box asks what to do instead.
            DispatchQueue.main.async { focus.wrappedValue = true }
        } else {
            send()
        }
    }
}

/// The round send button: brighter under the pointer, smaller pressed.
struct OrcaAgentRoundStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .brightness(hovered ? 0.08 : 0)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
        }
    }
}

/// Inline markdown in the mockup's look: bold keywords bright and semibold, `code` on a raised tile.
enum OrcaAgentInline {
    static func text(_ words: String, color: Color = OrcaAgentLook.body) -> AttributedString {
        var text = (try? AttributedString(markdown: words, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(words)
        text.foregroundColor = color
        var codes: [Range<AttributedString.Index>] = []
        for run in text.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            if intent.contains(.stronglyEmphasized) {
                text[run.range].font = OrcaAgentLook.monoBold
                text[run.range].foregroundColor = OrcaAgentLook.text
            }
            if intent.contains(.code) {
                text[run.range].font = OrcaAgentLook.code
                text[run.range].foregroundColor = OrcaAgentLook.text
                text[run.range].backgroundColor = OrcaAgentLook.raised
                codes.append(run.range)
            }
        }
        // A Text run can't have a border or padding: thin spaces on its tile stand in for the padding.
        for range in codes.reversed() {
            // In the mono face a thin space is a full cell; the proportional face draws it thin.
            var pad = AttributedString("\u{2009}\u{2009}")
            pad.font = .system(size: 11.5)
            pad.backgroundColor = OrcaAgentLook.raised
            text.insert(pad, at: range.upperBound)
            text.insert(pad, at: range.lowerBound)
        }
        return text
    }
}

/// A reply: headings, tables, lists, words with bold and code, and code cards with Copy.
struct OrcaAgentReply: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(OrcaAgentBlocks.split(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .words(let words):
                    Text(OrcaAgentInline.text(words)).font(OrcaAgentLook.mono)
                        .lineSpacing(OrcaAgentLook.leading)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .heading(let words):
                    Text(OrcaAgentInline.text(words, color: OrcaAgentLook.text)).font(OrcaAgentLook.monoBold)
                        .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                case .list(let items, let ordered):
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(ordered ? "\(index + 1)." : "•").foregroundStyle(OrcaAgentLook.faint)
                                    .frame(width: 21, alignment: ordered ? .leading : .center)
                                Text(OrcaAgentInline.text(item)).lineSpacing(OrcaAgentLook.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(OrcaAgentLook.mono)
                            .frame(minHeight: 18)
                        }
                    }
                    .textSelection(.enabled)
                case .table(let header, let rows):
                    OrcaAgentTable(header: header, rows: rows)
                case .code(let language, let body):
                    OrcaAgentCode(language: language, code: body)
                }
            }
        }
    }
}

/// A markdown table: a header band in muted words, a rule under each row, number columns on the right.
struct OrcaAgentTable: View {
    let header: [String]
    let rows: [[String]]
    /// Which columns line up on the right, worked out once.
    let right: [Bool]

    init(header: [String], rows: [[String]]) {
        self.header = header
        self.rows = rows
        right = header.indices.map { Self.numeric($0, of: rows) }
    }

    /// Columns share the width evenly, and a long cell wraps onto more lines.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(header, color: OrcaAgentLook.faint).fontWeight(.medium).background(OrcaAgentLook.tableBand)
            rule
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                line(row, color: OrcaAgentLook.text)
                rule
            }
        }
        .font(OrcaAgentLook.mono).monospacedDigit()
        .textSelection(.enabled)
        .padding(.vertical, 2)
    }

    private var rule: some View {
        Rectangle().fill(OrcaAgentLook.rule).frame(height: 1)
    }

    private func line(_ cells: [String], color: Color) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(header.indices, id: \.self) { column in
                cell(cells.indices.contains(column) ? cells[column] : "", column: column, color: color)
            }
        }
    }

    private func cell(_ words: String, column: Int, color: Color) -> some View {
        let right = right.indices.contains(column) && right[column]
        return Text(OrcaAgentInline.text(words, color: color))
            .multilineTextAlignment(right ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: right ? .trailing : .leading)
    }

    /// A column of numbers ("17", "0.6s", "41k", "21%") lines up on the right; any other on the left.
    static func numeric(_ column: Int, of rows: [[String]]) -> Bool {
        let cells = rows.compactMap { $0.indices.contains(column) ? $0[column].trimmingCharacters(in: .whitespaces) : nil }
            .filter { !$0.isEmpty && $0 != "—" && $0 != "-" }
        return !cells.isEmpty && cells.allSatisfy { $0.wholeMatch(of: /[+−-]?[\d.,]+\s*(%|[kKmMbB]|ms|s|x|×)?/) != nil }
    }
}

struct OrcaAgentCode: View {
    let language: String
    let code: String

    var body: some View {
        OrcaAgentCard(barHeight: 26) {
            Text(language.isEmpty ? "Code" : language.prefix(1).uppercased() + language.dropFirst())
                .font(OrcaAgentLook.mono)
            Spacer(minLength: 8)
            OrcaAgentCopyButton(text: code)
        } content: {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(Self.colored(code, language: language)).font(OrcaAgentLook.code).lineSpacing(3.3)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(.horizontal, 11).padding(.vertical, 8)
            }
        }
    }
}

extension OrcaAgentCode {
    /// The mockup's code colors: keywords lilac, types blue, calls amber, comments faint.
    static func colored(_ code: String, language: String) -> AttributedString {
        var text = AttributedString()
        for run in OrcaAgentSyntax.runs(code, language: language) {
            var part = AttributedString(run.text)
            part.foregroundColor = switch run.kind {
            case .keyword?: Color(losttyHex: 0xD896FF)
            case .type?: Color(losttyHex: 0x7CC4FA)
            case .call?: Color(losttyHex: 0xE0A93B)
            case .string?: Color(losttyHex: 0xA8D8A0)
            case .number?: Color(losttyHex: 0xF0B27A)
            case .comment?: OrcaAgentLook.faint
            case nil: OrcaAgentLook.text
            }
            text += part
        }
        return text
    }
}

/// An edit's patch under its step: the file, the counts, then each changed line on red or green.
struct OrcaAgentPatchCard: View {
    let diff: OrcaAgentDiff

    var body: some View {
        OrcaAgentCard {
            Image(systemName: "doc").font(.system(size: 10))
            Text(diff.file ?? "Changes").foregroundStyle(OrcaAgentLook.muted)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Text("+\(diff.added)").foregroundStyle(OrcaAgentLook.green)
                Text("−\(diff.removed)").foregroundStyle(OrcaAgentLook.red)
            }
            .font(OrcaAgentLook.small)
        } content: {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(diff.lines.prefix(OrcaAgentDiff.shown).enumerated()), id: \.offset) { _, line in row(line) }
                    if let more = diff.more { Text(more).foregroundStyle(OrcaAgentLook.faint).padding(.horizontal, 10) }
                }
                .font(OrcaAgentLook.mono)
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ line: OrcaAgentDiff.Line) -> some View {
        let added = line.isAdded, text = line.text
        return HStack(spacing: 0) {
            Text(added ? "+" : "−").frame(width: 22, alignment: .leading)
            Text(text.isEmpty ? " " : text).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(Color(losttyHex: added ? 0xC5ECD5 : 0xFFC0C5))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
        .background(added ? Color(red: 20 / 255, green: 60 / 255, blue: 45 / 255).opacity(0.51)
            : Color(red: 75 / 255, green: 34 / 255, blue: 44 / 255).opacity(0.47))
    }
}

/// A failed step's output under it, with Copy.
struct OrcaAgentOutputCard: View {
    let title: String
    let output: String

    var body: some View {
        OrcaAgentCard {
            Text(title)
            Spacer(minLength: 8)
            OrcaAgentCopyButton(text: output)
        } content: {
            ScrollView(.vertical) {
                Text(Self.marked(output)).font(.system(size: 11, design: .monospaced)).lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension OrcaAgentOutputCard {
    /// The output with its error lines in the mockup's red, the rest muted.
    static func marked(_ output: String) -> AttributedString {
        var text = AttributedString()
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, line) in lines.enumerated() {
            var part = AttributedString(String(line) + (index < lines.count - 1 ? "\n" : ""))
            part.foregroundColor = bad(line) ? Color(losttyHex: 0xE7A3AA) : OrcaAgentLook.muted
            text += part
        }
        return text
    }

    static func bad(_ line: Substring) -> Bool {
        let lower = line.lowercased()
        return ["error", "fail", "no such file", "not found", "denied", "fatal", "exit code", "cannot", "traceback"].contains { lower.contains($0) }
    }
}

/// /context's output, read like Astra's: the total in bold, a split bar, one row per part with its count.
struct OrcaAgentContextView: View {
    let context: OrcaAgentContext

    /// Each part's own color, but Free space a quiet grey and the system prompt lilac: Claude draws
    /// it in a grey that vanishes on this ground.
    static func color(_ part: OrcaAgentContext.Part) -> Color {
        let name = part.name.lowercased()
        if name.hasPrefix("free") { return Color(losttyHex: 0x484352) }
        if name.hasPrefix("system prompt") { return Color(losttyHex: 0xB99BE4) }
        guard let rgb = part.color else { return OrcaAgentLook.muted }
        let light = (0.3 * Double(rgb >> 16 & 0xFF) + 0.59 * Double(rgb >> 8 & 0xFF) + 0.11 * Double(rgb & 0xFF)) / 255
        return light < 0.3 ? OrcaAgentLook.muted : Color(losttyHex: rgb)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("\(context.used) of \(context.limit) tokens").font(OrcaAgentLook.monoBold).foregroundStyle(OrcaAgentLook.text)
                Rectangle().fill(OrcaAgentLook.rule).frame(width: 1, height: 12)
                Text("\(context.percent)% used").foregroundStyle(OrcaAgentLook.muted)
            }
            .frame(height: 18)
            GeometryReader { space in
                let parts = context.parts.filter { $0.percent > 0 }
                let total = max(parts.map(\.percent).reduce(0, +), 1)
                let room = max(0, space.size.width - CGFloat(max(parts.count - 1, 0)) * 2)
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        RoundedRectangle(cornerRadius: 2).fill(Self.color(part))
                            .frame(width: max(2, room * part.percent / total))
                    }
                }
            }
            .frame(height: 8)
            .padding(.top, 12).padding(.bottom, 8)
            ForEach(Array(context.parts.enumerated()), id: \.offset) { _, part in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.color(part)).frame(width: 8, height: 8)
                    Text(part.name).foregroundStyle(OrcaAgentLook.muted)
                    Spacer(minLength: 8)
                    Text(part.tokens).foregroundStyle(OrcaAgentLook.text)
                }
                .frame(height: 24)
            }
        }
        .font(OrcaAgentLook.mono).monospacedDigit()
    }
}

/// Actions when Claude stops or fails.
struct OrcaAgentActionStyle: ButtonStyle {
    enum Kind { case primary, quiet, neutral }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, kind: kind)
    }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(OrcaAgentLook.mono)
                .foregroundStyle(kind == .primary ? Color.white : OrcaAgentLook.text)
                .padding(.horizontal, 11).frame(minHeight: 27)
                .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner).fill(face))
                .overlay(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner)
                    .strokeBorder(kind == .primary ? Color.clear : kind == .neutral ? OrcaAgentLook.ruleStrong : OrcaAgentLook.rule))
                .contentShape(Rectangle())
                .brightness(hovered && kind != .neutral ? 0.06 : 0)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
        }

        private var face: Color {
            switch kind {
            case .primary: Color(losttyHex: 0x923F29)
            case .quiet: hovered ? OrcaAgentLook.raised : Color.clear
            case .neutral: configuration.isPressed ? OrcaAgentLook.press : hovered ? OrcaAgentLook.hover : OrcaAgentLook.raised
            }
        }
    }
}

/// Terminal links and choices.
struct OrcaAgentHoverStyle: ButtonStyle {
    var radius: CGFloat = OrcaAgentLook.controlCorner

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, radius: radius)
    }

    private struct Face: View {
        let configuration: Configuration
        let radius: CGFloat
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(configuration.isPressed ? OrcaAgentLook.press : hovered ? OrcaAgentLook.hover : Color.clear))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
        }
    }
}
#endif
