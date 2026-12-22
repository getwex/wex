#if os(macOS)
import AppKit
import GhosttyKit
import SwiftUI

/// While an agent is in the terminal: your last request as Claude Code
/// draws it (its band, "❯ " and your words), stuck over the terminal's top
/// once its own rows scroll up out of view, and gone while they show. At
/// its right, the status mark, the state in a word and how long the turn
/// has run. It covers the terminal's top rows; the window keeps its size.
struct TurnPin: View {
    /// How often the pane's screen is read for the request's own rows.
    static let tick: Duration = .milliseconds(150)

    /// The terminal's font, at no more than 14 points.
    /// Its default is one the app carries, loaded with the Mac's fonts here.
    @MainActor static func font(bold: Bool = false) -> NSFont {
        let prefs = TerminalFontPreferences.shared
        if prefs.settings == TerminalFontSettings() { prefs.refresh() }
        // The Lostty window style's terminals are 12.5 points unless you chose a size.
        let size = min(CGFloat(prefs.settings.size ?? (LosttyWindowStyle.isMockup ? 12.5 : TerminalFontSettings.defaultSize)), 14)
        let family = prefs.settings.family ?? TerminalFontSettings.defaultFamily
        _ = PaneFont.mono(size, bold ? .bold : .regular)
        let face = NSFontManager.shared.font(withFamily: family, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: size)
        return face ?? .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    @ObservedObject var model: ExtensionSidebarModel

    var body: some View {
        if model.hasTurn, let pane = model.focusedSurfaceID {
            TurnPinLive(pane: pane, light: model.paneGround.isLight).id(pane)
        }
    }

    /// Whether `screen` shows the request's own first row: a prompt mark
    /// (Claude's ❯, Codex's ›, Gemini's >), then its first words.
    static func shows(_ ask: String, on screen: String) -> Bool {
        let key = String(flat(ask).prefix(24))
        guard !key.isEmpty else { return true }
        return screen.split(separator: "\n").contains { row in
            let start = row.drop { $0 == " " }
            guard let mark = start.first, "❯›>".contains(mark) else { return false }
            return flat(String(start.dropFirst())).hasPrefix(key)
        }
    }

    /// The words on one line, one space apart.
    static func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}

extension ExtensionSidebarModel {
    /// What the pin and now line are drawn on: the focused pane's
    /// background; in the Lostty window style (wex), the artifact's
    /// terminal color.
    var paneGround: NSColor {
        LosttyWindowStyle.isMockup ? NSColor(WexTheme.terminalBackground) : paneColor ?? cardColor ?? chromeColor ?? .windowBackgroundColor
    }
}

/// The pin with its pane's request, while the request's own rows are off the screen.
private struct TurnPinLive: View {
    let pane: UUID
    let light: Bool
    @StateObject private var pin: PanePin
    @State private var onScreen = true
    @State private var grid: TurnPinGrid?

    init(pane: UUID, light: Bool) {
        self.pane = pane
        self.light = light
        _pin = StateObject(wrappedValue: PanePin(pane))
    }

    var body: some View {
        if let turn = pin.turn {
            let ask = turn.ask.text
            VStack(spacing: 0) {
                if !onScreen, let grid {
                    TurnPinRows(ask: ask, light: light, grid: grid,
                                state: TurnPinState(now: pin.now, started: turn.ask.date, ended: turn.reply?.date ?? pin.now.since, light: light))
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .animation(.easeOut(duration: 0.12), value: onScreen)
            .task(id: ask) {
                while !Task.isCancelled {
                    if let view = (NSApp.delegate as? AppDelegate)?.findSurface(forUUID: pane) {
                        let shows = TurnPin.shows(ask, on: TicketDelivery.screen(of: view))
                        if shows != onScreen { onScreen = shows }
                        if let now = TurnPinGrid(view), now != grid { grid = now }
                    }
                    try? await Task.sleep(for: TurnPin.tick)
                }
            }
        }
    }
}

/// Where the terminal's rows sit in its view, in points: the pin covers
/// its first rows exactly, as Claude Code's own band does.
struct TurnPinGrid: Equatable {
    var top: CGFloat
    var left: CGFloat
    var width: CGFloat
    var row: CGFloat

    init(top: CGFloat, left: CGFloat, width: CGFloat, row: CGFloat) {
        (self.top, self.left, self.width, self.row) = (top, left, width, row)
    }

    @MainActor init?(_ view: Ghostty.SurfaceView) {
        guard let surface = view.surface, let scale = view.window?.backingScaleFactor else { return nil }
        let size = ghostty_surface_size(surface)
        let row = CGFloat(size.cell_height_px) / scale, column = CGFloat(size.cell_width_px) / scale
        guard row > 0, column > 0 else { return nil }
        // The cursor's cell, from the view's corner: the top padding is what's
        // left over whole rows. The left one, wider than a cell in the Lostty
        // window style, is its setting.
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        top = CGFloat(y).truncatingRemainder(dividingBy: row)
        left = LosttyWindowStyle.isMockup ? LosttyWindowStyle.mockupPaddingX : CGFloat(x).truncatingRemainder(dividingBy: column)
        self.width = CGFloat(size.columns) * column
        self.row = row
    }
}

/// The pin's colors: in the dark, those of the artifact.
struct TurnPinInk {
    let bright, text, grey, faint, band, working, waiting, failed: Color

    init(light: Bool) {
        let look = PaneTaskLook(light: light)
        func hex(_ value: UInt32) -> Color {
            Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
        if light {
            (bright, text, grey, faint) = (look.text, look.text, look.meta, look.dim)
            band = Color.black.opacity(0.06)
            (working, waiting, failed) = (look.done, look.quiet, look.failed)
        } else {
            (bright, text, grey, faint) = (.white, hex(0xD9D6DC), hex(0x908A97), hex(0x625C69))
            // Claude Code's request band and words in the Lostty theme (~/.claude/themes/lostty.json).
            band = hex(0x211E26)
            (working, waiting, failed) = (hex(0x7FD39B), hex(0xE8C070), hex(0xFF8F98))
        }
    }
}

/// The pin, from plain values: "❯ " and the request on its band, on two
/// lines at most, the state at the right.
struct TurnPinRows: View {
    let ask: String
    let light: Bool
    let grid: TurnPinGrid
    var state: TurnPinState?

    var body: some View {
        let ink = TurnPinInk(light: light)
        let spacing = max(0, grid.row - Self.natural)
        HStack(alignment: .top, spacing: 0) {
            (Text("❯ ").foregroundStyle(ink.grey) + Text(TurnMask.masked(TurnPin.flat(ask))).foregroundStyle(ink.text))
                .font(Font(TurnPin.font()))
                .lineLimit(2).truncationMode(.tail)
                .lineSpacing(spacing)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 16)
            if let state { state.frame(height: Self.natural).padding(.trailing, 8) }
        }
        .padding(.vertical, spacing / 2)
        .frame(maxWidth: grid.width, alignment: .leading)
        .background(ink.band)
        .padding(.horizontal, grid.left)
        .padding(.top, grid.top)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You asked: \(TurnRule.shown(ask))" + (state.map { ". \($0.word)" } ?? ""))
    }

    /// A line of the terminal's font as AppKit sets it; lines sit a terminal row apart.
    @MainActor private static var natural: CGFloat { NSLayoutManager().defaultLineHeight(for: TurnPin.font()) }
}

/// At the pin's right: the status mark, the state in a word, and after a
/// gap, in a fainter grey, how long the turn has run (or ran).
struct TurnPinState: View {
    let now: TurnNow
    let started: Date?
    let ended: Date?
    let light: Bool
    /// Pictures stop the clock.
    var date: Date?

    var word: String {
        switch now.mood {
        case .working: now.text == "Thinking" ? "Thinking" : "Working"
        case .waiting: "Waiting"
        case .failed: "Failed"
        case .done: "Done"
        }
    }

    var body: some View {
        let ink = TurnPinInk(light: light)
        HStack(spacing: 7) {
            TurnMark().fill(mark(ink)).frame(width: 13, height: 13)
            Text(word).foregroundStyle(ink.text)
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                if let total = total(at: date ?? clock.date) {
                    Text(total).monospacedDigit().foregroundStyle(ink.faint).padding(.leading, 3)
                }
            }
        }
        .font(Font(TurnPin.font()))
        .fixedSize()
    }

    /// "31s", "4m 05s", "1h 02m": from your request to now while it works,
    /// to its end after.
    private func total(at date: Date) -> String? {
        guard let started else { return nil }
        let end = now.mood == .working ? date : ended ?? date
        return PaneTaskTime.span(end.timeIntervalSince(started))
    }

    private func mark(_ ink: TurnPinInk) -> Color {
        switch now.mood {
        case .working: ink.working
        case .waiting: ink.waiting
        case .failed: ink.failed
        case .done: ink.grey
        }
    }
}

/// The status mark: a ring (r 5.4, 1.3 wide) round a dot (r 2.6), in 13 points.
struct TurnMark: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 13
        let center = CGPoint(x: rect.midX, y: rect.midY)
        func circle(_ radius: CGFloat) -> CGRect {
            CGRect(x: center.x - radius * scale, y: center.y - radius * scale, width: 2 * radius * scale, height: 2 * radius * scale)
        }
        var path = Path(ellipseIn: circle(2.6))
        path.addPath(Path(ellipseIn: circle(5.4)).strokedPath(StrokeStyle(lineWidth: 1.3 * scale)))
        return path
    }
}

/// Not shown yet: its opener comes later. TurnDetail over the top of the terminal while the pin is open.
struct TurnOverlay: View {
    @ObservedObject var model: ExtensionSidebarModel

    var body: some View {
        if model.showsTurn, let pane = model.focusedSurfaceID {
            TurnOpened(pane: pane, chrome: model.cardColor ?? model.chromeColor ?? .windowBackgroundColor).transition(.opacity)
        }
    }
}

/// Follows the panes' words only while it shows.
private struct TurnOpened: View {
    let pane: UUID
    let chrome: NSColor
    @ObservedObject private var turns = PaneTurns.shared
    @ObservedObject private var tasks = PaneTasks.shared

    var body: some View {
        if let turn = turns.turns[pane] {
            GeometryReader { terminal in
                TurnDetail(
                    turn: turn, running: tasks.lists[pane]?.filter { $0.status == .running }.map { TurnMask.masked($0.title) } ?? [],
                    showsEveryCommand: Binding(get: { turns.showsEveryCommand }, set: { turns.setShowsEveryCommand($0) }),
                    look: PaneTaskLook(light: chrome.isLight), room: terminal.size.height)
                    .background(Color(nsColor: chrome))
            }
        }
    }
}

/// The whole request, what you added, how the agent last answered and what
/// still runs: enough to pick a terminal back up.
struct TurnDetail: View {
    private static let maxHeight: CGFloat = 340
    private static let switchHeight: CGFloat = 32

    let turn: TurnAsk
    let running: [String]
    @Binding var showsEveryCommand: Bool
    let look: PaneTaskLook
    /// The terminal's height: on a small card the switch stays in reach.
    var room: CGFloat = .infinity

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                parts
                ScrollView { parts }
            }
            .frame(maxHeight: min(Self.maxHeight, max(0, room - Self.switchHeight)), alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Toggle("Show every command", isOn: $showsEveryCommand).toggleStyle(.switch).controlSize(.mini)
                Spacer(minLength: 8)
                Text("From your next message").foregroundStyle(look.meta).lineLimit(1)
                    .help("Claude's terminals only: Codex and Gemini always show their own")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(look.text)
            .padding(.horizontal, 12)
            .frame(height: Self.switchHeight)
            .overlay(alignment: .top) { look.rowLine.frame(height: 1) }
        }
        .frame(maxWidth: .infinity)
        .background(look.hover)
        .overlay(alignment: .bottom) { look.line.frame(height: 1) }
    }

    private var parts: some View {
        VStack(alignment: .leading, spacing: 12) {
            part("You asked", [TurnRule.shown(turn.ask.text)], turn.ask.date)
            if !turn.since.isEmpty { part("Then you said", turn.since.map(Self.words)) }
            if let reply = turn.reply { part("It ended with", [Self.ending(reply.text)], reply.date) }
            if !running.isEmpty { part("Still running", running) }
            if let before = turn.before { part("The request before", [TurnRule.shown(before.text)], before.date) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func part(_ title: String, _ lines: [String], _ date: Date? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                if let date { Text(date, format: .dateTime.hour().minute()).font(.system(size: 11.5)) }
            }
            .foregroundStyle(look.meta)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(size: 12.5)).lineSpacing(3).foregroundStyle(look.text)
            }
        }
    }

    private static func words(_ since: TurnAsk.Since) -> String {
        switch since {
        case .goAhead(let said, let offer?): "\(TurnRule.shown(said.text))  (to: \(offer.oneLine))"
        case .goAhead(let said, nil), .said(let said), .added(let said): TurnRule.shown(said.text)
        }
    }

    /// Its last few lines, where an answer says what it needs.
    static func ending(_ reply: String) -> String {
        let lines = reply.split(whereSeparator: \.isNewline).map { $0.replacingOccurrences(of: "**", with: "") }
        return lines.suffix(6).joined(separator: "\n")
    }
}
#endif
