#if os(macOS)
import Foundation
import Testing
@testable import Lostty

@MainActor
struct ExtensionSidebarModelTests {
    /// A sidebar whose Branches model reads a scripted world.
    private func makeModel(channel: LosttyChannel = .beta) throws -> (ExtensionSidebarModel, BranchesModel) {
        let branches = BranchesModel(env: try FakeBranchesWorld().environment())
        return (ExtensionSidebarModel(branches: branches, channel: channel, skinsPaused: false, branchesHidden: false), branches)
    }

    @Test func branchesIsInTheBetaOnly() {
        #expect(LosttyExtension.available(in: .beta, skinsPaused: false, branchesHidden: false) == [.branches, .skins])
        #expect(LosttyExtension.available(in: .stable, skinsPaused: false) == [.skins])
        #expect(LosttyExtension.available(in: .beta, skinsPaused: true, branchesHidden: false) == [.branches])
        #expect(LosttyExtension.available(in: .beta, skinsPaused: true).isEmpty)
    }

    @Test func stableNeverOpensBranches() throws {
        let (model, branches) = try makeModel(channel: .stable)
        #expect(model.available == [.skins])
        model.select(.branches)
        #expect(model.active == nil)
        #expect(branches.isOpen == false)
        model.select(.skins)
        #expect(model.active == .skins)
    }

    @Test func aWindowShowsNotificationsButACanvasCardLeavesThemToTheCanvas() {
        #expect(ExtensionSidebarModel(channel: .beta).showsNotifications)
        #expect(ExtensionSidebarModel(channel: .beta, notifications: false).showsNotifications == false)
    }

    @Test func startsWithNothingOpen() throws {
        let (model, _) = try makeModel()
        #expect(model.active == nil)
        #expect(model.focusedSurfaceID == nil)
    }

    @Test func theBarShowsUsageUntilTheAppsButton() throws {
        let (model, _) = try makeModel()
        #expect(model.showsApps == false)
        model.toggleApps()
        #expect(model.showsApps)
        model.toggleApps()
        #expect(model.showsApps == false)
    }

    @Test func hidingTheAppsLeavesAnOpenAppOpen() throws {
        let (model, _) = try makeModel()
        model.toggleApps()
        model.select(.skins)
        model.toggleApps()
        #expect(model.active == .skins)
        #expect(model.showsApps == false)
    }

    @Test func clickingAnIconOpensItAndClickingAgainCloses() throws {
        let (model, _) = try makeModel()
        model.select(.skins)
        #expect(model.active == .skins)
        model.select(.skins)
        #expect(model.active == nil)
    }

    @Test func clickingAnotherIconSwitchesToIt() throws {
        let (model, _) = try makeModel()
        model.select(.branches)
        model.select(.skins)
        #expect(model.active == .skins)
    }

    @Test func closeLeavesAnyOpenApp() throws {
        let (model, _) = try makeModel()
        model.select(.branches)
        model.close()
        #expect(model.active == nil)
    }

    @Test func rowOrderIsBranchesThenSkins() {
        #expect(LosttyExtension.allCases == [.branches, .skins])
        #expect(LosttyExtension.branches.title == "Branches")
        #expect(LosttyExtension.skins.title == "Skins")
    }

    @Test func branchesCoversTheWindowAndSkinsTheTerminal() {
        #expect(LosttyExtension.branches.presentation == .window)
        #expect(LosttyExtension.skins.presentation == .overlay)
    }

    @Test func tracksTheFocusedPane() throws {
        let (model, _) = try makeModel()
        let pane = UUID()
        model.focusedSurfaceID = pane
        #expect(model.focusedSurfaceID == pane)
    }

    @Test func openingBranchesOpensItsModelAndLeavingClosesIt() throws {
        let (model, branches) = try makeModel()
        model.select(.branches)
        #expect(branches.isOpen)
        model.select(.skins)
        #expect(branches.isOpen == false)
    }

    @Test func closingAnAppHandsFocusBackToThePane() throws {
        let (model, _) = try makeModel()
        var focused = 0
        model.focusTerminal = { focused += 1 }
        model.select(.branches)
        #expect(focused == 0)
        model.close()
        #expect(focused == 1)
        model.select(.skins)
        model.select(.skins)
        #expect(focused == 2)
        model.select(.branches)
        model.select(.branches)
        #expect(focused == 3)
    }

    @Test func leavingBranchesForAnotherAppHandsFocusBack() throws {
        let (model, _) = try makeModel()
        var focused = 0
        model.focusTerminal = { focused += 1 }
        model.select(.skins)
        model.select(.branches)
        #expect(focused == 0)
        model.select(.skins)
        #expect(focused == 1)
    }

    @Test func closingWithNothingOpenLeavesFocusAlone() throws {
        let (model, _) = try makeModel()
        var focused = 0
        model.focusTerminal = { focused += 1 }
        model.close()
        #expect(focused == 0)
    }

    /// The line for a sharpened prompt and the task rows share one growth:
    /// the window gives back exactly what it took.
    @Test func theWindowGrowsForASharpenedPromptAndGivesItBack() {
        let model = ExtensionSidebarModel(notifications: false, sharpenLine: true), pane = UUID()
        var grown: CGFloat = 0
        model.resizeForTasks = { grown += $0; return true }
        model.focusedSurfaceID = pane
        let row = PaneTaskRows.rowHeight
        PaneSharpens.shared.show(.init(id: "a", original: "um hi", sent: "hi"), on: pane)
        #expect(model.sharpenLineHeight == row && grown == row)
        PaneTasks.shared.apply(.started(PaneTask(id: "t", kind: .shell, title: "Build", path: nil)), to: pane)
        #expect(model.taskStripHeight == row && grown == 2 * row)

        model.showsSharpened = true
        PaneSharpens.shared.show(.init(id: "b", original: "um yes", sent: "yes"), on: pane)
        #expect(!model.showsSharpened && grown == 2 * row)
        PaneSharpens.shared.clear(pane)
        #expect(model.sharpenLineHeight == 0 && model.taskStripHeight == row && grown == row)
        PaneTasks.shared.clear(pane)
        #expect(grown == 0)
    }

    /// The pin sits over the terminal's top: the window keeps its size.
    @Test func thePinComesWithTheFirstAskAndNeverGrowsTheWindow() {
        let model = ExtensionSidebarModel(notifications: false), pane = UUID()
        var grown: CGFloat = 0
        model.resizeForTasks = { grown += $0; return true }
        model.focusedSurfaceID = pane
        let turn = TurnAsk(ask: .init(text: "fix the bar", date: Date()))
        PaneTurns.shared.show(turn, on: pane)
        #expect(model.hasTurn && grown == 0)
        model.showsTurn = true
        PaneTurns.shared.show(TurnAsk(ask: turn.ask, since: [.added(turn.ask)]), on: pane)
        #expect(model.showsTurn && grown == 0)
        PaneTurns.shared.clear(pane)
        #expect(!model.showsTurn && !model.hasTurn && grown == 0)
    }
}
#endif
