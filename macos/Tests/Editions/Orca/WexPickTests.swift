#if os(macOS)
import AppKit
import Testing
@testable import Lostty

@MainActor
struct WexPickTests {
    private func click(_ count: Int = 1, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
        NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                           context: nil, eventNumber: 0, clickCount: count, pressure: 0)
    }

    @Test func aRangeRunsEitherWayAndNeedsBothRowsShown() {
        let rows = (0..<5).map { _ in UUID() }
        #expect(Array(WexListModel.range(from: rows[1], to: rows[3], in: rows)) == Array(rows[1...3]))
        #expect(Array(WexListModel.range(from: rows[3], to: rows[1], in: rows)) == Array(rows[1...3]))
        #expect(WexListModel.range(from: rows[2], to: rows[2], in: rows).count == 1)
        #expect(WexListModel.range(from: UUID(), to: rows[1], in: rows).isEmpty)
    }

    @Test func aClickPicksOneTerminalAndTheMenuActsOnTheRowUnderIt() {
        let list = WexListModel(model: WexMenuModel(canvas: nil))
        let (a, b) = (UUID(), UUID())
        list.click(pane: a, event: click())
        #expect(list.picked == [a])
        list.click(pane: b, event: click())
        #expect(list.picked == [b])
        #expect(list.selection == .pane(b))
        #expect(list.targets(of: a) == [a])
        // Neither row is listed, so a ⇧-click has no range to pick: it picks its own row.
        list.click(pane: a, event: click(1, .shift))
        #expect(list.picked == [a])
        list.activate(zone: UUID())
        #expect(list.picked.isEmpty)
    }

    @Test func statusRowsPutTheLongestWaitFirst() {
        let pane = { (status: WexTheme.Status, since: Date?) in
            WexSnapshot.Pane(id: UUID(), card: UUID(), index: 0, name: "", status: status, isShell: false, waitingSince: since)
        }
        let (late, early, idle) = (pane(.waiting, Date(timeIntervalSince1970: 9)), pane(.waiting, Date(timeIntervalSince1970: 1)), pane(.idle, nil))
        var snapshot = WexSnapshot()
        snapshot.cards = [WexSnapshot.Card(id: UUID(), frame: .zero, panes: [late, idle, early])]
        #expect(snapshot.panes(with: .waiting).map(\.id) == [early.id, late.id])
        #expect(snapshot.panes(with: .idle).map(\.id) == [idle.id])
    }
}
#endif
