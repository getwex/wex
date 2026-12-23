#if os(macOS)
import Foundation

/// The test copies of Wex an agent opened for a feature (macos/debug-window), deleted when the feature is done.
/// Wex asks first, until the owner ticks the notice's checkbox or turns the setting on; `wex +feature done` reads
/// the same file.
enum TestCopyCleanup {
    static let file = OrcaData.folder.appendingPathComponent("test-copies-delete-unasked")

    static var unasked: Bool {
        get { FileManager.default.fileExists(atPath: file.path) }
        set {
            if newValue {
                try? FileManager.default.createDirectory(at: OrcaData.folder, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: file.path, contents: Data())
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// The copies that couldn't be deleted. The command checks each one is closed.
    static func delete(_ copies: [String]) async -> [String] {
        await Task.detached {
            let process = Process()
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["+feature", "delete-copies"] + copies
            process.environment = ProcessInfo.processInfo.environment.merging(["TMPDIR": NSTemporaryDirectory()]) { $1 }
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return copies }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let deleted = Set(String(bytes: data, encoding: .utf8)?.split(separator: "\n").map(String.init) ?? [])
            return copies.filter { !deleted.contains("deleted \($0)") }
        }.value
    }
}

extension LosttyNotifications {
    /// Asks to delete `copies`, with those the same terminal still waits on. Keep and ✕ leave them in
    /// pending-deletions.md.
    func askToDelete(
        _ copies: [String], of feature: String, pane: UUID,
        delete: @escaping @MainActor ([String]) async -> [String] = TestCopyCleanup.delete,
        always: @escaping @MainActor () -> Void = { TestCopyCleanup.unasked = true }
    ) {
        let kind = LosttyNotification.Kind.testCopies(pane: pane)
        let waiting = current(kind)?.group ?? []
        let all = waiting + copies.filter { !waiting.contains($0) }
        let done = feature.isEmpty ? "The feature is done" : "\u{201C}\(feature)\u{201D} is done"
        var note = LosttyNotification(
            kind: kind,
            title: all.count == 1 ? "Delete the test copy?" : "Delete \(all.count) test copies?",
            detail: "\(done). Its test \(all.count == 1 ? "copy" : "copies"), \(all.formatted(.list(type: .and))), "
                + "\(all.count == 1 ? "holds" : "hold") only sample data.",
            actionTitle: "Delete",
            action: { [weak self] in
                guard let self, let asked = current(kind) else { return }
                if asked.checked { always() }
                dismiss(asked.id)
                Task {
                    let left = await delete(asked.group)
                    guard !left.isEmpty else { return }
                    self.post(LosttyNotification(
                        kind: kind, style: .failure, title: "Some test copies are still there",
                        detail: "Couldn't delete \(left.formatted(.list(type: .and))). It may be open again."))
                }
            })
        note.secondaryTitle = "Keep"
        note.secondaryAction = { [weak self] in self?.dismiss(kind: kind) }
        note.checkTitle = "Do this automatically from now on"
        note.group = all
        // A muted zone still asks, as it does for an agent's approval.
        let canvas = CanvasController.shared
        note.zone = canvas?.isMuted(pane: pane) == true ? nil : canvas?.projectZone(ofPane: pane)
        post(note)
    }
}
#endif
