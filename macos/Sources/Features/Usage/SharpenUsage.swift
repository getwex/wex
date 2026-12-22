#if os(macOS)
import Foundation

/// What the prompt sharpener spent: each log entry's `usage`, one model
/// call's tokens each, as runs for the usage breakdown. Entries from
/// before it logged usage count nothing.
enum SharpenUsage {
    static func runs(since: Date, log: URL = Sharpener.folder.appendingPathComponent("log.jsonl")) -> [LosttyRun] {
        guard let data = try? Data(contentsOf: log), let text = String(bytes: data, encoding: .utf8) else { return [] }
        return runs(in: text, since: since)
    }

    static func runs(in log: String, since: Date) -> [LosttyRun] {
        let cutoff = since.timeIntervalSince1970 * 1000
        return log.split(whereSeparator: \.isNewline).compactMap { line in
            // Most lines are skips, with no usage: not worth parsing.
            guard line.contains("\"usage\""),
                  let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let time = entry["time"] as? Double, time >= cutoff,
                  let calls = entry["usage"] as? [[String: Any]] else { return nil }
            var tokens: [String: TokenCounts] = [:]
            for call in calls {
                guard let model = call["model"] as? String else { continue }
                func count(_ key: String) -> Int { (call[key] as? NSNumber)?.intValue ?? 0 }
                tokens[model, default: TokenCounts()].input += count("input")
                tokens[model, default: TokenCounts()].output += count("output")
                tokens[model, default: TokenCounts()].cacheRead += count("cacheRead")
                tokens[model, default: TokenCounts()].cacheWrite += count("cacheWrite")
            }
            guard !tokens.isEmpty else { return nil }
            return LosttyRun(at: Date(timeIntervalSince1970: time / 1000), source: .sharpen, tokens: tokens)
        }
    }
}
#endif
