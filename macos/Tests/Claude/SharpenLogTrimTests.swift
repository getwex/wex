#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct SharpenLogTrimTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func line(_ id: String, daysAgo: Double) -> String {
        "{\"id\":\"\(id)\",\"original\":\"é\",\"time\":\(Int((now.timeIntervalSince1970 - daysAgo * 86400) * 1000))}\n"
    }

    private func trimmed(_ text: String) throws -> String {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        try Data(text.utf8).write(to: log)
        SharpenLogTrim.trim(log, now: now)
        return try String(contentsOf: log, encoding: .utf8)
    }

    @Test func promptsOlderThan30DaysGoAndTheRestStayAsTheyWere() throws {
        let kept = line("c", daysAgo: 29) + line("d", daysAgo: 0)
        #expect(try trimmed(line("a", daysAgo: 45) + line("b", daysAgo: 31) + kept) == kept)
        #expect(try trimmed(kept) == kept)
        #expect(try trimmed(line("a", daysAgo: 31)).isEmpty)
        #expect(try trimmed("").isEmpty)
    }

    @Test func aBrokenLineBeforeAnOldOneGoesWithIt() throws {
        let kept = line("c", daysAgo: 1)
        #expect(try trimmed("not json\n" + line("a", daysAgo: 40) + kept) == kept)
    }
}
#endif
