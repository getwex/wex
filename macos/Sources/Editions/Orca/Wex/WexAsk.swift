import AppKit
import Foundation

/// An answer to a question asked in the search panel, as the panel shows it: a heading, paragraphs
/// and bullets, then the terminals and tickets it rests on.
struct WexAnswer: Equatable {
    enum Block: Equatable {
        case paragraph(String)
        case bullet(String)

        var text: String {
            switch self {
            case .paragraph(let text), .bullet(let text): text
            }
        }
    }

    var head: String
    var blocks: [Block]
    var panes: [UUID] = []
    var tickets: [String] = []
}

/// Asks Claude (Haiku, headless, no tools) about the terminals and tickets in a scope: their
/// names, statuses, zones, jobs and the last lines on their screens.
enum WexAsk {
    /// What the prompt says about one terminal.
    struct Terminal {
        var pane: WexSnapshot.Pane
        var zone: String?
        var screen: String
    }

    /// The most lines of a terminal's screen the prompt carries, and the most bytes.
    static let screenLines = 12
    static let screenBytes = 1200

    static func prompt(question: String, scope: String, terminals: [Terminal], tickets: [CanvasTicket]) -> String {
        var lines = [
            "You answer the user's question about their coding terminals in Wex, a terminal app.",
            "Use only the data below. Be brief: at most 80 words.",
            "Reply with JSON only, no code fence:",
            #"{"head":"2 to 5 words","blocks":[{"p":"a sentence"},{"li":"a list item"}],"#
                + #""terminals":["T1"],"tickets":["LT-4"]}"#,
            "Call terminals by their names in the text, never by their ids (T1…).",
            "In terminals, list the ids of only the terminals your answer names; in tickets, the keys it names.",
            "",
            "Question: \(question)",
            "Scope: \(scope)",
            "",
            OrcaModelCalls.dataLine,
            "",
            "Terminals:",
        ]
        for (index, terminal) in terminals.enumerated() {
            let pane = terminal.pane
            var head = "T\(index + 1): \(pane.name), \(pane.status.title.lowercased())"
            if let zone = terminal.zone { head += ", zone \(zone)" }
            if let job = pane.job, !job.isEmpty { head += ", job \(job)" }
            head += pane.isShell ? ", shell" : ", agent"
            lines.append(head)
            let screen = terminal.screen.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .suffix(screenLines)
                .joined(separator: "\n")
            if !screen.isEmpty {
                lines.append("  Screen, last lines:")
                lines.append(SummaryPrompt.truncate(screen, toBytes: screenBytes)
                    .split(separator: "\n").map { "  | " + $0 }.joined(separator: "\n"))
            }
        }
        if terminals.isEmpty { lines.append("(none)") }
        lines += ["", "Tickets:"]
        for ticket in tickets {
            guard let key = ticket.key else { continue }
            var line = "\(key): \(ticket.summary) [\(ticket.state.rawValue)]"
            if let note = ticket.note, !note.isEmpty { line += " note: \(note)" }
            lines.append(line)
        }
        if tickets.isEmpty { lines.append("(none)") }
        return lines.joined(separator: "\n")
    }

    /// The model's JSON as an answer; its terminal ids (T1…) mapped back to panes. Plain text
    /// (no JSON) is one paragraph under "Answer".
    static func parse(_ reply: String, terminals: [UUID]) -> WexAnswer {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close {
            text = String(text[open...close])
        }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            return WexAnswer(head: "Answer", blocks: [.paragraph(reply.trimmingCharacters(in: .whitespacesAndNewlines))])
        }
        let blocks: [WexAnswer.Block] = (object["blocks"] as? [[String: Any]] ?? []).compactMap { block in
            if let p = block["p"] as? String, !p.isEmpty { return .paragraph(p) }
            if let li = block["li"] as? String, !li.isEmpty { return .bullet(li) }
            return nil
        }
        let panes: [UUID] = (object["terminals"] as? [Any] ?? []).compactMap { value in
            guard let id = value as? String, id.hasPrefix("T"), let n = Int(id.dropFirst()),
                  n >= 1, n <= terminals.count else { return nil }
            return terminals[n - 1]
        }
        var seen = Set<UUID>()
        return WexAnswer(
            head: (object["head"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Answer",
            blocks: blocks.isEmpty ? [.paragraph("No answer.")] : blocks,
            panes: panes.filter { seen.insert($0).inserted },
            tickets: Array(NSOrderedSet(array: (object["tickets"] as? [Any] ?? []).compactMap { $0 as? String })
                .compactMap { $0 as? String }))
    }

    private static var found: SummarizerKind?

    /// The model the panel asks: Claude when signed in, else the observer's fallbacks. Found once.
    /// Blocking: call it off the main thread.
    static func summarizer() -> SummarizerKind {
        if let found, found != .none { return found }
        #if DEBUG
        // A test copy runs in a scratch home; it names the real claude and home for this run only.
        if let path = testEnvironment["WEX_ASK_CLAUDE"] {
            found = .claude(path)
            return .claude(path)
        }
        #endif
        let kind = Summarizer.detect()
        found = kind
        return kind
    }

    #if DEBUG
    private static let testEnvironment = ProcessInfo.processInfo.environment
    #endif

    /// Runs `prompt` on the model; the answer's text, or why there's none.
    static func run(_ prompt: String, handle: RunHandle) async -> Result<String, SummaryError> {
        #if DEBUG
        // Layout checks without a model run: a canned reply from a file.
        if let fake = testEnvironment["WEX_ASK_FAKE"], let reply = try? String(contentsOfFile: fake, encoding: .utf8) {
            try? await Task.sleep(for: .milliseconds(700))
            return .success(reply)
        }
        #endif
        let kind = await Task.detached(priority: .userInitiated) { summarizer() }.value
        #if DEBUG
        if case .claude(let path) = kind, let home = testEnvironment["WEX_ASK_HOME"] {
            return await Task.detached(priority: .userInitiated) {
                var base = ProcessInfo.processInfo.environment
                base["HOME"] = home
                let result = ProcessRunner.run(
                    path, ClaudeCLI.arguments, cwd: NSTemporaryDirectory(),
                    environment: Summarizer.environment(for: path, base: base), inheritEnvironment: false,
                    stdin: prompt, timeout: ClaudeCLI.timeout, onStart: handle.started)
                if let tokens = ClaudeCLI.usage(result) { OrcaUsage.ledger.record(tokens, source: .wexAsk) }
                return ClaudeCLI.interpret(result, cancelled: handle.isCancelled)
            }.value
        }
        #endif
        return await Summarizer.run(kind, prompt: prompt, handle: handle, ledger: OrcaUsage.ledger, source: .wexAsk)
    }
}
