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

    @Test func jobAndExactTarget() {
        #expect(OrcaRowTitles.shown("Captain") == "Captain")
        let id = UUID(), other = UUID()
        #expect(OrcaCaptain.sameTarget(id, current: id))
        #expect(!OrcaCaptain.sameTarget(id, current: other))
        #expect(!OrcaCaptain.sameTarget(nil, current: nil))
        #expect(!OrcaCaptain.sameTarget(id, current: nil))
    }
}
#endif
