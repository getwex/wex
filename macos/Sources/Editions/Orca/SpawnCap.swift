#if os(macOS)
import Combine
import Foundation

/// Orca: an agent can open terminals for other agents (`lostty
/// +open-terminal`). A helper it opens as a tab in its own card is its
/// peasant and can't open more, so helpers never fan out; a new card it
/// opens is royal, as one the owner opens is. Each peasant is kept with the
/// one that asked, in `spawned.json` (child pane → parent pane, by UUID).
@MainActor
final class SpawnCap: ObservableObject {
    static let shared = SpawnCap(url: OrcaData.folder.appendingPathComponent("spawned.json"))
    static let message = "This terminal was opened by another one, as a helper in its card, so it can't open more. Do it in this terminal instead."

    private let url: URL
    @Published private(set) var parents: [String: String]

    init(url: URL) {
        self.url = url
        parents = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))) ?? [:]
    }

    /// Why a request from pane `asker` can't open a terminal; nil when it can.
    func refusal(from asker: String?) -> String? {
        asker.flatMap { parents[$0] }.map { _ in Self.message }
    }

    /// Pane `child` opened at `parent`'s request. Panes no longer `open`
    /// are forgotten.
    func record(child: UUID, parent: String?, open: Set<String>) {
        guard let parent else { return }
        parents = parents.filter { open.contains($0.key) }
        parents[child.uuidString] = parent
        save()
    }

    /// The owner made a card of `panes` royal: its link to its royal goes,
    /// so it can open terminals again.
    func makeRoyal(_ panes: [UUID]) {
        let ids = Set(panes.map(\.uuidString))
        parents = parents.filter { !ids.contains($0.key) }
        save()
    }

    /// The owner made a card of `panes` a peasant of `royal`'s pane: the
    /// terminals it opened are let go (royal), and it serves `royal`.
    func makePeasant(_ panes: [UUID], of royal: UUID) {
        let ids = Set(panes.map(\.uuidString))
        parents = parents.filter { !ids.contains($0.value) }
        for pane in ids { parents[pane] = royal.uuidString }
        save()
    }

    /// Pane `opener` closed, or its conversation ended: the helpers it
    /// opened with `+open-terminal` (`helper-features.json`,
    /// `helper-keeps.json`) close with it, as no one is left to say whether
    /// they're still needed. Cards the owner made its peasants stay.
    func openerGone(_ opener: UUID) {
        let helpers = Self.helperPanes(in: OrcaData.folder)
        let gone = parents.filter { $0.value == opener.uuidString && helpers.contains($0.key) }.keys.compactMap(UUID.init)
        guard !gone.isEmpty else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        Task.detached(priority: .utility) {
            for helper in gone { TmuxClient().endSessions(showing: helper, ownedBy: pid) }
        }
    }

    /// The panes `+open-terminal` opened as helpers, from the files the CLI keeps.
    nonisolated static func helperPanes(in folder: URL) -> Set<String> {
        ["helper-features.json", "helper-keeps.json"].reduce(into: []) { panes, name in
            let data = try? Data(contentsOf: folder.appendingPathComponent(name))
            let map = data.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            panes.formUnion(map.keys)
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(parents).write(to: url, options: .atomic)
    }
}
#endif
