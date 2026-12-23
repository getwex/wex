#if os(macOS)
import AppKit
import SwiftUI

/// What the card above the input asks about: Claude's questions, a command, an edit, a plan, or a menu
/// read only from its screen. A preview shows only when the screen's menu names the one open call it's for.
enum OrcaAgentAskKind: Equatable {
    case question(OrcaAgentItem, OrcaAgentAsk)
    case command(OrcaAgentItem?)
    case edit(OrcaAgentItem)
    case plan(OrcaAgentItem)
    case menu

    /// Whether words can answer it: your own answer, what a plan should change, or a note on an edit or a
    /// command, as the card's own box takes them.
    var takesWords: Bool {
        switch self {
        case .question, .plan, .edit: true
        case .command(let item): item?.tool == "Bash"
        case .menu: false
        }
    }

    /// What the message box says while it answers this.
    var wordsPrompt: String {
        switch self {
        case .plan: "Or say what should change, then Return"
        case .edit, .command: "Or add a note for Claude, then Return"
        default: "Or type your own answer, then Return"
        }
    }

    @MainActor
    static func of(_ model: OrcaAgentFeed) -> OrcaAgentAskKind? {
        if model.waitOver { return nil }
        switch model.wait {
        case .question?:
            guard let item = model.asked, let ask = item.ask else { return .menu }
            // A menu on screen that offers none of the ask's questions is another one.
            if !model.options.isEmpty, !ask.questions.contains(where: { OrcaAgentFeed.shows($0, in: model.options) }) { return .menu }
            return .question(item, ask)
        case .permission?:
            guard let asks = model.screenAsk else { return .menu }
            let item = call(asks, in: model.items, results: model.toolResults)
            switch asks {
            case .plan: return item.map { .plan($0) } ?? .menu
            case .edit: return item.map { .edit($0) } ?? .menu
            case .command: return .command(item)
            }
        default:
            return nil
        }
    }

    /// The one call still open (no result yet) that `asks` can be about; nil when none fits or several do,
    /// so the card shows only the terminal's own words.
    static func call(_ asks: OrcaAgentScreen.Asks, in items: [OrcaAgentItem], results: [String: OrcaAgentResult]) -> OrcaAgentItem? {
        let open = items.filter { item in
            guard let id = item.toolID, results[id] == nil, item.ask == nil else { return false }
            switch item.kind {
            case .step, .plan: return true
            default: return false
            }
        }
        let fits = open.filter { item in
            let kind = OrcaAgentStepKind(item.tool)
            switch asks {
            case .plan:
                if case .plan = item.kind { return true }
                return false
            case .edit(let file):
                let named = item.diff?.file ?? item.command.map { ($0 as NSString).lastPathComponent }
                return kind == .edit && named == file
            case .command:
                if case .plan = item.kind { return false }
                return kind != .edit && kind != .agent
            }
        }
        return fits.count == 1 ? fits[0] : nil
    }

    /// Which card it is, so a new ask starts fresh.
    var key: String {
        switch self {
        case .question(let item, _): "q\(item.id)"
        case .command(let item): "c\(item?.id ?? -1)"
        case .edit(let item): "e\(item.id)"
        case .plan(let item): "p\(item.id)"
        case .menu: "m"
        }
    }
}

/// A row of the card: its number, words, hint, and what choosing it does.
struct OrcaAgentAskRow: Identifiable {
    /// What choosing a row does, set when the row is made from the screen's option, not from its words.
    enum Action: Equatable {
        /// Types the option's number, once the screen still shows that very option.
        case pick(OrcaAgentScreen.Option)
        /// Says no: Esc, once the screen still shows the option.
        case deny(OrcaAgentScreen.Option)
        /// Opens the box; its words go to Claude after the option (a plan's "Tell Claude what to change").
        case note(OrcaAgentScreen.Option)
        case terminal
        /// One of an AskUserQuestion's rows, by its number.
        case answer
    }

    var id: Int { number }
    let number: Int
    let label: String
    var hint: String?
    var picked = false
    var off = false
    var action: Action = .answer
}

/// The card above the input while Claude needs you, in the question card's look for every ask: a band with
/// a chip (a tab per question), the ask in bold, what it's about, options with hints, and a key footer.
struct OrcaAgentDock: View {
    @ObservedObject var model: OrcaAgentFeed
    let kind: OrcaAgentAskKind
    @State private var selected = 0
    @State private var hovered: Int?
    @State private var tab = 0
    @State private var answers: [Int: OrcaAgentAnswer] = [:]
    @State private var many: Set<Int> = []
    /// The box under the options: your own answer, a note on an edit, or what a plan should change.
    @State private var boxOpen = false
    @State private var box = ""
    @FocusState private var focus: Field?

    private enum Field { case card, box }

    var body: some View {
        OrcaAgentDockCard(band: band, question: question, keys: keys, terminal: model.showTerminal) {
            VStack(alignment: .leading, spacing: 0) {
                about
                if tab == questions.count, case .question(_, let ask) = kind, ask.questions.count > 1 { review(ask) }
                let rows = rows, boxRow = boxRow(rows)
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    OrcaAgentAskOption(row: row, selected: selected == index, hovered: hovered == index) { choose(index) }
                        .onHover { inside in
                            if inside { hovered = index } else if hovered == index { hovered = nil }
                        }
                    if boxOpen, index == boxRow { answerBox }
                }
            }
        }
        .opacity(model.answering ? 0.6 : 1)
        .allowsHitTesting(!model.answering)
        .focusable()
        .wexNoFocusEffect()
        .focused($focus, equals: .card)
        .modifier(OrcaAgentDockKeys(press: press))
        .onAppear {
            focus = .card
            DispatchQueue.main.async { if focus == nil { focus = .card } }
        }
        // Words sent from the message box answer the card, as its own box's would.
        .onChange(of: model.typedAnswer) { _, words in
            guard let words else { return }
            model.typedAnswer = nil
            guard onQuestion else { return }
            box = words
            selected = boxRow(rows)
            submitBox()
        }
        .onChange(of: model.focusTick) { _, _ in
            focus = nil
            DispatchQueue.main.async { focus = boxOpen ? .box : .card }
        }
        .onChange(of: rows.count) { _, count in selected = min(selected, max(count - 1, 0)) }
        .transition(.opacity.combined(with: .offset(y: 6)))
    }

    // MARK: What it shows

    private var questions: [OrcaAgentAsk.Question] {
        if case .question(_, let ask) = kind { return ask.questions }
        return []
    }

    private var question: String {
        switch kind {
        case .question(_, let ask):
            return tab < ask.questions.count ? ask.questions[tab].text : "Send these answers?"
        case .plan: return "Start on this plan?"
        case .edit: return Self.short(model.question) ?? "Make this edit?"
        case .command: return model.question ?? "Do you want to proceed?"
        case .menu: return model.question ?? model.asking ?? "Claude has a question"
        }
    }

    /// "Do you want to create bye.py?" as "Create bye.py?".
    static func short(_ asked: String?) -> String? {
        guard let asked else { return nil }
        if let found = asked.firstMatch(of: /^Do you want to create (.+)\?$/) { return "Create \(found.1)?" }
        if let found = asked.firstMatch(of: /^Do you want to make this edit to (.+)\?$/) { return "Edit \(found.1)?" }
        if let found = asked.firstMatch(of: /^Do you want to overwrite (.+)\?$/) { return "Overwrite \(found.1)?" }
        return asked
    }

    @ViewBuilder
    private var band: some View {
        switch kind {
        case .question(_, let ask):
            ForEach(Array(ask.questions.enumerated()), id: \.offset) { index, question in
                OrcaAgentDockTab(label: question.header, state: index == tab ? .on : answers[index] != nil ? .done : .plain,
                                 answered: answers[index] != nil) { go(to: index) }
            }
            if ask.questions.count > 1 {
                let all = answers.count == ask.questions.count
                OrcaAgentDockTab(label: "Review", state: tab == ask.questions.count ? .on : all ? .ready : .plain, mark: false) {
                    go(to: ask.questions.count)
                }
                let missing = ask.questions.count - answers.count
                meta(tab < ask.questions.count ? "\(tab + 1) of \(ask.questions.count)" : missing == 0 ? "Ready to send" : "\(missing) not answered")
            }
        case .command(let item):
            OrcaAgentDockTab(label: Self.chip(item?.tool), state: .on)
            meta(item.flatMap { $0.why ?? Self.words($0) } ?? "")
        case .edit(let item):
            OrcaAgentDockTab(label: "Edit", state: .on)
            Spacer(minLength: 8)
            editMeta(item)
        case .plan(let item):
            OrcaAgentDockTab(label: "Plan", state: .on)
            if case .plan(let text) = item.kind, case let steps = OrcaAgentPlan(text).steps, steps > 0 {
                meta(steps == 1 ? "1 step" : "\(steps) steps")
            }
        case .menu:
            OrcaAgentDockTab(label: "Question", state: .on)
        }
    }

    private func meta(_ words: String) -> some View {
        Text(words).font(OrcaAgentLook.small).monospacedDigit().foregroundStyle(OrcaAgentLook.faint).lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func editMeta(_ item: OrcaAgentItem) -> some View {
        HStack(spacing: 0) {
            Text(item.diff?.file ?? Self.words(item))
            if model.question?.hasPrefix("Do you want to create") == true { Text(" · new file") }
            if let diff = item.diff, diff.hasChanges {
                Text(" · ")
                if diff.added > 0 { Text("+\(diff.added)").foregroundStyle(OrcaAgentLook.green) }
                if diff.added > 0, diff.removed > 0 { Text(" ") }
                if diff.removed > 0 { Text("−\(diff.removed)").foregroundStyle(OrcaAgentLook.red) }
            }
        }
        .font(OrcaAgentLook.small).monospacedDigit().foregroundStyle(OrcaAgentLook.faint).lineLimit(1)
    }

    static func chip(_ tool: String?) -> String {
        switch OrcaAgentStepKind(tool) {
        case .shell: "Command"
        case .web: "Web"
        case .agent: "Helper"
        default: "Tool"
        }
    }

    static func words(_ item: OrcaAgentItem) -> String {
        if case .step(let words) = item.kind { return words }
        return item.tool ?? ""
    }

    /// The command well or the edit's lines, under the ask.
    @ViewBuilder
    private var about: some View {
        switch kind {
        case .command(let item?) where item.command != nil:
            Text(item.command ?? "").font(OrcaAgentLook.mono).foregroundStyle(OrcaAgentLook.text)
                .lineLimit(1).truncationMode(.tail).textSelection(.enabled)
                .padding(.horizontal, OrcaAgentLook.gap)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner).fill(OrcaAgentLook.shell))
                .modifier(OrcaAgentAskWell())
                .help(item.command ?? "")
        case .edit(let item):
            if let diff = item.diff, diff.hasChanges {
                OrcaAgentDiffWell(diff: diff).modifier(OrcaAgentAskWell())
            }
        default:
            EmptyView()
        }
        if rows.isEmpty {
            Text("Reading Claude's menu…").font(OrcaAgentLook.mono).foregroundStyle(OrcaAgentLook.faint)
                .frame(height: OrcaAgentLook.row).padding(.leading, OrcaAgentLook.textInset)
        }
    }

    private var rows: [OrcaAgentAskRow] {
        switch kind {
        case .question(_, let ask):
            guard tab < ask.questions.count else {
                return [OrcaAgentAskRow(number: 1, label: "Send answers", hint: "↵", off: answers.count < ask.questions.count),
                        OrcaAgentAskRow(number: 2, label: "Cancel", hint: "esc")]
            }
            let question = ask.questions[tab]
            var rows = question.options.enumerated().map { index, option in
                OrcaAgentAskRow(number: index + 1, label: option.label, hint: option.hint,
                                picked: question.multi ? many.contains(index + 1) : answers[tab] == .option(index + 1))
            }
            if question.multi {
                rows.append(OrcaAgentAskRow(number: rows.count + 1, label: "Done", hint: "↵", off: many.isEmpty))
            } else {
                rows.append(OrcaAgentAskRow(number: rows.count + 1, label: "Something else…", hint: "Write your own",
                                            picked: { if case .other = answers[tab] { true } else { false } }()))
            }
            return rows
        case .plan:
            return model.options.map { option in
                let choice = OrcaAgentScreen.planChoice(option)
                let lower = option.label.lowercased()
                let note = lower.hasPrefix("no") || lower.hasPrefix("tell claude")
                return OrcaAgentAskRow(number: option.number, label: choice.label, hint: choice.hint, action: note ? .note(option) : .pick(option))
            }
        case .command, .edit:
            return approvals
        // The edit it's for can't be told apart (Claude has two open), but its choices are the same.
        case .menu where model.screenAsk != nil && model.screenAsk != .plan:
            return approvals
        case .menu:
            return model.options.map { option in
                let label = option.label.lowercased()
                let typed = label.hasPrefix("type something") || label.hasPrefix("chat about this") || label == "other"
                return OrcaAgentAskRow(number: option.number, label: option.label, hint: option.more, action: typed ? .terminal : .pick(option))
            }
        }
    }

    private var approvals: [OrcaAgentAskRow] {
        model.options.map { option in
            let choice = OrcaAgentScreen.choice(option)
            let deny = option.label.lowercased().hasPrefix("no")
            return OrcaAgentAskRow(number: option.number, label: choice.label, hint: choice.hint, action: deny ? .deny(option) : .pick(option))
        }
    }

    /// The row the box's words go with: a note rides on the first option (Tab amends it in Claude's
    /// menu), a plan's change on its "tell Claude" row, your own answer on "Something else…".
    private func boxRow(_ rows: [OrcaAgentAskRow]) -> Int {
        switch kind {
        case .edit, .command: return 0
        case .plan: return rows.firstIndex { if case .note = $0.action { true } else { false } } ?? rows.count - 1
        default: return rows.count - 1
        }
    }

    private func review(_ ask: OrcaAgentAsk) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(ask.questions.enumerated()), id: \.offset) { index, question in
                OrcaAgentReviewRow(chip: question.header, question: question.text,
                                   answer: answers[index].map { Self.words($0, in: question) }) { go(to: index) }
            }
        }
        .padding(.bottom, OrcaAgentLook.halfGap)
    }

    static func words(_ answer: OrcaAgentAnswer, in question: OrcaAgentAsk.Question) -> String {
        let label = { (number: Int) in question.options.indices.contains(number - 1) ? question.options[number - 1].label : "\(number)" }
        switch answer {
        case .option(let number): return label(number)
        case .other(let words): return words
        case .many(let numbers): return numbers.sorted().map(label).joined(separator: ", ")
        }
    }

    private var answerBox: some View {
        let placeholder: String = switch kind {
        case .plan: "What should change, then Return"
        case .edit, .command: "Note for Claude, then Return"
        default: "Your answer, then Return"
        }
        return TextField("", text: $box, prompt: nil)
            .textFieldStyle(.plain)
            .font(OrcaAgentLook.mono).foregroundStyle(OrcaAgentLook.text)
            .modifier(OrcaAgentHint(words: placeholder, shows: box.isEmpty))
            .accessibilityLabel(placeholder)
            .focused($focus, equals: .box)
            .onSubmit(submitBox)
            .onExitCommand {
                boxOpen = false
                focus = .card
            }
            .padding(.horizontal, 9).frame(height: OrcaAgentLook.row)
            .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner).fill(OrcaAgentLook.shell))
            .overlay(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner)
                .strokeBorder(focus == .box ? OrcaAgentLook.amber : .clear))
            .animation(.easeOut(duration: 0.15), value: focus == .box)
            .padding(.leading, OrcaAgentLook.textInset).padding(.trailing, OrcaAgentLook.trailing).padding(.vertical, 3)
            .transition(.opacity)
    }

    private var keys: [(String, String)] {
        switch kind {
        // Esc on Claude's question menu stops its turn, as it does in the terminal.
        case .question(_, let ask):
            return ask.questions.count > 1
                ? [("↑↓", "move"), ("←→", "question"), ("↵", "pick"), ("esc", "stop Claude")]
                : [("↑↓", "move"), ("↵", "pick"), ("esc", "stop Claude")]
        case .edit: return [("↑↓", "move"), ("↵", "pick"), ("⇥", "add a note"), ("esc", "cancel")]
        case .command(let item?) where item.tool == "Bash": return [("↑↓", "move"), ("↵", "pick"), ("⇥", "add a note"), ("esc", "cancel")]
        case .plan: return [("↑↓", "move"), ("↵", "pick"), ("esc", "keep planning")]
        case .command, .menu: return [("↑↓", "move"), ("↵", "pick"), ("esc", "cancel")]
        }
    }

    // MARK: Acting

    private func go(to index: Int) {
        withAnimation(.easeOut(duration: 0.15)) {
            tab = max(0, min(index, questions.count))
            // Back on an answered question, ❯ is on its answer.
            selected = switch tab < questions.count ? answers[tab] : nil {
            case .option(let number)?: number - 1
            case .other?: questions[tab].options.count
            default: 0
            }
            hovered = nil
            boxOpen = false
            box = ""
            many = []
            if tab < questions.count, case .many(let numbers)? = answers[tab] { many = numbers }
        }
        focus = .card
    }

    private func press(_ key: OrcaAgentDockKeys.Key) -> Bool {
        if focus == .box {
            switch key {
            case .enter: submitBox()
            case .escape:
                boxOpen = false
                focus = .card
            default: return false
            }
            return true
        }
        if case .text(let words) = key {
            // Typing starts your own answer, as it does in Claude's menu.
            guard kind.takesWords, onQuestion else { return false }
            selected = boxRow(rows)
            box += words
            openBox()
            return true
        }
        let count = rows.count
        switch key {
        case .up, .down:
            guard count > 0 else { return false }
            hovered = nil
            selected = (selected + (key == .down ? 1 : count - 1)) % count
        case .left, .right:
            guard questions.count > 1 else { return false }
            go(to: tab + (key == .right ? 1 : -1))
        case .enter:
            // Return takes the ❯ row: a pointer left still while the card moved can be over another one.
            choose(selected)
        case .escape:
            if boxOpen {
                boxOpen = false
            } else {
                model.cancelMenu()
            }
        case .tab:
            guard keys.contains(where: { $0.0 == "⇥" }) else { return false }
            openBox()
        case .digit(let number):
            guard let index = rows.firstIndex(where: { $0.number == number }) else { return false }
            selected = index
            choose(index)
        case .text: return false
        }
        return true
    }

    /// Not on the review of a few questions' answers, which takes no words.
    private var onQuestion: Bool { tab < max(questions.count, 1) }

    private func choose(_ index: Int) {
        let rows = rows
        guard rows.indices.contains(index), !rows[index].off else { return }
        let row = rows[index]
        selected = index
        switch row.action {
        case .answer:
            if case .question(_, let ask) = kind { chooseAnswer(row, ask: ask) }
        case .pick(let option): model.pick(option)
        case .deny(let option): model.deny(option)
        case .note: openBox()
        case .terminal: model.showTerminal()
        }
    }

    private func chooseAnswer(_ row: OrcaAgentAskRow, ask: OrcaAgentAsk) {
        guard tab < ask.questions.count else {
            if row.number == 1 { send(ask) } else { model.cancelMenu() }
            return
        }
        let question = ask.questions[tab]
        if question.multi {
            if row.number > question.options.count {
                answer(.many(many), ask: ask)
            } else {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                if many.remove(row.number) == nil { many.insert(row.number) }
            }
        } else if row.number > question.options.count {
            openBox()
        } else {
            answer(.option(row.number), ask: ask)
        }
    }

    private func answer(_ answer: OrcaAgentAnswer, ask: OrcaAgentAsk) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        answers[tab] = answer
        if ask.questions.count == 1 {
            send(ask)
        } else {
            go(to: tab + 1)
        }
    }

    private func send(_ ask: OrcaAgentAsk) {
        let given = ask.questions.indices.compactMap { answers[$0] }
        guard given.count == ask.questions.count else { return }
        model.answer(ask, with: given)
    }

    private func openBox() {
        withAnimation(.easeOut(duration: 0.15)) { boxOpen = true }
        DispatchQueue.main.async {
            focus = .box
            // A field that takes the keyboard selects its text: the cursor goes after it, so typing goes on.
            DispatchQueue.main.async {
                let field = NSApp.windows.lazy.compactMap { $0.firstResponder as? NSTextView }.first { $0.string == box }
                field?.setSelectedRange(NSRange(location: (box as NSString).length, length: 0))
            }
        }
    }

    private func submitBox() {
        let words = box.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        switch kind {
        case .question(_, let ask): answer(.other(words), ask: ask)
        case .plan:
            for row in rows { if case .note(let option) = row.action { model.pick(option, saying: words) } }
        case .edit, .command: model.amend(saying: words)
        case .menu: break
        }
        box = ""
        boxOpen = false
    }
}

/// What an ask is about (a command, an edit's lines): in the text column, clear of the options under it.
struct OrcaAgentAskWell: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.leading, OrcaAgentLook.textInset).padding(.trailing, OrcaAgentLook.trailing)
            .padding(.top, 3).padding(.bottom, 9)
    }
}

/// The card's frame, the one warm edge in the view: the band, the ask, its content, and the key footer with
/// Type in terminal.
struct OrcaAgentDockCard<Band: View, Content: View>: View {
    let band: Band
    let question: String
    let keys: [(String, String)]
    let terminal: () -> Void
    @ViewBuilder let content: Content

    init(band: Band, question: String, keys: [(String, String)], terminal: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.band = band
        self.question = question
        self.keys = keys
        self.terminal = terminal
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OrcaAgentLook.cardCorner)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) { band }
                .padding(.top, 4).frame(height: 36)
                .padding(.leading, OrcaAgentLook.halfGap).padding(.trailing, OrcaAgentLook.trailing)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(question).orcaAgentLines(OrcaAgentLook.monoBold).foregroundStyle(OrcaAgentLook.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, OrcaAgentLook.textInset).padding(.trailing, OrcaAgentLook.trailing)
                    .padding(.top, 3).padding(.bottom, 8)
                content
            }
            .padding(.top, 2).padding(.bottom, 8)
            HStack(spacing: 18) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    HStack(spacing: 7) {
                        Text(key.0).foregroundStyle(OrcaAgentLook.muted)
                        Text(key.1)
                    }
                }
                Spacer(minLength: 8)
                OrcaAgentTerminalLink(action: terminal)
            }
            .font(OrcaAgentLook.small).foregroundStyle(OrcaAgentLook.faint)
            .lineLimit(1)
            .padding(.leading, OrcaAgentLook.textInset).padding(.trailing, OrcaAgentLook.trailing)
            .frame(height: OrcaAgentLook.bar)
            .overlay(alignment: .top) { Rectangle().fill(OrcaAgentLook.line1).frame(height: 1).padding(.horizontal, 1) }
        }
        .font(OrcaAgentLook.mono)
        // Its edge has a point of its own, as in the mockup.
        .padding(.vertical, 1)
        .background(OrcaAgentLook.panel)
        .clipShape(shape)
        .overlay(shape.strokeBorder(OrcaAgentLook.amber.opacity(0.34)))
    }
}

/// A tab in the card's band: the chip of a single ask, or one question of several.
struct OrcaAgentDockTab: View {
    enum Look { case on, plain, done, ready }

    let label: String
    let state: Look
    var mark = true
    /// The shown tab's question already has an answer.
    var answered = false
    var action: (() -> Void)?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let action {
            Button { act(action) } label: { face }
                .buttonStyle(Press(still: reduceMotion))
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner) { act(action) })
                .accessibilityLabel(state == .on ? "\(label), shown\(answered ? ", answered" : "")" : state == .done ? "\(label), answered" : label)
        } else {
            face.accessibilityLabel(label)
        }
    }

    private func act(_ action: () -> Void) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        action()
    }

    private var face: some View {
        HStack(spacing: 6) {
            if state == .done || (state == .on && answered) {
                Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(OrcaAgentLook.green)
                    .frame(width: 8, height: 8)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            } else if mark {
                RoundedRectangle(cornerRadius: 2).strokeBorder(lineWidth: 1).frame(width: 8, height: 8).opacity(0.7)
            }
            Text(label).lineLimit(1)
        }
        .font(OrcaAgentLook.small)
        .foregroundStyle(ink)
        .padding(.leading, mark ? 4 : 7).padding(.trailing, 7)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner, style: .continuous).fill(fill))
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.15), value: hovered)
        .animation(.easeOut(duration: 0.15), value: state)
    }

    private var ink: Color {
        switch state {
        case .on: OrcaAgentLook.amber
        case .done: hovered ? OrcaAgentLook.text : OrcaAgentLook.muted
        case .ready: OrcaAgentLook.green
        case .plain: hovered ? OrcaAgentLook.muted : OrcaAgentLook.faint
        }
    }

    private var fill: Color {
        if state == .on { return OrcaAgentLook.amber.opacity(0.12) }
        return hovered && action != nil ? OrcaAgentLook.hover : .clear
    }

    private struct Press: ButtonStyle {
        let still: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .brightness(configuration.isPressed ? -0.04 : 0)
                .scaleEffect(configuration.isPressed && !still ? 0.96 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
        }
    }
}

/// One option: the ❯ pointer, its number and words, a ✓ once picked, its hint on the right; warm while
/// selected, on a tile that floats inside the card.
struct OrcaAgentAskOption: View {
    let row: OrcaAgentAskRow
    let selected: Bool
    var hovered = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: OrcaAgentLook.iconGap) {
                Text("❯").fontWeight(.medium).foregroundStyle(OrcaAgentLook.amber)
                    .frame(width: 12).opacity(selected ? 1 : 0)
                Text("\(row.number)").foregroundStyle(selected ? OrcaAgentLook.amber : OrcaAgentLook.faint)
                    .padding(.trailing, OrcaAgentLook.iconGap)
                HStack(spacing: 0) {
                    Text(row.label).foregroundStyle(selected ? OrcaAgentLook.amber : OrcaAgentLook.body)
                    if row.picked {
                        Text("  ✓").foregroundStyle(OrcaAgentLook.green)
                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }
                .lineLimit(1)
                .layoutPriority(1)
                Spacer(minLength: 0)
                if let hint = row.hint {
                    Text(hint).font(OrcaAgentLook.small).foregroundStyle(OrcaAgentLook.faint)
                        .lineLimit(1).truncationMode(.tail)
                        .padding(.leading, OrcaAgentLook.gap)
                }
            }
            .font(OrcaAgentLook.mono)
            .padding(.trailing, OrcaAgentLook.halfGap)
            .frame(maxWidth: .infinity, minHeight: OrcaAgentLook.option, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner)
                .fill(selected ? OrcaAgentLook.amber.opacity(0.13) : hovered ? OrcaAgentLook.band : Color.clear))
            .contentShape(Rectangle())
            .opacity(row.off ? 0.45 : 1)
            .animation(.easeOut(duration: 0.12), value: selected)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: row.picked)
        }
        .buttonStyle(OrcaAgentOptionPress(still: reduceMotion))
        .padding(.horizontal, OrcaAgentLook.halfGap)
        .backport.pointerStyle(.link)
        .accessibilityLabel(row.label + (row.picked ? ", picked" : ""))
        .accessibilityHint(row.hint ?? "")
    }
}

private struct OrcaAgentOptionPress: ButtonStyle {
    let still: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner)
                .fill(OrcaAgentLook.amber.opacity(configuration.isPressed ? 0.08 : 0)))
            .scaleEffect(configuration.isPressed && !still ? 0.995 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in
                if !pressed { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
            }
    }
}

/// A question and its answer on the Review tab; a click goes back to it.
struct OrcaAgentReviewRow: View {
    let chip: String
    let question: String
    let answer: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(chip).font(OrcaAgentLook.small).foregroundStyle(OrcaAgentLook.amber)
                    .padding(.horizontal, OrcaAgentLook.halfGap).frame(height: OrcaAgentLook.line)
                    .background(RoundedRectangle(cornerRadius: OrcaAgentLook.tagCorner).fill(OrcaAgentLook.amber.opacity(0.12)))
                Text(question).foregroundStyle(OrcaAgentLook.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                Text(answer ?? "not answered").foregroundStyle(answer == nil ? OrcaAgentLook.amber : OrcaAgentLook.text).lineLimit(1)
            }
            .font(OrcaAgentLook.mono)
            .padding(.leading, OrcaAgentLook.textInset - OrcaAgentLook.halfGap).padding(.trailing, OrcaAgentLook.halfGap)
            .frame(height: OrcaAgentLook.option)
            .contentShape(Rectangle())
        }
        .buttonStyle(OrcaAgentHoverStyle())
        .padding(.horizontal, OrcaAgentLook.halfGap)
        .accessibilityLabel("\(question): \(answer ?? "not answered"). Change it")
    }
}

/// "Type in terminal", at the right of the key footer.
struct OrcaAgentTerminalLink: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: act) {
            Text("Type in terminal").foregroundStyle(hovered ? OrcaAgentLook.text : OrcaAgentLook.faint)
                .padding(.horizontal, OrcaAgentLook.halfGap).padding(.vertical, 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(OrcaAgentHoverStyle())
        .onHover { hovered = $0 }
        .modifier(WexKeyFocus(radius: OrcaAgentLook.controlCorner, action: act))
        // Its words, not its hover tile, end on the footer's edge.
        .padding(.trailing, -OrcaAgentLook.halfGap)
        .help("Answer in the terminal")
        .accessibilityLabel("Type in terminal")
    }

    private func act() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        action()
    }
}

/// An edit's lines in a well, green added and red removed, scrolling past four.
struct OrcaAgentDiffWell: View {
    let diff: OrcaAgentDiff

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.lines.prefix(OrcaAgentDiff.shown).enumerated()), id: \.offset) { _, line in
                    // Before you approve, a long line wraps: nothing of it hides.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(line.isAdded ? "+" : "−").fontWeight(.semibold)
                            .foregroundStyle(line.isAdded ? OrcaAgentLook.green : OrcaAgentLook.red).frame(width: 10, alignment: .leading)
                        Text(line.text.isEmpty ? " " : line.text).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Color(losttyHex: line.isAdded ? 0xC7F3DE : 0xF5C8CE))
                    }
                    .orcaAgentLines()
                    .padding(.horizontal, OrcaAgentLook.gap)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background((line.isAdded ? OrcaAgentLook.green : OrcaAgentLook.red).opacity(0.11))
                }
                if let more = diff.more {
                    Text(more).font(OrcaAgentLook.small).foregroundStyle(OrcaAgentLook.faint)
                        .padding(.horizontal, OrcaAgentLook.gap).padding(.top, 3)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: 84)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner).fill(OrcaAgentLook.shell))
        .clipShape(RoundedRectangle(cornerRadius: OrcaAgentLook.controlCorner))
    }
}

/// The card's keys while it has the keyboard: arrows, Return, Esc, Tab, and a digit for an option.
struct OrcaAgentDockKeys: ViewModifier {
    enum Key: Equatable { case up, down, left, right, enter, escape, tab, digit(Int), text(String) }

    let press: (Key) -> Bool

    func body(content: Content) -> some View {
        if #available(macOS 14, *) {
            content.onKeyPress(phases: .down) { event in
                let plain = event.modifiers.isEmpty || event.modifiers == .numericPad
                guard plain || event.modifiers == .shift else { return .ignored }
                let key: Key? = switch event.key {
                case .upArrow: .up
                case .downArrow: .down
                case .leftArrow: .left
                case .rightArrow: .right
                case .return: .enter
                case .escape: .escape
                case .tab: .tab
                default: Self.typed(event.characters, plain: plain)
                }
                guard let key else { return .ignored }
                return press(key) ? .handled : .ignored
            }
        } else {
            content
        }
    }

    /// A digit picks an option; other letters and signs are words. A space or a key with no character is neither.
    private static func typed(_ characters: String, plain: Bool) -> Key? {
        if plain, let digit = Int(characters), (1...9).contains(digit) { return .digit(digit) }
        let printable = characters.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }
        return !characters.isEmpty && characters != " " && printable ? .text(characters) : nil
    }
}

/// A plan: its title (its first heading) and the rest, and how many numbered steps it has.
struct OrcaAgentPlan {
    var title: String?
    var body: String
    var steps: Int

    init(_ text: String) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), lines[first].hasPrefix("# ") {
            var heading = lines[first].dropFirst(2).trimmingCharacters(in: .whitespaces)
            if heading.hasPrefix("Plan:") { heading = heading.dropFirst(5).trimmingCharacters(in: .whitespaces) }
            title = heading
            lines.remove(at: first)
        }
        body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        steps = lines.filter { $0.firstMatch(of: #/^\d+\. /#) != nil }.count
    }
}

/// The plan Claude asks to start on, in the conversation: its title and Open in editor on a quiet first line,
/// then the whole plan, with no warm edge (its question has that); the conversation scrolls, not the card.
struct OrcaAgentPlanCard: View {
    let text: String
    let file: String?
    let approved: Bool

    var body: some View {
        let plan = OrcaAgentPlan(text)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Text(approved ? "Plan ✓" : "Plan").foregroundStyle(OrcaAgentLook.muted)
                Text(plan.title ?? "Claude's plan").lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                if let file {
                    OrcaAgentMiniLink(title: "Open in editor", help: "Open the plan's file") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: file))
                    }
                    .padding(.trailing, -OrcaAgentLook.halfGap)
                }
            }
            .font(OrcaAgentLook.small).foregroundStyle(OrcaAgentLook.faint)
            .padding(.leading, OrcaAgentLook.textInset).padding(.trailing, OrcaAgentLook.trailing)
            .padding(.top, 4).frame(height: 36)
            OrcaAgentReply(text: plan.body, listInk: OrcaAgentLook.text)
                .padding(.leading, OrcaAgentLook.textInset).padding(.trailing, OrcaAgentLook.trailing)
                .padding(.vertical, OrcaAgentLook.halfGap)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 1)
        .background(OrcaAgentLook.panel)
        .clipShape(RoundedRectangle(cornerRadius: OrcaAgentLook.cardCorner))
    }
}

/// A small text button: Edit, Cancel, Open in editor.
struct OrcaAgentMiniLink: View {
    let title: String
    var help: String?
    var danger = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: act) {
            Text(title).font(OrcaAgentLook.small)
                .foregroundStyle(hovered ? (danger ? OrcaAgentLook.red : OrcaAgentLook.text) : OrcaAgentLook.muted)
                .padding(.horizontal, OrcaAgentLook.halfGap).padding(.vertical, 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(OrcaAgentHoverStyle(radius: OrcaAgentLook.tagCorner))
        .onHover { hovered = $0 }
        .modifier(WexKeyFocus(radius: OrcaAgentLook.tagCorner, action: act))
        .help(help ?? title)
        .accessibilityLabel(help ?? title)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    private func act() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        action()
    }
}
#endif
