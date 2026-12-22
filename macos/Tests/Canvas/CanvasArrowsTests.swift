#if os(macOS)
import CoreGraphics
import Foundation
import Testing
@testable import Lostty

struct CanvasArrowsTests {
    let shown = CGRect(x: 1000, y: 1000, width: 800, height: 600)
    let size = CGSize(width: 800, height: 600)

    func target(_ x: CGFloat, _ y: CGFloat) -> CanvasArrows.Target {
        CanvasArrows.Target(pane: UUID(), frame: CGRect(x: x - 100, y: y - 50, width: 200, height: 100), name: "Ada", title: "Fix login")
    }

    @Test func aCardWhoseArrowWentAsItCameIntoViewWasReached() throws {
        let far = target(3000, 1300), gone = target(3000, 1500)
        let before = CanvasArrows.markers([far, gone], shown: shown, zoom: 1, size: size)
        var moved = far
        moved.frame.origin.x = 1300
        // `far` came into view; `gone` stopped waiting, so it wasn't reached.
        #expect(CanvasArrows.reached(before: before, after: [], targets: [moved], shown: shown) == [far.pane])
    }

    @Test func aCardOnScreenGetsNoArrow() {
        #expect(CanvasArrows.markers([target(1400, 1300)], shown: shown, zoom: 1, size: size).isEmpty)
    }

    @Test func aCardOffToTheRightGetsATabFlushOnTheRightEdgePointingRight() throws {
        let marker = try #require(CanvasArrows.markers([target(3000, 1300)], shown: shown, zoom: 1, size: size).first)
        #expect(marker.dock == .right)
        #expect(marker.frame.maxX == 800)
        #expect(abs(marker.frame.midY - 300) < 0.001)
        #expect(marker.name == "Ada")
        #expect(marker.title == "Fix login")
    }

    @Test func aTabDocksToTheEdgeItsDirectionCrossesOrToTheCornerNearIt() throws {
        let above = try #require(CanvasArrows.markers([target(1400, 0)], shown: shown, zoom: 1, size: size).first)
        #expect(above.dock == .top && above.frame.minY == 0)
        let corner = try #require(CanvasArrows.markers([target(-2000, -2000)], shown: shown, zoom: 1, size: size).first)
        #expect(corner.dock == .topLeft && corner.frame.origin == .zero)
        let below = try #require(CanvasArrows.markers([target(1400, 4000)], shown: shown, zoom: 1, size: size).first)
        #expect(below.dock == .bottom && below.frame.maxY == 600)
    }

    @Test func aTabPushedOutOfACornerLooksLikeItsEdgesAndKeepsTheCornersArrow() throws {
        let markers = CanvasArrows.markers([target(-2000, -2000), target(-2100, -2000)], shown: shown, zoom: 1, size: size)
        #expect(markers.map(\.arrow) == [.topLeft, .topLeft])
        #expect(markers.map(\.dock) == [.topLeft, .top])
        #expect(markers[1].frame.minY == 0 && markers[1].frame.minX > markers[0].frame.maxX)
    }

    @Test func aTabIsAsWideAsItsWordsUpToItsLimit() {
        #expect(CanvasArrows.width(name: "Ada", title: nil) < CanvasArrows.width(name: "Ada", title: "Fix login"))
        #expect(CanvasArrows.width(name: "Ada", title: String(repeating: "long ", count: 40)) == CanvasArrows.maxWidth)
    }

    @Test func onlyARoyalGetsATabAndItCountsItsWaitingHelpers() {
        let royal = UUID(), helper = UUID(), helper2 = UUID(), other = UUID(), orphan = UUID(), gone = UUID()
        let parents = [helper.uuidString: royal.uuidString, helper2.uuidString: royal.uuidString,
                       orphan.uuidString: gone.uuidString]
        let open: Set = [royal, helper, helper2, other, orphan]
        // The royal's tab shows though only its helpers wait, at the first helper's place in line.
        let tabs = CanvasArrows.royals([helper, other, helper2, orphan], parents: parents, open: open)
        #expect(tabs.map(\.royal) == [royal, other, orphan])
        #expect(tabs.map(\.helpers) == [2, 0, 0])
        #expect(CanvasArrows.royals([royal, helper], parents: parents, open: open).map(\.helpers) == [1])
    }

    @Test func aHelperCountWidensTheTab() {
        #expect(CanvasArrows.width(name: "Ada", title: "Fix login", helpers: 2) > CanvasArrows.width(name: "Ada", title: "Fix login"))
    }

    @Test func zoomScalesWhereTheCardIsFromTheMiddle() throws {
        // At 50% the view shows twice as much: a card just off the right at
        // 100% is on screen.
        let wide = CGRect(x: 1000, y: 1000, width: 1600, height: 1200)
        #expect(CanvasArrows.markers([target(2000, 1300)], shown: wide, zoom: 0.5, size: size).isEmpty)
    }

    @Test func eachTerminalHasItsOwnTabAndOverlappingTabsLineUpAlongTheEdge() throws {
        let first = target(3000, 1300), second = target(3200, 1310), other = target(1400, 4000)
        let markers = CanvasArrows.markers([first, second, other], shown: shown, zoom: 1, size: size)
        #expect(markers.map(\.panes) == [[first.pane], [second.pane], [other.pane]])
        #expect(markers[1].dock == .right && markers[1].frame.maxX == 800)
        #expect(!markers[1].frame.intersects(markers[0].frame))
        let between = max(markers[1].frame.minY - markers[0].frame.maxY, markers[0].frame.minY - markers[1].frame.maxY)
        #expect(abs(between - CanvasArrows.gap) < 0.001)
    }
}
#endif
