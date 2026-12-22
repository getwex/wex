#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct WexZoneOrderTests {
    private func zone(_ name: String) -> WexSnapshot.Zone {
        WexSnapshot.Zone(id: UUID(), name: name, color: .blue, parent: nil, frame: .zero, folder: nil, brief: "", prefix: "", manager: nil)
    }

    @MainActor @Test func draggedZonesComeInTheirOrderAndTheRestByName() {
        let (birch, lostty, web) = (zone("Birch"), zone("Lostty"), zone("Website"))
        #expect(WexListModel.ordered([web, lostty, birch], by: []).map(\.name) == ["Birch", "Lostty", "Website"])
        #expect(WexListModel.ordered([web, lostty, birch], by: [lostty.id, birch.id]).map(\.name) == ["Lostty", "Birch", "Website"])
    }

    @MainActor @Test func aMoveReordersOnlyTheZonesBesideIt() {
        let (a, b, c, other) = (UUID(), UUID(), UUID(), UUID())
        // Birch (a) dropped below Lostty (b): index 1 among the others.
        #expect(WexListModel.moved(a, to: 1, among: [a, b, c], order: [other]) == [other, b, a, c])
        #expect(WexListModel.moved(c, to: 0, among: [a, b, c], order: [a, other, b, c]) == [other, c, a, b])
        #expect(WexListModel.moved(a, to: 9, among: [a, b], order: []) == [b, a])
    }

    @MainActor @Test func aPagesAgeIsInItsLargestWholeUnit() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(WexPages.age(since: now - 20, now: now) == "now")
        #expect(WexPages.age(since: now - 5 * 60, now: now) == "5m")
        #expect(WexPages.age(since: now - 6 * 3600 - 59, now: now) == "6h")
        #expect(WexPages.age(since: now - 2 * 86400, now: now) == "2d")
        #expect(WexPages.age(since: nil, now: now) == "")
    }
}
#endif
