#if os(macOS)
import AppKit
import Testing
@testable import Lostty

@MainActor
struct CanvasFloatsTests {
    /// A pane under the + button doesn't take its clicks (isUncoveredByCards).
    @Test func theAddButtonFloatsOverTheCards() {
        let surface = CanvasSurfaceView()
        surface.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        surface.needsLayout = true
        surface.layoutSubtreeIfNeeded()
        // The button's middle: 20 points in from the bottom right, 44 across.
        #expect(surface.floats(at: NSPoint(x: 758, y: 42)))
        #expect(!surface.floats(at: NSPoint(x: 400, y: 300)))
    }
}

struct CardFocusTests {
    @Test func onlyTheActiveCardsFocusedPaneHasFocus() {
        #expect(CardController.paneIsFocused(windowIsKey: true, cardIsFocused: true, paletteShowing: false, isFocusedPane: true))
        #expect(!CardController.paneIsFocused(windowIsKey: true, cardIsFocused: false, paletteShowing: false, isFocusedPane: true))
        #expect(!CardController.paneIsFocused(windowIsKey: false, cardIsFocused: true, paletteShowing: false, isFocusedPane: true))
        #expect(!CardController.paneIsFocused(windowIsKey: true, cardIsFocused: true, paletteShowing: true, isFocusedPane: true))
        #expect(!CardController.paneIsFocused(windowIsKey: true, cardIsFocused: true, paletteShowing: false, isFocusedPane: false))
    }

    @Test func closedCardsAreKeptForUndoButNotForever() {
        #expect(CanvasController.retiredLimit == 10)
    }
}

@MainActor
struct EditionItemTests {
    private final class Item: NSView, CanvasStacked {
        var stackIndex = 0
        var isSelectedCard = false
        func updateRing() {}
    }

    /// Reopening a session adds its cards again: the card there before goes,
    /// or it stays on the canvas where nothing can move or close it.
    @Test func aCardAddedAgainReplacesItsOldView() throws {
        let ghostty = try #require((NSApp.delegate as? AppDelegate)?.ghostty)
        let canvas = CanvasController(ghostty)
        let id = UUID(), frame = CGRect(x: 50_000, y: 50_000, width: 760, height: 560)
        let first = Item(), second = Item()
        canvas.addEditionItem(first, id: id, frame: frame)
        canvas.addEditionItem(second, id: id, frame: frame)
        #expect(first.superview == nil)
        #expect(second.superview != nil)
        canvas.removeEditionItem(id)
        #expect(second.superview == nil)
        #expect(canvas.model.card(id) == nil)
    }
}

@MainActor
struct CanvasScrollTests {
    @Test func twoFingersPanDiagonallyNotJustAlongOneAxis() {
        #expect(!CanvasScrollView().usesPredominantAxisScrolling)
    }
}

@MainActor
struct CardResizeCursorTests {
    @Test func cornersShowAResizeCursorNotACrosshair() {
        guard #available(macOS 15, *) else { return }
        for corner: CanvasModel.Edges in [[.left, .top], [.right, .top], [.left, .bottom], [.right, .bottom]] {
            #expect(CardEdgeHandle.cursor(for: corner) != .crosshair)
        }
    }
}

@MainActor
struct CanvasMenuTests {
    private func windowMenu() -> (NSMenu, NSMenuItem) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Minimize", action: nil, keyEquivalent: "m")
        let anchor = menu.addItem(withTitle: "Bring All to Front", action: nil, keyEquivalent: "")
        return (menu, anchor)
    }

    @Test func stableHasNoCanvasItems() {
        let (menu, anchor) = windowMenu()
        CanvasMenu.install(before: anchor, channel: .stable)
        #expect(menu.items.map(\.title) == ["Minimize", "Bring All to Front"])
    }

    @Test func theBetaOpensTheCanvasWithControlCommandK() throws {
        let (menu, anchor) = windowMenu()
        CanvasMenu.install(before: anchor, channel: .beta)
        let item = try #require(menu.items.first { $0.title == "Canvas" })
        #expect(item.keyEquivalent == "k")
        #expect(item.keyEquivalentModifierMask == [.control, .command])
        #expect(menu.items.last === anchor)
        #expect(menu.items[menu.items.count - 2].isSeparatorItem)
    }

    @Test func windowsMoveToTheCanvasButCardsStayOnIt() throws {
        let (menu, anchor) = windowMenu()
        CanvasMenu.install(before: anchor, channel: .beta)
        let titles = menu.items.map(\.title)
        #expect(titles.contains("Move to Canvas"))
        #expect(!titles.contains("Move to Window"))
    }

    @Test func theCanvasShortcutsStayClearOfTheTerminals() throws {
        let (menu, anchor) = windowMenu()
        CanvasMenu.install(before: anchor, channel: .beta)
        func item(_ title: String) throws -> NSMenuItem { try #require(menu.items.flatMap { [$0] + ($0.submenu?.items ?? []) }.first { $0.title == title }) }
        #expect(try item("Jump to What Needs You").keyEquivalent == "j")
        #expect(try item("Jump to What Needs You").keyEquivalentModifierMask == [.control, .command])
        #expect(try item("Zoom to Fit").keyEquivalent == "0")
        #expect(try item("Zoom Card to 100%").keyEquivalent == "1")
        let left = try item("Select Card Left")
        #expect(left.keyEquivalentModifierMask == [.control, .option, .command])
        #expect(left.keyEquivalent == String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)))
    }
}

struct CanvasRestoreTests {
    @Test func theCanvasNeverOverwritesTheQuickTerminalsState() {
        #expect(CanvasRestorableState.selfKey != QuickTerminalRestorableState.selfKey)
        #expect(CanvasRestorableState.versionKey != QuickTerminalRestorableState.versionKey)
        #expect(CanvasRestorableState.version == 1)
    }
}
#endif
