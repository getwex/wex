#if os(macOS)
import Foundation

/// The sharpener keeps what the user typed (its log) and last dictated in each terminal: 30 days of both.
enum SharpenLogTrim {
    static let days = 30

    /// At launch, then once a day while Wex runs.
    @MainActor static func start() {
        // Tests run inside the app, on the real folder.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        Task.detached(priority: .background) {
            while !Task.isCancelled {
                let folder = Sharpener.folder
                trim(folder.appendingPathComponent("log.jsonl"), now: Date())
                trimDictated(in: folder.appendingPathComponent("dictated"), now: Date())
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    /// Drops the lines before the first one that is recent enough; the log is in the order it was written. In place
    /// and under the lock `+sharpen-log` takes, so a prompt logged meanwhile isn't lost.
    static func trim(_ log: URL, now: Date) {
        guard let file = try? FileHandle(forUpdating: log) else { return }
        defer { try? file.close() }
        guard flock(file.fileDescriptor, LOCK_EX) == 0, let data = try? file.readToEnd() else { return }
        let cutoff = (now.timeIntervalSince1970 - Double(days) * 24 * 3600) * 1000
        var start = data.startIndex
        var dated = false
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? data.endIndex
            let entry = try? JSONSerialization.jsonObject(with: data[start..<end]) as? [String: Any]
            if let time = entry?["time"] as? Double {
                dated = true
                if time >= cutoff { break }
            }
            start = end
        }
        // With no date anywhere, it can't tell what is old.
        guard dated, start > data.startIndex else { return }
        do {
            try file.seek(toOffset: 0)
            try file.write(contentsOf: data[start...])
            try file.truncate(atOffset: UInt64(data.endIndex - start))
        } catch {}
    }

    /// Each terminal's last dictation is a file of its own.
    static func trimDictated(in folder: URL, now: Date) {
        let cutoff = now.addingTimeInterval(-Double(days) * 24 * 3600)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])) ?? []
        for file in files where UUID(uuidString: file.lastPathComponent) != nil {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true, let date = values.contentModificationDate, date < cutoff else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
#endif
