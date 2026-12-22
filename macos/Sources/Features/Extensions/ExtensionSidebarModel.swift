#if os(macOS)
import AppKit
import Combine

/// An extension reachable from the bottom bar's apps button. Order is the
/// order the bar shows them in.
enum LosttyExtension: String, CaseIterable, Identifiable {
    case branches
    case skins

    /// How an open extension shows: over the terminal, or over the whole
    /// window below the title bar (the bottom bar included), until closed
    /// from its own close button.
    enum Presentation: Equatable {
        case overlay
        case window
    }

    var id: String { rawValue }

    /// Branches is hidden in every build for now: the owner is retiring
    /// it, and the code stays until that's settled.
    static let branchesHidden = true

    /// The extensions `channel` offers, in sidebar order: Branches is beta
    /// only and hidden for now, and Skins is hidden while skins are off.
    static func available(
        in channel: LosttyChannel, skinsPaused: Bool = SkinsRuntime.paused, branchesHidden: Bool = LosttyExtension.branchesHidden
    ) -> [LosttyExtension] {
        allCases.filter {
            ($0 != .branches || (channel.hasBranches && !branchesHidden)) && ($0 != .skins || !skinsPaused)
        }
    }

    var title: String {
        switch self {
        case .branches: "Branches"
        case .skins: "Skins"
        }
    }

    var presentation: Presentation {
        switch self {
        case .branches: .window
        case .skins: .overlay
        }
    }
}

/// Per-window sidebar state: which extension (if any) is open in the
/// terminal area, the pane extensions act on, and the window's title bar
/// color, which the sidebar matches.
@MainActor
final class ExtensionSidebarModel: ObservableObject {
    @Published private(set) var active: LosttyExtension? {
        didSet {
            guard active != oldValue else { return }
            if active == .branches {
                branches.open(focused: focusedSurfaceID)
            } else if oldValue == .branches {
                branches.close()
            }
            // A closing app may hold keyboard focus (the Branches panel takes
            // it, for Esc); hand it back to the pane. Branches giving way to
            // another app does the same, since that app doesn't take focus.
            if oldValue != nil, active == nil || oldValue == .branches {
                focusTerminal()
            }
        }
    }
    /// The window's focused (or last focused) pane, set by the controller.
    @Published var focusedSurfaceID: UUID? {
        didSet {
            if active == .branches, focusedSurfaceID != oldValue { branches.focusChanged(focusedSurfaceID) }
        }
    }
    /// The title bar's color (the top pane's background), set by the window.
    @Published var chromeColor: NSColor?
    /// A canvas card's panes' own background: in the Mockup window style
    /// its bars are one surface with them. Nil in a window.
    @Published var cardColor: NSColor?
    /// The focused pane's own background, for rows drawn as part of the
    /// terminal (TurnPin).
    @Published var paneColor: NSColor?
    /// The bottom bar shows the apps in place of Claude's usage.
    @Published private(set) var showsApps = false
    /// A new window's "what's it for?" question, over everything in it.
    @Published var newWindowPrompt: NewWindowPrompt?
    /// Where the terminals are, under the bars around them, in the window's
    /// or card's terminal view: the question centers on them.
    @Published var terminalsFrame: CGRect?

    /// Orca: the Wex view shows over a card's terminal. Its bar is then 28
    /// points, and shows Claude's mode when it isn't the default.
    @Published var agentViewShows = false
    @Published var agentMode: OrcaAgentMode?
    /// Moves Claude to its next mode (Shift-Tab in its terminal).
    var cycleAgentMode: @MainActor () -> Void = {}
    var barHeight: CGFloat { agentViewShows ? 28 : ClaudeUsageBar.height }

    /// Gives keyboard focus back to the window's focused pane. Set by the
    /// window's controller.
    var focusTerminal: @MainActor () -> Void = {}

    /// The strip of the focused pane's background tasks shows above the
    /// bottom bar (PaneTaskStrip).
    var showsTasks: Bool { taskStripHeight > 0 }
    /// The strip's height: what its rows take, so it never leaves a gap
    /// under them.
    @Published private(set) var taskStripHeight: CGFloat = 0
    /// The line for a sharpened prompt shows. Not in the Lostty window style
    /// (wex) for now: its look gets redone later, so the line keeps its code.
    let showsSharpenLine: Bool
    /// The height of the line that says the focused pane's prompt was
    /// sharpened (SharpenLine); 0 while there's none.
    @Published private(set) var sharpenLineHeight: CGFloat = 0
    /// The focused pane's agent was asked something: its pin (TurnPin) may show.
    @Published private(set) var hasTurn = false
    /// All of the request shows over the top of the terminal.
    @Published var showsTurn = false
    /// What was typed shows beside what Claude got, over the terminal.
    @Published var showsSharpened = false
    /// Orca: the card's helpers are folded away (its header's fold button),
    /// and its task rows with them, as in wex.
    @Published var tasksFolded = false
    /// The one shown in the terminal's place (PaneTaskView), by id.
    @Published private(set) var openTaskID: String?
    /// Grows the window (or card) by `delta`, or shrinks it for a negative
    /// one, so the terminal keeps its size as the strip comes and goes;
    /// false when it can't. Set by the window's controller.
    var resizeForTasks: @MainActor (CGFloat) -> Bool = { _ in false }
    /// How much the window grew for the rows and the line, to give
    /// back when they go. A saved size leaves it out: they come back and
    /// grow it again.
    private(set) var grownForTasks: CGFloat = 0
    private var tasksWatch: AnyCancellable?
    /// The rewrite the line is for.
    private var sharpenedID: String?

    /// The Branches panel's state; idle until Branches opens.
    let branches: BranchesModel

    /// The extensions this build offers, in sidebar order.
    let available: [LosttyExtension]
    /// The notification bubbles at the terminal's top right (not on canvas
    /// cards: the canvas shows one stack for all of them).
    let showsNotifications: Bool

    init(
        branches: BranchesModel? = nil, channel: LosttyChannel = .current, notifications: Bool = true,
        skinsPaused: Bool = SkinsRuntime.paused, branchesHidden: Bool = LosttyExtension.branchesHidden,
        sharpenLine: Bool = !LosttyWindowStyle.isMockup
    ) {
        showsSharpenLine = sharpenLine
        self.branches = branches ?? BranchesModel()
        available = LosttyExtension.available(in: channel, skinsPaused: skinsPaused, branchesHidden: branchesHidden)
        showsNotifications = notifications
        tasksWatch = PaneTasks.shared.$lists
            .combineLatest(PaneSharpens.shared.$entries, PaneTurns.shared.$turns, $focusedSurfaceID.combineLatest($tasksFolded))
            .sink { [weak self] lists, sharpens, turns, focus in
                MainActor.assumeIsolated {
                    let (pane, folded) = focus
                    if let pane { PaneTurns.shared.loadOnce(pane) }
                    self?.rowsChanged(
                        pane.flatMap { lists[$0] } ?? [], sharpened: pane.flatMap { sharpens[$0] }?.id,
                        hasAsk: pane.flatMap { turns[$0] } != nil, folded: folded)
                }
            }
    }

    /// Shows a background task in the terminal's place. The pane gives up
    /// keyboard focus meanwhile, so Esc comes back rather than reaching it.
    /// A click on the open one's row closes it, as in wex.
    func openTask(_ id: String) {
        if openTaskID == id { return closeTask() }
        openTaskID = id
        if let pane = focusedSurfaceID, let window = (NSApp.delegate as? AppDelegate)?.findSurface(forUUID: pane)?.window {
            window.makeFirstResponder(nil)
        }
    }

    func closeTask() {
        guard openTaskID != nil else { return }
        openTaskID = nil
        focusTerminal()
        // A failed one stays, as in wex, until its × takes it away.
    }

    /// The focused pane's tasks, its sharpened prompt or its request changed:
    /// the rows, the line and the pin come, grow or go, resizing the window first so the
    /// terminal is laid out once.
    private func rowsChanged(_ list: [PaneTask], sharpened: String?, hasAsk: Bool, folded: Bool) {
        if !hasAsk { showsTurn = false }
        if hasTurn != hasAsk { hasTurn = hasAsk }
        if let open = openTaskID, !list.contains(where: { $0.id == open }) { closeTask() }
        if sharpened != sharpenedID {
            sharpenedID = sharpened
            showsSharpened = false
        }
        setHeights(
            tasks: folded ? 0 : PaneTaskRows.height(rows: list.count), sharpen: sharpened == nil || !showsSharpenLine ? 0 : PaneTaskRows.rowHeight)
    }

    private func setHeights(tasks: CGFloat, sharpen: CGFloat) {
        guard tasks != taskStripHeight || sharpen != sharpenLineHeight else { return }
        let delta = tasks + sharpen - grownForTasks
        // Grow only from a window that grew for them already, or for the
        // first one; shrink by no more than it grew.
        if delta != 0, grownForTasks > 0 || taskStripHeight + sharpenLineHeight == 0 || delta < 0, resizeForTasks(delta) {
            grownForTasks += delta
        }
        if taskStripHeight != tasks { taskStripHeight = tasks }
        if sharpenLineHeight != sharpen { sharpenLineHeight = sharpen }
    }

    /// Clicking an icon opens its extension; clicking the open one closes it.
    /// One this build doesn't offer stays shut.
    func select(_ ext: LosttyExtension) {
        guard available.contains(ext) else { return }
        active = active == ext ? nil : ext
    }

    /// The bottom bar's apps button: shows the apps, or puts the usage back.
    /// An open app stays open either way.
    func toggleApps() {
        showsApps.toggle()
    }

    /// A panel's back button and Esc.
    func close() {
        active = nil
    }
}
#endif
