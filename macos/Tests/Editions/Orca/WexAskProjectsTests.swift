#if os(macOS)
import Foundation
import Testing
@testable import Lostty

@MainActor
struct WexAskProjectsTests {
    private func zone(_ name: String) -> WexSnapshot.Zone {
        WexSnapshot.Zone(id: UUID(), name: name, color: .blue, frame: .zero, brief: "", prefix: "")
    }

    @Test func aTypedNameFindsItsProjectEvenMisspelled() {
        let zones = [zone("Birch"), zone("Lostty"), zone("Website")]
        #expect(WexAskModel.projects("lost", in: zones).map { $0.name } == ["Lostty"])
        #expect(WexAskModel.projects("losty", in: zones).map { $0.name } == ["Lostty"])
        #expect(WexAskModel.projects("LOSTTY", in: zones).map { $0.name } == ["Lostty"])
        #expect(WexAskModel.projects("zz", in: zones).isEmpty)
    }

    @Test func namesThatStartWithTheWordComeFirst() {
        let zones = [zone("Website"), zone("wex")]
        #expect(WexAskModel.projects("we", in: zones).map { $0.name } == ["Website", "wex"])
        #expect(WexAskModel.projects("wx", in: zones).map { $0.name } == ["wex"])
    }

    @Test func allProjectsIsNotAProjectToPick() {
        #expect(WexAskModel.projects("all", in: [zone("Birch")]).isEmpty)
    }

    @Test func dictationFillsTheFieldAndAsksWhatWasSaid() {
        let ask = WexAskModel()
        ask.query = "in birch"
        ask.voiceBegan(note: nil)
        ask.voiceHeard("what is blocked")
        #expect(ask.query == "in birch what is blocked")
        #expect(ask.voice != nil)
        ask.voiceEnded(nil, note: nil)
        #expect(ask.query == "in birch")
        #expect(ask.voice == nil)
    }

    @Test func slashAndSpacePutTheProjectInThePill() {
        let ask = WexAskModel()
        let lostty = zone("Lostty")
        ask.snapshot = { WexSnapshot(zones: [lostty]) }
        ask.query = "what's blocked /losty"
        #expect(ask.scopeWord == "losty")
        ask.query += " "
        ask.typed()
        #expect(ask.scope == lostty.id)
        #expect(ask.query == "what's blocked ")
        #expect(ask.scopeWord == nil)
    }

    @Test func aPathsSlashIsNotAProject() {
        let ask = WexAskModel()
        ask.query = "what changed in src/build"
        #expect(ask.scopeWord == nil)
        ask.query = "/ber"
        #expect(ask.scopeWord == "ber")
    }
}
#endif
