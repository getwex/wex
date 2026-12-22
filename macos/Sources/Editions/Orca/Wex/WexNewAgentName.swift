#if os(macOS)
import Foundation

/// A new agent's name until it names itself, as wex numbers them: its
/// recipe lowercased and one more than the terminals already in its zone,
/// "worker 3" (the artifact's newAgent).
@MainActor
enum WexNewAgentName {
    private(set) static var byPane: [UUID: String] = [:]

    static func name(recipe: String, terminalsInZone: Int) -> String {
        "\(recipe.lowercased()) \(terminalsInZone + 1)"
    }

    /// The terminals the side menu lists in `zone` (nil: no zone): each
    /// card's own panes, without the helpers stacked on it.
    static func terminals(in zone: UUID?, of canvas: CanvasController) -> Int {
        canvas.cards.reduce(0) { count, card in
            guard let frame = canvas.model.card(card.id)?.frame, canvas.model.zone(for: frame) == zone else { return count }
            return count + WexSnapshot.mainPanes(of: card).count
        }
    }

    static func set(_ name: String, for pane: UUID) {
        byPane[pane] = name
    }
}
#endif
