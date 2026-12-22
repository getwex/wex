#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct UsageSplitTests {
    @Test func sharpeningIsReadFromItsLogWithinTheWindow() {
        let since = Date(timeIntervalSince1970: 1_000)
        let log = """
        {"verdict":"skipped","time":2000000}
        {"verdict":"rewritten","time":2000000,"usage":[{"model":"claude-haiku-5-5","input":100,"output":20,"cacheRead":5,"cacheWrite":0},{"model":"claude-sonnet-5-5","input":300,"output":90,"cacheRead":0,"cacheWrite":7}]}
        {"verdict":"clean","time":500000,"usage":[{"model":"claude-haiku-5-5","input":100,"output":20,"cacheRead":0,"cacheWrite":0}]}
        """
        let runs = SharpenUsage.runs(in: log, since: since)
        #expect(runs == [LosttyRun(at: Date(timeIntervalSince1970: 2_000), source: .sharpen, tokens: [
            "claude-haiku-5-5": TokenCounts(input: 100, output: 20, cacheWrite: 0, cacheRead: 5),
            "claude-sonnet-5-5": TokenCounts(input: 300, output: 90, cacheWrite: 7, cacheRead: 0),
        ])])
    }

    @Test func theAgentsComeFirstThenWexsCallsInAFixedOrderWithoutEmptyOnes() {
        let split = UsageBreakdown(claudeCode: 38, lostty: 3, losttyBySource: [.wexAsk: 0.4, .sharpen: 2, .recapTitle: 0.6])
        #expect(UsageSplit.parts(split).map(\.name) == ["Agents working", "Sharpening", "Terminal names", "Questions"])
        #expect(UsageSplit.percent(0.4) == "<1%")
        #expect(UsageSplit.percent(38.4) == "38%")
    }

    @Test func installCardsAreSeparateFromTaskLines() {
        let split = UsageBreakdown(claudeCode: 0, lostty: 3, losttyBySource: [.taskSummary: 1, .installCards: 2])
        #expect(UsageSplit.parts(split).map(\.name) == ["Task lines", "Install cards"])
    }
}
#endif
