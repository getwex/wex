#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct NewTerminalRequestsTests {
    @Test func theLaunchersNameIsTemporary() throws {
        let pane = try #require(UUID(uuidString: "5CF44536-1111-2222-3333-444455556666"))
        #expect(NewTerminalRequests.isTemporaryName("lostty-5cf44536-20285", of: pane))
        #expect(!NewTerminalRequests.isTemporaryName("lostty-4", of: pane))
        #expect(!NewTerminalRequests.isTemporaryName("lostty", of: pane))
        // Another pane's temporary name isn't this one's.
        #expect(!NewTerminalRequests.isTemporaryName("lostty-2023e142-22418", of: pane))
    }

    @Test func aRequestIsForTheWexThatShowsTheAsker() {
        let owners: [String: Int32] = ["ASKER-HERE": 100, "ASKER-THERE": 200, "ASKER-GONE": 300]
        let alive: (Int32) -> Bool = { $0 != 300 }
        #expect(NewTerminalRequests.isMine(from: "ASKER-HERE", owners: owners, me: 100, alive: alive))
        // A test copy on the same tmux server leaves another Wex's terminal's request alone.
        #expect(!NewTerminalRequests.isMine(from: "ASKER-THERE", owners: owners, me: 100, alive: alive))
        #expect(NewTerminalRequests.isMine(from: "ASKER-GONE", owners: owners, me: 100, alive: alive))
        #expect(NewTerminalRequests.isMine(from: "UNKNOWN", owners: owners, me: 100, alive: alive))
    }

    @Test func theAnswerSaysWhyItsACard() {
        #expect(NewTerminalRequests.place(asked: true, branch: false, foundAsker: true, joined: true) == "tab")
        #expect(NewTerminalRequests.place(asked: true, branch: true, foundAsker: true, joined: false) == "branch")
        #expect(NewTerminalRequests.place(asked: true, branch: false, foundAsker: false, joined: false) == "unknown")
        #expect(NewTerminalRequests.place(asked: true, branch: false, foundAsker: true, joined: false, elsewhere: true) == "zone")
        #expect(NewTerminalRequests.place(asked: true, branch: true, foundAsker: true, joined: false, elsewhere: true) == "zone")
        #expect(NewTerminalRequests.place(asked: true, branch: false, foundAsker: true, joined: false) == "card")
        #expect(NewTerminalRequests.place(asked: false, branch: false, foundAsker: false, joined: false) == nil)
    }
}
#endif
