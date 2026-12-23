#if os(macOS)
import Foundation
import Testing
@testable import Lostty

@MainActor
struct OrcaCaptainTests {
    @Test func attachmentsAreExclusive() throws {
        let json = #"{"id":"check","decision":{"kind":"close","rows":[{"terminal":"Review","detail":"Knows the layout"}]}}"#
        let part = try #require(OrcaCaptain.decode(json))
        #expect(part.decision?.rows.first?.terminal == "Review")
        #expect(OrcaCaptain.decode(#"{"id":"a","promise":"Wait","rule":"Save"}"#) == nil)
        #expect(OrcaCaptain.decode(#"{"id":"a","decision":{"kind":"close","rows":[]}}"#) == nil)
    }

    @Test func aReportCannotApproveOrClose() {
        #expect(OrcaCaptain.decode(#"{"id":"a","rule":"anything","result":"Approved"}"#) == nil)
        #expect(OrcaCaptain.decode(#"{"id":"a","decision":{"kind":"delete","rows":[]}}"#) == nil)
        #expect(OrcaCaptain.decode(#"{"id":"a","rule":"one\ntwo"}"#) == nil)
        #expect(OrcaCaptain.decode(#"{"id":"a","rule":"x","ready":true}"#) == nil)
        #expect(OrcaCaptain.decode(#"{"id":"a","receipt":[]}"#) == nil)
        #expect(OrcaCaptain.decode(#"{"id":"a","sources":[""]}"#) == nil)
        #expect(OrcaCaptain.decode(#"{"id":"a"}"#) == nil)
    }

    @Test func promiseCanFinishAndKeepItsIdentity() throws {
        let before = try #require(OrcaCaptain.decode(#"{"id":"scroll","promise":"Waiting"}"#))
        let after = try #require(OrcaCaptain.decode(#"{"id":"scroll","promise":"Installed","ready":true}"#))
        #expect(before.id == after.id)
        #expect(before.result == nil)
        #expect(after.result == "Installed")
    }

    @Test func approvalContainsOnlyTheSelectedSteps() throws {
        let rows = [
            CaptainAttachment.Decision.Row(terminal: "Scroll", detail: "Benchmark"),
            CaptainAttachment.Decision.Row(terminal: "Installer", detail: "Install on phone")
        ]
        let line = try #require(OrcaCaptain.approvalLine(rows, selected: [1]))
        #expect(line.contains("Installer") && line.contains("Install on phone"))
        #expect(!line.contains("Benchmark"))
        #expect(!line.contains("\n"))
        #expect(OrcaCaptain.approvalLine(rows, selected: []) == nil)
        #expect(OrcaCaptain.approvalLine(rows, selected: [-1, 1]) == nil)
    }

    @Test func onlyAnIdleFinishedUnblockedSinglePaneCanClose() {
        #expect(OrcaCaptain.closeAllowed(wait: .finished, working: false, blocked: false, single: true))
        for wait: PaneWait? in [nil, .permission, .question, .failed] {
            #expect(!OrcaCaptain.closeAllowed(wait: wait, working: false, blocked: false, single: true))
        }
        #expect(!OrcaCaptain.closeAllowed(wait: .finished, working: true, blocked: false, single: true))
        #expect(!OrcaCaptain.closeAllowed(wait: .finished, working: false, blocked: true, single: true))
        #expect(!OrcaCaptain.closeAllowed(wait: .finished, working: false, blocked: false, single: false))
    }

    @Test func aSleepingTerminalCanCloseUnlessItAskedSomething() {
        #expect(OrcaCaptain.closeAllowed(wait: nil, asleep: true, working: false, blocked: false, single: true))
        #expect(!OrcaCaptain.closeAllowed(wait: .question, asleep: true, working: false, blocked: false, single: true))
        #expect(!OrcaCaptain.closeAllowed(wait: nil, asleep: true, working: false, blocked: true, single: true))
    }

    @Test func aCaptainCoversInnerZonesWithNoCaptain() {
        let top = UUID(), inner = UUID(), deep = UUID(), other = UUID()
        let parents = [inner: top, deep: inner]
        #expect(OrcaCaptain.covered(top, parents: parents, captained: [top]) == [top, inner, deep])
        #expect(OrcaCaptain.covered(top, parents: parents, captained: [top, inner]) == [top])
        #expect(OrcaCaptain.covered(top, parents: parents, captained: [top, deep]) == [top, inner])
        #expect(OrcaCaptain.covered(inner, parents: parents, captained: [top, inner]) == [inner, deep])
        #expect(OrcaCaptain.covered(top, parents: [other: inner, inner: other], captained: [top]) == [top])
    }

    @Test func sameReplyInAnotherTurnDoesNotMoveAnAttachment() {
        let items = [
            OrcaAgentItem(id: 0, kind: .you("Check scrolling")),
            OrcaAgentItem(id: 1, kind: .reply("Finished")),
            OrcaAgentItem(id: 2, kind: .step("Read the report")),
            OrcaAgentItem(id: 3, kind: .you("Check titles")),
            OrcaAgentItem(id: 4, kind: .reply("Finished"))
        ]
        #expect(OrcaCaptain.anchor(in: items, at: 2) == nil)
        #expect(OrcaCaptain.anchor(in: items, at: 1) != OrcaCaptain.anchor(in: items, at: 4))
        #expect(OrcaCaptain.anchor(in: items, at: 4) == OrcaCaptain.anchor(in: Array(items.suffix(2)), at: 1))
    }

    @Test func captainKeepsItsJobName() {
        #expect(OrcaRowTitles.shown("Captain") == "Captain")
    }

    @Test func aReceiptFollowsItsLeadsTurn() {
        func next(_ state: String, asks: Bool = false, end: ClaudeRuntime.TurnEnding? = nil, carriesOn: Bool = false) -> String {
            OrcaCaptain.followed(state, asks: asks, end: end, carriesOn: carriesOn)
        }
        #expect(next("started") == "started")
        #expect(next("started", asks: true) == "needs you")
        #expect(next("needs you") == "started")
        #expect(next("started", end: .finished) == "replied")
        #expect(next("needs you", end: .finished) == "replied")
        #expect(next("started", end: .failed) == "failed")
        #expect(next("started", end: .stopped) == "stopped")
        #expect(next("started", end: .finished, carriesOn: true) == "started")
        for state in ["queued", "delivered", "replied", "failed", "none", "Target changed. Not sent."] {
            #expect(next(state, asks: true) == state)
            #expect(next(state, end: .finished) == state)
        }
    }

    @Test func onlyWhatWentThroughGetsATick() {
        #expect(OrcaCaptain.succeeded("Approval sent"))
        #expect(OrcaCaptain.succeeded("Closed: Review"))
        #expect(!OrcaCaptain.succeeded("A terminal changed. Nothing approved."))
        #expect(!OrcaCaptain.succeeded("Kept open. Check the terminal."))
        #expect(!OrcaCaptain.succeeded("Waiting to send"))
    }

    @Test func aRuleIsSavedOnce() {
        #expect(OrcaCaptain.adding("Ask first.", to: "") == "- Ask first.\n")
        #expect(OrcaCaptain.adding("Ask first.", to: "- Test it.") == "- Test it.\n- Ask first.\n")
        #expect(OrcaCaptain.adding("Ask first.", to: "- Test it.\n- Ask first.\n") == nil)
        #expect(OrcaCaptain.succeeded("Already saved to this zone"))
    }

    @Test func aNameIsAButtonOnlyAsAWholeWord() {
        typealias Words = OrcaCaptainWords
        #expect(Words.pieces("prompts being sharpened", terminals: ["sharpen"]) == [.words("prompts being sharpened")])
        #expect(Words.pieces("resharpen, then sharpen.", terminals: ["sharpen"])
            == [.words("resharpen, then "), .chip("sharpen"), .words(".")])
        #expect(Words.pieces("\"side menu\" waits", terminals: ["side menu"]) == [.chip("side menu"), .words(" waits")])
        #expect(Words.pieces("**side menu** and `side menu` wait", terminals: ["side menu"])
            == [.chip("side menu"), .words(" and "), .chip("side menu"), .words(" wait")])
        #expect(Words.pieces("**No names** here", terminals: ["side menu"]) == [.words("**No names** here")])
    }
}
#endif
