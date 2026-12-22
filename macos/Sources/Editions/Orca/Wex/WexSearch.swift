import AppKit
import SwiftUI

/// "Search or ask": a 32pt box that opens the search panel in its place.
struct WexSearchBox: View {
    @ObservedObject var state: WexSideMenuState

    var body: some View { WexSearchField(ask: state.ask) }
}

struct WexSearchField: View {
    @ObservedObject var ask: WexAskModel
    @State private var hover = false

    var body: some View {
        Button { ask.open() } label: {
            HStack(spacing: 8) {
                WexMagnifier()
                // The artifact's placeholder sits 1pt above center.
                Text("Search or ask")
                    .offset(y: -1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .foregroundStyle(WexTheme.textSecondary)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .circular).fill(WexTheme.background))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(hover ? WexAskStyle.hoverHairline : WexTheme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The artifact's .sbox: the I-beam, as over a text field.
        .backport.pointerStyle(.horizontalText)
        // .sbox:focus-visible: the 2pt accent ring.
        .modifier(WexKeyFocus(radius: 8) { ask.open() })
        .onHover { hover = $0 }
        .opacity(ask.visible ? 0 : 1)
        .accessibilityLabel("Search or ask")
    }
}

/// The artifact's 14×14 magnifier: a 4.5 circle and a round-capped handle, stroked 1.6.
struct WexMagnifier: View {
    var body: some View {
        Canvas { ctx, _ in
            var path = Path(ellipseIn: CGRect(x: 1.5, y: 1.5, width: 9, height: 9))
            path.move(to: CGPoint(x: 9.5, y: 9.5))
            path.addLine(to: CGPoint(x: 13, y: 13))
            ctx.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .frame(width: 14, height: 14)
    }
}

enum WexAskStyle {
    static let hoverHairline = Color(losttyHex: 0x3D3846)
    static let dropdown = Color(losttyHex: 0x1B1920)
    static let rowHover = Color(losttyHex: 0x2A2630)
    static let menuHover = Color(losttyHex: 0x35303D)
    static let answerText = Color(losttyHex: 0xE4DFE8)
    /// The panel grows from the box: .32s cubic-bezier(.2,.85,.25,1).
    static let grow = Animation.timingCurve(0.2, 0.85, 0.25, 1, duration: 0.32)
    /// CSS's `ease`.
    static func ease(_ duration: TimeInterval) -> Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: duration) }
    /// The grow, or none with Reduce Motion (the artifact's `prefers-reduced-motion` drops `.ask`'s transition).
    static var growNow: Animation? { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : grow }
    static let close: TimeInterval = 0.26
    /// Half of what CSS's line-height 1.5 adds to a 13.5pt line: 20.25 - 16, halved.
    static let halfLeading: CGFloat = 2.125
    /// What CSS's line-height 1.35 adds to an 11pt semibold line: 14.85 - 13. Chrome draws the
    /// glyphs at the line's top (the shots line up), so it all goes below.
    static let headingLeading: CGFloat = 1.85
}

/// The search panel's state: open or not, the query, the scope, and the answer under way.
@MainActor
final class WexAskModel: ObservableObject {
    enum Phase: Equatable {
        case results
        case thinking(String)
        /// The answer, and how many of its words show so far.
        case answer(WexAnswer, words: Int)
        case failed(String)
    }

    /// The panel is on screen (open, or closing).
    @Published private(set) var visible = false
    /// The panel is open: wide, its dropdown showing.
    @Published private(set) var isOpen = false
    @Published var query = ""
    @Published var scope: UUID?
    @Published var scopeMenu = false
    @Published private(set) var phase = Phase.results
    @Published var focusField = false
    /// The box's width (where the panel starts and ends) and the panel's full width.
    @Published var boxWidth: CGFloat = 250
    @Published var fullWidth: CGFloat = 640

    /// The panel's parts on screen, in the overlay's coordinates: clicks elsewhere pass through.
    var panelRect: CGRect = .zero
    var menuRect: CGRect = .zero
    var scopeRect: CGRect = .zero

    weak var canvas: CanvasController?
    var snapshot: () -> WexSnapshot = { WexSnapshot() }
    var changed: () -> Void = {}
    /// The zone page open in the side menu: the panel opens scoped to it.
    var page: () -> UUID? = { nil }
    /// A result or source chip: its row selected, the canvas there, the pane flashed.
    var activate: (UUID) -> Void = { _ in }

    /// Backtick dictation into the field: the mic's level, the send bar, a note while it loads.
    struct Voice: Equatable {
        var level = 0.0
        var progress = 0.0
        var note: String?
    }
    @Published private(set) var voice: Voice?
    /// What was typed before the dictation: the words go after it.
    private var beforeVoice = ""

    /// The scope came from the zone page, not from a pick: it follows the page.
    private var autoScope = false

    private var asked: String?
    private var handle: RunHandle?
    private var stream: Timer?
    private var closing: DispatchWorkItem?

    func open() {
        guard !isOpen else { return }
        closing?.cancel()
        if scope.map({ id in snapshot().zone(id) == nil }) == true { scope = nil }
        if scope == nil || autoScope {
            scope = page()
            autoScope = scope != nil
        }
        phase = .results
        visible = true
        changed()
        DispatchQueue.main.async { [self] in
            withAnimation(WexAskStyle.growNow) { isOpen = true }
            changed()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [self] in focusField = true }
    }

    func close() {
        guard isOpen else { return }
        scopeMenu = false
        stop()
        withAnimation(WexAskStyle.growNow) { isOpen = false }
        focusField = false
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isOpen else { return }
            self.visible = false
            self.query = ""
            self.phase = .results
            self.changed()
        }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + WexAskStyle.close, execute: work)
    }

    /// Esc: the scope menu first, then the panel.
    func escape() {
        if scopeMenu { scopeMenu = false; focusField = true } else { close() }
    }

    /// The query changed by hand: back to results. A suggestion fills it in as it's asked; that stays.
    func typed() {
        let head = String(query.dropLast())
        if query.hasSuffix(" "), let slash = Self.slash(in: head) {
            let word = head[head.index(after: slash)...]
            if !word.isEmpty, !word.contains(" "), let first = Self.projects(String(word), in: snapshot().ordered).first {
                pickTyped(first)
                return
            }
        }
        guard query.trimmingCharacters(in: .whitespacesAndNewlines) != asked else { return }
        stop()
        scopeMenu = false
        phase = .results
    }

    func setScope(_ id: UUID?) {
        scope = id
        autoScope = false
        scopeMenu = false
        if let asked { answer(asked) } else { phase = .results }
        focusField = true
    }

    var scopeName: String { snapshot().zone(scope)?.name ?? "all projects" }

    /// "/name" at the query's end: the project name typed so far, without the slash.
    var scopeWord: String? {
        guard let slash = Self.slash(in: query) else { return nil }
        let word = query[query.index(after: slash)...]
        return word.contains(" ") ? nil : String(word)
    }

    /// The last "/" that starts a word: a path's slash ("src/build") isn't a project.
    static func slash(in text: String) -> String.Index? {
        guard let slash = text.lastIndex(of: "/") else { return nil }
        return slash == text.startIndex || text[text.index(before: slash)].isWhitespace ? slash : nil
    }

    /// The projects the typed word picks, best first: names that start with it, then names that
    /// hold its letters in order ("losty" finds Lostty).
    static func projects(_ word: String, in zones: [WexSnapshot.Zone]) -> [WexSnapshot.Zone] {
        let word = word.lowercased()
        func inOrder(_ name: String) -> Bool {
            var rest = word[...]
            for char in name where rest.first == char { rest = rest.dropFirst() }
            return rest.isEmpty
        }
        let starts = zones.filter { $0.name.lowercased().hasPrefix(word) }
        let rest = zones.filter { !$0.name.lowercased().hasPrefix(word) && inOrder($0.name.lowercased()) }
        return starts + rest
    }

    func typedProjects() -> [WexSnapshot.Zone] {
        scopeWord.map { Self.projects($0, in: snapshot().ordered) } ?? []
    }

    /// A project from "/name": it fills the pill and leaves the query.
    func pickTyped(_ zone: WexSnapshot.Zone) {
        if let slash = Self.slash(in: query) { query = String(query[..<slash]) }
        setScope(zone.id)
    }

    /// Return: the first project while "/name" is typed, else the question.
    func submit() {
        if scopeWord != nil {
            if let first = typedProjects().first { pickTyped(first) }
        } else {
            answer(query)
        }
    }

    func inScope(_ zone: UUID?) -> Bool {
        guard let scope else { return true }
        guard let zone else { return false }
        return snapshot().deep(scope).contains(zone)
    }

    /// The terminals in scope, in the canvas's card order (the artifact's `allPanes`).
    func panesInScope(_ snap: WexSnapshot) -> [WexSnapshot.Pane] {
        snap.panes.filter { scope == nil || inScope($0.zone) }
    }

    func ticketsInScope() -> [CanvasTicket] {
        (canvas?.tickets ?? []).filter { $0.key != nil && inScope($0.zone) }
    }

    /// The suggestions an empty query shows.
    var suggestions: [String] {
        ["Catch me up on \(snapshot().zone(scope)?.name ?? "everything")", "What’s waiting on me?", "What’s blocked?"]
    }

    /// Up to six terminals in scope whose name, or zone's name, holds the query.
    func matches() -> [WexSnapshot.Pane] {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return [] }
        let snap = snapshot()
        return Array(panesInScope(snap).filter { pane in
            pane.name.lowercased().contains(text) || (snap.zone(pane.zone)?.name.lowercased().contains(text) ?? false)
        }.prefix(6))
    }

    /// A result or a source chip: close, select its row, pan to its card and flash the pane.
    func jump(to pane: UUID) {
        guard snapshot().panes.contains(where: { $0.id == pane }) else { return }
        close()
        activate(pane)
    }

    /// Asks the model, with the scope's terminals and tickets: a spinner, then the answer word by word.
    func answer(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        stop()
        asked = question
        scopeMenu = false
        let snap = snapshot()
        let panes = panesInScope(snap)
        let tickets = ticketsInScope()
        phase = .thinking("Reading \(panes.count) terminals and \(tickets.count) tickets in \(scopeName)…")
        let terminals = panes.map { pane in
            WexAsk.Terminal(pane: pane, zone: snap.zone(pane.zone)?.name, screen: screen(of: pane.id))
        }
        let prompt = WexAsk.prompt(question: question, scope: scopeName, terminals: terminals, tickets: tickets)
        let handle = RunHandle()
        self.handle = handle
        let ids = panes.map(\.id)
        Task { [weak self] in
            let result = await WexAsk.run(prompt, handle: handle)
            guard let self, self.handle === handle, self.asked == question else { return }
            self.handle = nil
            switch result {
            case .success(let reply): self.play(WexAsk.parse(reply, terminals: ids))
            case .failure(let error): if error != .cancelled { self.phase = .failed(error.message) }
            }
        }
    }

    /// Three words every 45ms, as the artifact streams.
    private func play(_ answer: WexAnswer) {
        let total = answer.blocks.reduce(0) { $0 + Self.words($1.text).count }
        phase = .answer(answer, words: 0)
        stream = Timer.scheduledTimer(withTimeInterval: 0.045, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, case .answer(let answer, let shown) = self.phase else { timer.invalidate(); return }
                let next = min(total, shown + 3)
                self.phase = .answer(answer, words: next)
                if next >= total { timer.invalidate(); self.stream = nil }
            }
        }
    }

    static func words(_ text: String) -> [Substring] { text.split(separator: " ") }

    private func stop() {
        handle?.cancel()
        handle = nil
        stream?.invalidate()
        stream = nil
        asked = nil
    }

    private func screen(of pane: UUID) -> String {
        guard let canvas else { return "" }
        for card in canvas.cards {
            if let view = card.surfaceTree.first(where: { $0.id == pane }) {
                return TicketDelivery.screen(of: view)
            }
        }
        return ""
    }
}

/// The open panel: the query field where the box was, grown to min(640, room), and the dropdown
/// below it with the suggestions or results, or the answer. The scope is a pill in the field.
struct WexAskPanel: View {
    @ObservedObject var ask: WexAskModel
    @ObservedObject var model: WexMenuModel
    @State private var revealed: CGFloat = 0
    @State private var bodyHeight: CGFloat = 0
    @State private var listHeight: CGFloat = 0
    static let space = "wexAsk"

    private var snap: WexSnapshot { model.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            field
            dropdown
        }
        .frame(width: ask.isOpen ? ask.fullWidth : ask.boxWidth, alignment: .topLeading)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { ask.panelRect = $0 }
        .overlay(alignment: .topLeading) { scopeMenu }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
        .opacity(ask.visible ? 1 : 0)
        .onChange(of: ask.isOpen) { _, open in
            withAnimation(WexAskStyle.ease(0.3).delay(0.08)) { revealed = open ? 480 : 0 }
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            WexMagnifier()
            scopePill
            ZStack(alignment: .leading) {
                // macOS draws a prompt in its own grey, so the placeholder is a Text in the artifact's.
                if ask.query.isEmpty {
                    Text(ask.voice.map { $0.note ?? "Listening…" } ?? "Search or ask")
                        .font(.system(size: 13))
                        .foregroundStyle(WexTheme.textSecondary)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                WexQueryField(text: $ask.query, focused: $ask.focusField) { ask.submit() }
                    .onChange(of: ask.query) { _, _ in ask.typed() }
            }
            if let voice = ask.voice { WexVoiceMeter(voice: voice) }
        }
        .foregroundStyle(WexTheme.textSecondary)
        .padding(.horizontal, 11)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .circular).fill(WexTheme.background))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
    }

    private var dropdown: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The list scrolls past 440pt, as the artifact's .ab.
            ScrollView(.vertical) {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollIndicators(listHeight > 440 ? .automatic : .never)
            .scrollDisabled(listHeight <= 440)
            .frame(height: min(listHeight, 440))
        }
        .padding(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
        .frame(height: min(bodyHeight, revealed), alignment: .top)
        .clipped()
        .background(RoundedRectangle(cornerRadius: 10, style: .circular).fill(WexAskStyle.dropdown))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(ask.isOpen ? WexAskStyle.hoverHairline : .clear, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .circular))
        .opacity(ask.isOpen ? 1 : 0)
        .animation(WexAskStyle.ease(0.2).delay(0.12), value: ask.isOpen)
        .shadow(color: .black.opacity(ask.isOpen ? 0.55 : 0), radius: 30, y: 24)
        .animation(WexAskStyle.ease(0.3), value: ask.isOpen)
    }

    /// The scope, a pill in the query field between the magnifier and the words: it opens the scope menu.
    private var scopePill: some View {
        Button { ask.scopeMenu.toggle() } label: {
            HStack(spacing: 6) {
                if let zone = snap.zone(ask.scope) {
                    WexAskSquare(zone: zone, size: 9, snap: snap)
                    Text(zone.name).lineLimit(1)
                } else {
                    Text("All projects")
                }
                Text("▾").font(.system(size: 10)).foregroundStyle(WexTheme.textSecondary)
            }
            .font(.system(size: 12))
            .foregroundStyle(WexTheme.textPrimary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .circular).fill(WexTheme.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .accessibilityLabel("In \(snap.zone(ask.scope)?.name ?? "All projects")")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { ask.scopeRect = $0 }
        .fixedSize()
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch ask.phase {
            case .results: results
            case .thinking(let line): WexAskThinking(line: line).padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
            case .answer(let answer, let words): answerView(answer, words: words)
            case .failed(let message):
                Text(message)
                    .font(.system(size: 13.5))
                    .foregroundStyle(WexTheme.textSecondary)
                    .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var results: some View {
        if ask.scopeWord != nil {
            projects
        } else if ask.query.trimmingCharacters(in: .whitespaces).isEmpty {
            ForEach(ask.suggestions, id: \.self) { text in
                WexAskRow { ask.query = text; ask.answer(text) } label: {
                    WexMagnifier().foregroundStyle(WexTheme.textSecondary).frame(width: 14)
                    Text(text)
                }
            }
        } else {
            let matches = ask.matches()
            if !matches.isEmpty {
                Text("Terminals")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WexTheme.textSecondary)
                    .padding(.bottom, WexAskStyle.headingLeading)
                    .padding(EdgeInsets(top: 8, leading: 14, bottom: 4, trailing: 14))
                ForEach(matches) { pane in
                    WexAskRow { ask.jump(to: pane.id) } label: {
                        // The artifact's icon() bare, 13pt, not in a 14pt .ic.
                        WexAskMark(status: pane.status, shell: pane.isShell)
                        Text(pane.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        if let zone = snap.zone(pane.zone) {
                            HStack(spacing: 5) {
                                WexAskSquare(zone: zone, size: 9, snap: snap)
                                Text(zone.name)
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(WexTheme.textSecondary)
                        }
                    }
                    .accessibilityIdentifier("wexAskResult:\(pane.name)")
                }
            }
            WexAskRow { ask.answer(ask.query) } label: {
                Text("✦").foregroundStyle(WexTheme.accent).frame(width: 14)
                (Text("Ask ") + Text("“\(ask.query.trimmingCharacters(in: .whitespaces))”").bold()
                    + Text(" in \(ask.scopeName)"))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("return")
                    .font(.system(size: 11))
                    .foregroundStyle(WexTheme.textSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
            }
        }
    }

    /// "/name": the projects it picks; return takes the first, as the hint says.
    @ViewBuilder private var projects: some View {
        let found = ask.typedProjects()
        Text("Projects")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(WexTheme.textSecondary)
            .padding(EdgeInsets(top: 8, leading: 14, bottom: 4, trailing: 14))
        if found.isEmpty {
            Text("No project called “\(ask.scopeWord ?? "")”")
                .font(.system(size: 13))
                .foregroundStyle(WexTheme.textSecondary)
                .padding(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
        }
        ForEach(Array(found.enumerated()), id: \.offset) { index, zone in
            WexAskRow { ask.pickTyped(zone) } label: {
                WexAskSquare(zone: zone, size: 9, snap: snap).frame(width: 14)
                Text(zone.name).frame(maxWidth: .infinity, alignment: .leading)
                if index == 0 {
                    Text("return")
                        .font(.system(size: 11))
                        .foregroundStyle(WexTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
                }
            }
            .accessibilityIdentifier("wexAskProject:\(zone.name)")
        }
    }

    private func answerView(_ answer: WexAnswer, words shown: Int) -> some View {
        var left = shown
        let parts: [(WexAnswer.Block, String)] = answer.blocks.map { block in
            let words = WexAskModel.words(block.text)
            let take = min(words.count, max(left, 0))
            left -= words.count
            return (block, words.prefix(take).joined(separator: " "))
        }
        let total = answer.blocks.reduce(0) { $0 + WexAskModel.words($1.text).count }
        // The artifact's margins, collapsed as CSS does: 4 after the heading and between blocks,
        // 2 between list items, 10 above the chips; each line 1.5 × 13.5 tall.
        func gap(_ index: Int) -> CGFloat {
            guard index > 0 else { return 4 }
            if case .bullet = parts[index].0, case .bullet = parts[index - 1].0 { return 2 }
            return 4
        }
        return VStack(alignment: .leading, spacing: 0) {
            Text(answer.head)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(WexTheme.textPrimary)
                .padding(.vertical, 2)
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                let (block, text) = part
                Group {
                    switch block {
                    case .paragraph:
                        Text(text)
                    case .bullet:
                        // CSS's disc marker: 4pt, its middle 13pt left of the text, at x-height.
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Circle()
                                .frame(width: 4, height: 4)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2.2 }
                                .padding(.leading, 3)
                                .frame(width: 18, alignment: .leading)
                            Text(text)
                        }
                    }
                }
                .padding(.vertical, WexAskStyle.halfLeading)
                .padding(.top, gap(index))
            }
            if shown >= total, !answer.panes.isEmpty || !answer.tickets.isEmpty {
                WexAskChips(answer: answer, snap: snap) { ask.jump(to: $0) }
                    .padding(.top, 10)
            } else {
                Color.clear.frame(height: 4)
            }
        }
        .font(.system(size: 13.5))
        .lineSpacing(2 * WexAskStyle.halfLeading)
        .foregroundStyle(WexAskStyle.answerText)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
    }

    @ViewBuilder private var scopeMenu: some View {
        if ask.scopeMenu {
            // No "All projects" row: with no project picked the scope is all of them, and the
            // picked one, chosen again, is unpicked.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(snap.ordered) { zone in
                    WexScopeOption(on: ask.scope == zone.id, indent: zone.parent != nil) {
                        ask.setScope(ask.scope == zone.id ? nil : zone.id)
                    } label: {
                        WexAskSquare(zone: zone, size: 9, snap: snap)
                        Text(zone.name)
                    }
                }
            }
            .padding(5)
            .frame(minWidth: 170, alignment: .leading)
            .fixedSize()
            .background(RoundedRectangle(cornerRadius: 8, style: .circular).fill(WexTheme.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 15, y: 12)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { ask.menuRect = $0 }
            .onDisappear { ask.menuRect = .zero }
            .offset(x: max(8 - 10, ask.scopeRect.minX), y: ask.scopeRect.maxY + 4)
        }
    }
}

extension WexAskModel: VoiceField {
    func voiceBegan(note: String?) {
        beforeVoice = query
        voice = Voice(note: note)
    }

    func voiceHeard(_ words: String) {
        voice?.note = nil
        query = spoken(words)
    }

    func voiceTick(level: Double, progress: Double) {
        voice?.level = level
        voice?.progress = progress
    }

    /// Sent: the words are asked, as Return would. Dropped: the field goes back to what was typed.
    func voiceEnded(_ words: String?, note: String?) {
        voice = nil
        if let words {
            query = spoken(words)
            submit()
        } else {
            query = beforeVoice
            if let note { phase = .failed(note) }
        }
    }

    private func spoken(_ words: String) -> String {
        beforeVoice.isEmpty || beforeVoice.hasSuffix(" ") ? beforeVoice + words : beforeVoice + " " + words
    }
}

/// The open field's text: an NSTextField with its own field editor, so the caret is the artifact's,
/// 1pt in the text color (#F4F1F6); a SwiftUI TextField uses the window's shared editor and the
/// system's 2pt accent caret.
struct WexQueryField: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.cell = WexQueryCell(textCell: "")
        field.isEditable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.font = .systemFont(ofSize: 13)
        field.textColor = NSColor(losttyHex: 0xF4F1F6)
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search terminals or ask anything")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // While editing, through the editor with the caret at the end: setting the field's value
        // selects all of it, so words that come in (dictation, a "/" pick) would show selected.
        if field.stringValue != text {
            if let editor = field.currentEditor() {
                editor.string = text
                editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            } else {
                field.stringValue = text
            }
        }
        // Losing focus needs nothing here: once the panel has closed, the canvas window hands the
        // keys back to the focused terminal (WexCanvasContent.askChanged).
        if focused, field.currentEditor() == nil {
            DispatchQueue.main.async { if focused, field.currentEditor() == nil { field.window?.makeFirstResponder(field) } }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: WexQueryField

        init(_ parent: WexQueryField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidBeginEditing(_ note: Notification) {
            if !parent.focused { parent.focused = true }
        }

        func controlTextDidEndEditing(_ note: Notification) {
            if parent.focused { parent.focused = false }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.submit()
            return true
        }
    }
}

final class WexQueryCell: NSTextFieldCell {
    private let editor = WexCaretEditor()

    override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
}

/// A field editor with the legacy caret (AppKit keeps it for a text view that draws its own),
/// narrowed to 1pt and drawn in the text color.
final class WexCaretEditor: NSTextView {
    convenience init() {
        self.init(usingTextLayoutManager: false)
        isFieldEditor = true
        insertionPointColor = NSColor(losttyHex: 0xF4F1F6)
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        var line = rect
        line.size.width = 1
        super.drawInsertionPoint(in: line, color: color, turnedOn: flag)
    }
}

/// A suggestion or result row: 7×8 padding, 9 apart, #2a2630 on hover, radius 6.
struct WexAskRow<Label: View>: View {
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) { label() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.system(size: 13))
                .foregroundStyle(WexTheme.textPrimary)
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 6, style: .circular).fill(hover ? WexAskStyle.rowHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .onHover { hover = $0 }
        .padding(.horizontal, 6)
    }
}

struct WexScopeOption<Label: View>: View {
    var on: Bool
    var indent: Bool
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                label()
                Spacer(minLength: 12)
                if on { Text("✓").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true) }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.system(size: 12.5))
                .foregroundStyle(on ? WexTheme.accent : WexTheme.textPrimary)
                .padding(.vertical, 6)
                .padding(.leading, indent ? 22 : 8)
                .padding(.trailing, 8)
                .background(RoundedRectangle(cornerRadius: 5, style: .circular).fill(hover ? WexAskStyle.menuHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .onHover { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A zone's square: its color; a sub-zone's, its parent's color 45% with white.
struct WexAskSquare: View {
    var zone: WexSnapshot.Zone
    var size: CGFloat
    var snap: WexSnapshot

    var body: some View {
        let color = snap.zone(zone.parent)?.color ?? zone.color
        RoundedRectangle(cornerRadius: 3, style: .circular)
            .fill(zone.parent == nil ? WexTheme.zone(color) : WexTheme.subZoneSquare(color))
            .frame(width: size, height: size)
    }
}

/// A terminal's icon: a shell's prompt, an agent's status mark (dot, gap, ring; asleep the ring alone).
struct WexAskMark: View {
    var status: WexTheme.Status
    var shell: Bool

    var body: some View {
        Canvas { ctx, _ in
            let tone = GraphicsContext.Shading.color(status == .idle ? Color(losttyHex: 0x7D7585) : status.tone)
            if shell {
                var chevron = Path()
                chevron.move(to: CGPoint(x: 2, y: 3))
                chevron.addLine(to: CGPoint(x: 5.5, y: 6.5))
                chevron.addLine(to: CGPoint(x: 2, y: 10))
                var line = Path()
                line.move(to: CGPoint(x: 7, y: 10.5))
                line.addLine(to: CGPoint(x: 11.5, y: 10.5))
                let style = StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)
                ctx.stroke(chevron, with: tone, style: style)
                ctx.stroke(line, with: tone, style: style)
            } else {
                ctx.stroke(Path(ellipseIn: CGRect(x: 1.1, y: 1.1, width: 10.8, height: 10.8)), with: tone, lineWidth: 1.3)
                if status != .asleep {
                    ctx.fill(Path(ellipseIn: CGRect(x: 3.9, y: 3.9, width: 5.2, height: 5.2)), with: tone)
                }
            }
        }
        .frame(width: 13, height: 13)
    }
}

/// "Reading N terminals and M tickets in …" with the spinner.
struct WexAskThinking: View {
    var line: String
    @State private var turn = false

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().stroke(WexTheme.hairline, lineWidth: 2)
                Circle().trim(from: 0, to: 0.25).stroke(WexTheme.accent, lineWidth: 2).rotationEffect(.degrees(-45))
            }
            .frame(width: 10, height: 10)
            .padding(1)
            .rotationEffect(.degrees(turn ? 360 : 0))
            .animation(.linear(duration: 0.8).repeatForever(autoreverses: false), value: turn)
            .onAppear { turn = true }
            // The artifact's .ans line-height 1.5: a 20.25pt line.
            Text(line)
                .lineSpacing(2 * WexAskStyle.halfLeading)
                .padding(.vertical, WexAskStyle.halfLeading)
        }
        .font(.system(size: 13.5))
        .foregroundStyle(WexTheme.textSecondary)
        .padding(.vertical, 4)
    }
}

/// The answer's sources: a chip per terminal (a click pans there) and per ticket.
struct WexAskChips: View {
    var answer: WexAnswer
    var snap: WexSnapshot
    var jump: (UUID) -> Void

    var body: some View {
        WexFlow(spacing: 6) {
            ForEach(answer.panes, id: \.self) { id in
                if let pane = snap.panes.first(where: { $0.id == id }) {
                    WexAskChip { jump(id) } label: {
                        WexAskMark(status: pane.status, shell: pane.isShell)
                        Text(pane.name).lineLimit(1)
                    }
                    .accessibilityIdentifier("wexAskSource:\(pane.name)")
                }
            }
            ForEach(answer.tickets, id: \.self) { key in
                Text(key)
                    .font(.system(size: 12))
                    .foregroundStyle(WexTheme.textSecondary)
                    .padding(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
                    .background(RoundedRectangle(cornerRadius: 12, style: .circular).fill(WexTheme.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
            }
        }
    }
}

struct WexAskChip<Label: View>: View {
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { label() }
                .font(.system(size: 12))
                .foregroundStyle(WexTheme.textPrimary)
                .padding(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 10))
                .background(RoundedRectangle(cornerRadius: 12, style: .circular).fill(WexTheme.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .circular).strokeBorder(hover ? WexTheme.accent : WexTheme.hairline, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .onHover { hover = $0 }
    }
}

/// Chips left to right, wrapping.
struct WexFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var row = rows[rows.count - 1]
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.items.isEmpty }
    }
}

/// Dictation in the search field, at its right end: the red dot, the mic's level, the send bar
/// filling while you're quiet, and the key that throws the words away (as the pane's captions).
struct WexVoiceMeter: View {
    let voice: WexAskModel.Voice

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(Color(red: 0.94, green: 0.33, blue: 0.36)).frame(width: 7, height: 7)
                .opacity(0.55 + 0.45 * voice.level)
            Capsule().fill(WexTheme.hairline)
                .frame(width: 40, height: 3)
                .overlay(alignment: .leading) {
                    Capsule().fill(WexTheme.textPrimary).frame(width: 40 * max(0, min(1, voice.progress)), height: 3)
                }
            Text("esc")
                .font(.system(size: 10.5))
                .foregroundStyle(WexTheme.textSecondary)
                .padding(.horizontal, 5)
                .overlay(RoundedRectangle(cornerRadius: 4, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Listening")
    }
}
