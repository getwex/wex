#if os(macOS)
import Foundation

/// The sharpener's log holds what the user typed, so it keeps 30 days of it.
enum SharpenLogTrim {
    static let days = 30

    /// At launch, then once a day while Wex runs.
    @MainActor static func start() {
        Task.detached(priority: .background) {
            while !Task.isCancelled {
                trim(Sharpener.folder.appendingPathComponent("log.jsonl"), now: Date())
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
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? data.endIndex
            let entry = try? JSONSerialization.jsonObject(with: data[start..<end]) as? [String: Any]
            if let time = entry?["time"] as? Double, time >= cutoff { break }
            start = end
        }
        guard start > data.startIndex else { return }
        do {
            try file.seek(toOffset: 0)
            try file.write(contentsOf: data[start...])
            try file.truncate(atOffset: UInt64(data.endIndex - start))
        } catch {}
    }
}
#endif
