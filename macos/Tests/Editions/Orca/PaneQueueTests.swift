#if os(macOS)
import Foundation
import LosttyRemote
import Testing
@testable import Lostty

@MainActor
struct PaneQueueTests {
    private let card = """
    ● Queue

      TASK                  FROM              STATE
      Queue button          you               ▸ now
      1 Newest page first   you, via artifact  ◦ next
      Now row redesign      you               ! pick A, B or C?
      Sleeping cover        you               ✓ installed

      Next: the button, then newest page first.
    """

    @Test func aClaudeConversationIsCopiedNeverTypedInto() {
        let args = QueueAsk.forkArguments(conversation: "abc", model: "claude-opus-5-5")
        #expect(args.starts(with: ["-p", "--resume", "abc", "--fork-session", "--no-session-persistence"]))
        #expect(args.contains("dontAsk") && args.contains("claude-opus-5-5"))
        #expect(args.contains(where: { $0.contains("disableAllHooks") }))
        #expect(!QueueAsk.forkArguments(conversation: "abc", model: nil).contains("--model"))
    }

    @Test func theCardsJSONIsFoundInTheAnswer() {
        #expect(QueueAsk.json(in: "```json\n{\"title\":\"Queue\"}\n```") == "{\"title\":\"Queue\"}")
        #expect(QueueAsk.json(in: "no card here") == nil)
        #expect(QueueAsk.json(in: "{not json}") == nil)
    }

    @Test func onlyTheCopysOwnTokensCount() {
        let out = #"{"type":"result","usage":{"input_tokens":2,"output_tokens":376,"cache_read_input_tokens":132088,"cache_creation_input_tokens":9010},"modelUsage":{"x":{"inputTokens":999999}}}"#
        #expect(QueueAsk.ownTokens(out) == TokenCounts(input: 2, output: 376, cacheWrite: 9010, cacheRead: 132088))
    }

    @Test func aCardsRowsSplitAsTheTurnViewSplitsThem() {
        let rows = PaneQueue.rows(card)
        #expect(rows.map(\.first) == ["Queue button", "1 Newest page first", "Now row redesign", "Sleeping cover"])
        #expect(rows.map(\.mark) == ["▸", "◦", "!", "✓"])
        #expect(rows[2].note == " pick A, B or C?")
    }

    @Test func theCardThatComesBackIsKeptAndTheAskingEnds() {
        let queue = PaneQueue()
        let pane = UUID()
        queue.received(card, from: pane, at: Date(timeIntervalSince1970: 100))
        #expect(queue.cards[pane]?.text == card)
        #expect(!queue.asking.contains(pane))
        #expect(queue.needsYou(pane))
        queue.received("● Queue\n\n  TASK  FROM  STATE\n  A  you  ▸ now", from: pane)
        #expect(!queue.needsYou(pane))
    }

    @Test func theAgeReadsInMinutesThenHours() {
        let at = Date(timeIntervalSince1970: 0)
        #expect(PaneQueue.age(at, now: at.addingTimeInterval(20)) == "just now")
        #expect(PaneQueue.age(at, now: at.addingTimeInterval(12 * 60)) == "12m ago")
        #expect(PaneQueue.age(at, now: at.addingTimeInterval(130 * 60)) == "2h ago")
    }

    @Test func theColoredCardKeepsEveryCharacter() {
        #expect(String(QueueCardText.colored(card).characters) == card)
    }
}
#endif
