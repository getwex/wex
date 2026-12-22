#if os(macOS)
import LosttyRemote
import SwiftUI

/// The bottom bar's Queue panel: each terminal's last queue card, asked
/// for only on a tap. The first tap and Refresh ask in the background
/// (QueueAsk), never typing into the terminal. Every other tap shows the
/// last card. A card the agent sends itself (`wex +card --panel`, the
/// LOSTTY_CARD user var) lands here too.
@MainActor
final class PaneQueue: ObservableObject {
    static let shared = PaneQueue()
    static let userVar = "LOSTTY_CARD"

    struct Card: Equatable {
        let text: String
        let at: Date
    }

    @Published private(set) var cards: [UUID: Card] = [:]
    @Published private(set) var asking: Set<UUID> = []

    /// Asks for `pane`'s queue, for the panel, out of the terminal's sight.
    func ask(_ pane: UUID, agent: TerminalAgent?) {
        guard asking.insert(pane).inserted else { return }
        Task {
            switch await QueueAsk.card(for: pane, agent: agent) {
            case .success(let card): received(card, from: pane)
            case .failure(let error): received("● Queue\n\n  Couldn't get it: \(error == .timedOut ? "no answer in time." : error.message)", from: pane)
            }
        }
    }

    func received(_ text: String, from pane: UUID, at now: Date = Date()) {
        cards[pane] = Card(text: text, at: now)
        asking.remove(pane)
    }

    /// Whether `pane`'s last card has a row waiting on the owner (its `!`).
    func needsYou(_ pane: UUID) -> Bool {
        cards[pane].map { Self.rows($0.text).contains { $0.mark == "!" } } ?? false
    }

    // MARK: - Reading the card

    /// A card's item row, split as the turn view splits it: its first
    /// column, what's between, and its mark with its note.
    struct Row: Equatable {
        let first: String, between: String, mark: String, note: String
    }

    static func rows(_ text: String) -> [Row] {
        text.split(separator: "\n", omittingEmptySubsequences: false).compactMap { row(String($0)) }
    }

    static func row(_ line: String) -> Row? {
        guard let match = line.firstMatch(of: #/^  (\S.*?)(\s{2,}.*?\s{2,})([✓◐○▸◦!])( .*)$/#) else { return nil }
        return Row(first: String(match.1), between: String(match.2), mark: String(match.3), note: String(match.4))
    }

    static func age(_ at: Date, now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(at) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }
}

/// The card as the turn view colors it: the title, the grey header, each
/// row's first column bold and its state by its mark, the closing labels grey.
struct QueueCardText: View {
    let text: String

    static let accent = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    static let grey = Color(red: 0x90 / 255, green: 0x8A / 255, blue: 0x97 / 255)
    static let ink: [String: Color] = [
        "✓": Color(red: 0x7F / 255, green: 0xD3 / 255, blue: 0x9B / 255),
        "◐": Color(red: 0xE8 / 255, green: 0xC0 / 255, blue: 0x70 / 255),
        "○": Color(red: 0x8F / 255, green: 0xB4 / 255, blue: 0xFF / 255),
        "▸": accent, "◦": grey,
        "!": Color(red: 0xE8 / 255, green: 0xC0 / 255, blue: 0x70 / 255),
    ]

    var body: some View {
        Text(Self.colored(text))
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(Color(white: 0.86))
            .lineSpacing(2)
            .textSelection(.enabled)
            .fixedSize(horizontal: true, vertical: true)
    }

    static func colored(_ text: String) -> AttributedString {
        var out = AttributedString()
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).enumerated() {
            if index > 0 { out += AttributedString("\n") }
            out += colored(line: line, first: index == 0)
        }
        return out
    }

    private static func colored(line: String, first: Bool) -> AttributedString {
        func part(_ text: String, _ color: Color? = nil, bold: Bool = false) -> AttributedString {
            var piece = AttributedString(text)
            if let color { piece.foregroundColor = color }
            if bold { piece.font = .system(size: 11.5, weight: .bold, design: .monospaced) }
            return piece
        }
        if first, line.hasPrefix("● ") {
            return part("● ", accent) + part(String(line.dropFirst(2)), bold: true)
        }
        if line.hasPrefix("  "), line.dropFirst(2).first?.isUppercase == true, line == line.uppercased() {
            return part(line, grey)
        }
        if let label = line.firstMatch(of: #/^(  )(Good fits:|Next:)(.*)$/#) {
            return part(String(label.1)) + part(String(label.2), grey) + part(String(label.3))
        }
        if let row = PaneQueue.row(line) {
            return part("  ") + part(row.first, bold: true) + part(row.between) + part(row.mark + row.note, ink[row.mark])
        }
        return part(line)
    }
}

/// The panel over the bottom bar: the last card and how old it is, or
/// "Asking…" until the first one comes, and Refresh.
struct QueuePanel: View {
    let pane: UUID
    let agent: TerminalAgent?
    @ObservedObject private var queue = PaneQueue.shared

    var body: some View {
        let card = queue.cards[pane]
        let asking = queue.asking.contains(pane)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if asking {
                    Circle().fill(QueueCardText.accent).frame(width: 6, height: 6)
                    Text("Asking…")
                } else if let card {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(PaneQueue.age(card.at, now: context.date))
                    }
                }
                Button("Refresh") { queue.ask(pane, agent: agent) }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .disabled(asking)
            }
            .font(.system(size: 11))
            .foregroundStyle(Color(white: 0.55))
            if let card {
                QueueCardText(text: card.text)
            } else {
                QueueCardText(text: "● Queue\n\n  The card shows here in a few seconds.")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minWidth: 320, alignment: .leading)
        .fixedSize()
        .background(Color(red: 0x12 / 255, green: 0x10 / 255, blue: 0x15 / 255))
    }
}
#endif
