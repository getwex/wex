#if os(macOS)
import Foundation

/// The edition's own usage ledger and its words for the usage breakdown.
/// Runs whose source only this edition writes (recap titles) go here, not
/// in Core's ledger, which a Core build would read as empty.
enum OrcaUsage {
    static let ledger = UsageLedger(url: ledgerURL)

    static let codexLedger = UsageLedger(url: ledgerURL.deletingLastPathComponent().appendingPathComponent("codex-usage-ledger.json"))

    static var ledgerURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wex/editions/orca/usage-ledger.json")
    }

    static func name(_ source: LosttyRunSource) -> String {
        switch source {
        case .observer: "notes"
        case .branchSummary: "branch summaries"
        case .recapTitle: "terminal names"
        case .wexAsk: "questions"
        case .queue: "queue cards"
        case .installCards: "install cards"
        case .taskSummary: "task lines"
        case .sharpen: "sharpening"
        }
    }

    /// "notes ≈ 2, tab titles <1": Lostty's points by what its runs were
    /// for, biggest first; nil with fewer than two sources, where the
    /// split says nothing more than the total.
    static func detail(_ points: [LosttyRunSource: Double]) -> String? {
        let parts = points.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : name($0.key) < name($1.key) }
        guard parts.count > 1 else { return nil }
        return parts.map { source, value in
            value < 0.5 ? "\(name(source)) <1" : "\(name(source)) ≈ \(Int(value.rounded()))"
        }.joined(separator: ", ")
    }
}
#endif
