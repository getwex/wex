#if os(macOS)
import Combine
import Foundation

/// wex: a Claude pane starts with Sharpen on. Once per pane, the first time
/// Claude reports from it: a pane switched off stays off. The panes already
/// seen are kept in `editions/orca/sharpen-seen.json`.
@MainActor
final class OrcaSharpenDefault {
    static let shared = OrcaSharpenDefault(url: OrcaData.folder.appendingPathComponent("sharpen-seen.json"))

    private let url: URL
    private var seen: Set<UUID>
    private var watch: AnyCancellable?

    init(url: URL) {
        self.url = url
        let saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([UUID].self, from: $0) }
        seen = Set(saved ?? [])
    }

    func start() {
        guard watch == nil else { return }
        watch = ClaudeUsageRuntime.shared.$sessions.sink { [weak self] panes in self?.saw(panes) }
    }

    private func saw(_ panes: Set<UUID>) {
        let fresh = panes.subtracting(seen)
        guard !fresh.isEmpty else { return }
        for pane in fresh { PaneSharpens.shared.setOn(true, for: pane) }
        seen.formUnion(fresh)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Array(seen)).write(to: url, options: .atomic)
    }
}
#endif
