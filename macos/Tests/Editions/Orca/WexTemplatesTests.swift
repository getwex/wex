#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct WexTemplatesTests {
    let alpha = UUID(), beta = UUID()
    let a1 = UUID(), a2 = UUID(), b1 = UUID(), loose = UUID()

    /// Zone Beta left of zone Alpha, their cards scattered; one card in no zone.
    private func canvas() -> CanvasModel {
        var model = CanvasModel()
        model.addZones([
            CanvasZone(id: alpha, frame: CGRect(x: 5000, y: 1000, width: 2000, height: 1500), name: "Alpha"),
            CanvasZone(id: beta, frame: CGRect(x: 1000, y: 1000, width: 1500, height: 1500), name: "Beta"),
        ])
        model.add(a2, frame: CGRect(x: 5100, y: 1800, width: 720, height: 500))
        model.add(a1, frame: CGRect(x: 5900, y: 1100, width: 720, height: 500))
        model.add(b1, frame: CGRect(x: 1200, y: 1300, width: 600, height: 400))
        model.add(loose, frame: CGRect(x: 9000, y: 9000, width: 400, height: 300))
        return model
    }

    private func applied(_ snapshot: CanvasZoneSnapshot, to model: CanvasModel) -> CanvasModel {
        var after = model
        after.restore(snapshot)
        return after
    }

    @Test func rowsPutAZonePerRowByNameWithItsTerminalsLeftToRightInReadingOrder() throws {
        let model = canvas()
        let after = applied(try #require(WexArrangement.arrange(model, .rows)), to: model)
        let alphaFrame = try #require(after.zone(alpha)?.frame)
        let betaFrame = try #require(after.zone(beta)?.frame)
        // Alpha first by name, Beta below it.
        #expect(alphaFrame.maxY + WexArrangement.zoneGap == betaFrame.minY)
        #expect(alphaFrame.minX == betaFrame.minX)
        // a1 sits higher now, so it comes first, then a2 to its right.
        let first = try #require(after.card(a1)?.frame), second = try #require(after.card(a2)?.frame)
        #expect(first.maxX + WexArrangement.cardGap == second.minX)
        #expect(first.minY == second.minY)
        // Every card stays in its zone; the loose one stays in none.
        for (card, zone) in [(a1, alpha), (a2, alpha), (b1, beta)] {
            #expect(after.zone(for: try #require(after.card(card)?.frame)) == zone)
        }
        #expect(after.zone(for: try #require(after.card(loose)?.frame)) == nil)
        // Sizes don't change.
        #expect(after.card(b1)?.frame.size == CGSize(width: 600, height: 400))
    }

    @Test func columnsPutZonesSideBySideWithTerminalsTopToBottom() throws {
        let model = canvas()
        let after = applied(try #require(WexArrangement.arrange(model, .columns)), to: model)
        let alphaFrame = try #require(after.zone(alpha)?.frame), betaFrame = try #require(after.zone(beta)?.frame)
        #expect(alphaFrame.maxX + WexArrangement.zoneGap == betaFrame.minX)
        let first = try #require(after.card(a1)?.frame), second = try #require(after.card(a2)?.frame)
        #expect(first.maxY + WexArrangement.cardGap == second.minY)
    }

    @Test func gridKeepsEveryCardInItsZoneAndNoZonesOverlap() throws {
        let model = canvas()
        let after = applied(try #require(WexArrangement.arrange(model, .grid)), to: model)
        let alphaFrame = try #require(after.zone(alpha)?.frame), betaFrame = try #require(after.zone(beta)?.frame)
        #expect(!alphaFrame.intersects(betaFrame))
        #expect(after.zone(for: try #require(after.card(b1)?.frame)) == beta)
    }

    @Test func thisZoneMovesOnlyItsOwnCardsAndRefusesToCoverANeighbour() throws {
        let model = canvas()
        let snapshot = try #require(WexArrangement.arrange(model, .rows, scope: beta))
        #expect(Set(snapshot.frames.keys) == [b1])
        #expect(applied(snapshot, to: model).zone(alpha)?.frame == model.zone(alpha)?.frame)
        // Beta grown as a row of wide cards would reach into Alpha: refused.
        var crowded = model
        for _ in 0..<3 { crowded.add(UUID(), frame: CGRect(x: 1100, y: 1300, width: 1300, height: 300)) }
        #expect(WexArrangement.arrange(crowded, .rows, scope: beta) == nil)
    }
}
#endif
