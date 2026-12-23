#if os(macOS)
import Foundation
import Testing
@testable import Lostty

@MainActor
struct ZoneRulesTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("zone-rules-\(UUID().uuidString)")
    private let app = UUID(), wex = UUID()

    @Test func theCaptainsSavedRulesAreTheOnesShown() throws {
        let store = ZoneRules(root: root)
        let memory = root.appendingPathComponent("\(app.uuidString)/memory.md")
        try FileManager.default.createDirectory(at: memory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "- Ask first.\nWritten by hand\n".write(to: memory, atomically: true, encoding: .utf8)
        #expect(store.rules(.captain, in: app) == ["Ask first.", "Written by hand"])
        try store.set(store.rules(.captain, in: app) + ["Test it."], .captain, in: app)
        // Save rule still finds a rule the page wrote.
        let text = try String(contentsOf: memory, encoding: .utf8)
        #expect(text == "- Ask first.\n- Written by hand\n- Test it.\n")
        #expect(OrcaCaptain.adding("Test it.", to: text) == nil)
    }

    @Test func eachProfileFollowsItsOwnThenEveryonesThenTheOuterZones() throws {
        let store = ZoneRules(root: root)
        var told = 0
        store.changed = { told += 1 }
        try store.set(["App installer"], .installer, in: app)
        try store.set(["App all"], .everyone, in: app)
        try store.set(["Wex installer"], .installer, in: wex)
        try store.set(["Wex all"], .everyone, in: wex)
        #expect(told == 4)
        #expect(store.texts(in: app, parent: wex) == [
            "Installer": "- App installer\n- App all\n- Wex installer\n- Wex all",
            "Captain": "- App all\n- Wex all", "Monitor": "- App all\n- Wex all", "Feature": "- App all\n- Wex all",
        ])
        #expect(store.texts(in: wex, parent: nil)["Installer"] == "- Wex installer\n- Wex all")
        #expect(store.alsoFollows(.everyone, in: app, parent: wex).map(\.text) == ["Wex all"])
        #expect(store.texts(in: UUID(), parent: nil).isEmpty)
    }

    @Test func aRuleIsOneLineAndAnyOtherJobIsAFeature() {
        #expect(ZoneRules.tidy("  One\n two\t three ") == "One two three")
        #expect(ZoneRules.tidy(" \n") == "")
        #expect([nil, "Build", "Everyone", "Feature"].map(ZoneRules.Profile.of) == [.feature, .feature, .feature, .feature])
        #expect(ZoneRules.Profile.of("Monitor") == .monitor)
    }

    @Test func anInnerZoneTakesTheOuterZonesPreferencesUnlessItHasItsOwn() {
        var model = CanvasModel()
        model.addZone(CanvasZone(id: wex, frame: CGRect(x: 0, y: 0, width: 4000, height: 3000), sleepMinutes: 30))
        model.addZone(CanvasZone(id: app, frame: CGRect(x: 100, y: 100, width: 2000, height: 1500), parent: wex))
        #expect(model.setting(\.sleepMinutes, in: app) == 30)
        #expect(model.setting(\.startsWith, in: app) == nil)
        #expect(!model.isMuted(app) && !model.isMuted(nil))
        #expect(model.updateZone(app) { $0.sleepMinutes = 0 })
        #expect(model.setting(\.sleepMinutes, in: app) == 0)
        #expect(model.updateZone(wex) { $0.muted = true })
        #expect(model.isMuted(app) && model.isMuted(wex))
    }

    @Test func aZoneSavedBeforeThePreferencesStillLoads() throws {
        let json = #"{"id":"\#(app.uuidString)","frame":[[0,0],[10,10]],"name":"App","color":"blue","brief":""}"#
        let zone = try JSONDecoder().decode(CanvasZone.self, from: Data(json.utf8))
        #expect(zone.startsWith == nil && zone.sleepMinutes == nil && zone.muted == nil)
    }
}
#endif
