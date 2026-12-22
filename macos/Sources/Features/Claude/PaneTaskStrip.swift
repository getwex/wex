#if os(macOS)
import AppKit
import SwiftUI

/// Above the bottom bar while the focused pane's Claude has anything going
/// in the background: one line each (PaneTaskRows), on the card's own color.
/// A working one's latest output is read every two seconds. Tapping a row
/// shows its full output in the terminal's place (PaneTaskView); a timer has
/// none. The window grows to make room for the rows.
struct PaneTaskStrip: View {
    @ObservedObject var model: ExtensionSidebarModel
    @ObservedObject private var tasks = PaneTasks.shared
    @StateObject private var feed = TaskFeedModel()

    private var list: [PaneTask] { model.focusedSurfaceID.flatMap { tasks.lists[$0] } ?? [] }

    /// What the rows and an open task sit on: in the Lostty window style
    /// (wex), the card's own surface, a shade above the terminal's.
    static func ground(_ color: NSColor?) -> NSColor {
        LosttyWindowStyle.isMockup ? NSColor(LosttyTheme.surface) : color ?? .windowBackgroundColor
    }

    var body: some View {
        let list = list
        // On the terminal's own ground, like the pin at its top.
        // Wex: under a boxed shell, the card's own background, as around the box.
        let ground = WexShellBox.on ? model.chromeColor ?? model.paneGround : model.paneGround
        let look = PaneTaskLook(light: ground.isLight)
        PaneTaskRows(
            tasks: PaneTasks.ordered(list, stuck: feed.stuck), entries: feed.entries, changed: feed.stamps,
            openID: model.openTaskID, look: look,
            open: { model.openTask($0.id) },
            dismiss: { task in model.focusedSurfaceID.map { tasks.dismiss(task.id, from: $0) } })
            .frame(maxWidth: .infinity)
            .frame(height: model.taskStripHeight, alignment: .top)
            .clipped()
            .background(Color(nsColor: ground))
            .task(id: list) { await feed.watch(list, limit: 1) }
    }

    /// Grows `window` downward by `delta`, or shrinks it for a negative one,
    /// keeping its top. False when it can't grow: full screen, or no room
    /// left on the screen; the strip then takes its height from the
    /// terminal.
    static func resize(_ window: NSWindow, by delta: CGFloat) -> Bool {
        guard !window.styleMask.contains(.fullScreen) else { return false }
        var frame = window.frame
        frame.origin.y -= delta
        frame.size.height += delta
        if delta > 0, let visible = window.screen?.visibleFrame {
            if frame.minY < visible.minY { frame.origin.y = visible.minY }
            guard frame.maxY <= visible.maxY else { return false }
        }
        window.setFrame(frame, display: false)
        return true
    }

    /// The frame to save for `window`, without what it grew.
    static func savedFrame(_ window: NSWindow) -> CGRect {
        var frame = window.frame
        guard !window.styleMask.contains(.fullScreen), let grown = (window as? TerminalWindow)?.extensionSidebarModel.grownForTasks else { return frame }
        frame.origin.y += grown
        frame.size.height -= grown
        return frame
    }
}

/// The open task in the terminal's place, following it live,
/// with a way back to the terminal (its button, or Esc).
struct PaneTaskView: View {
    static let lines = 2000

    let task: PaneTask
    @ObservedObject var model: ExtensionSidebarModel
    @StateObject private var feed = TaskFeedModel()

    private var chrome: NSColor { PaneTaskStrip.ground(model.chromeColor) }
    private var ink: Color { chrome.isLight ? .black : .white }
    private var entry: TaskFeedEntry? { feed.entries[task.id] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { model.closeTask() } label: {
                    Text("‹ Terminal").font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(ink.opacity(0.9))
                .keyboardShortcut(.cancelAction)
                .help("Back to the terminal (Esc)")
                Text(heading)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.75))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .overlay(alignment: .bottom) { PaneTaskLook(light: chrome.isLight).line.frame(height: 1) }
            ScrollViewReader { proxy in
                ScrollView {
                    // 12 points at 1.55 line height, as the artifact's.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entry?.lines ?? []) { line in
                            Text(line.text)
                                .font(.system(size: 12, design: .monospaced))
                                .lineSpacing(4.3)
                                .padding(.vertical, 2.15)
                                .foregroundStyle(Self.color(line.style, text: line.text, ink: ink))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id(Self.end)
                    }
                    .textSelection(.enabled)
                    .padding(12)
                }
                .onChange(of: entry?.lines.last) { _ in proxy.scrollTo(Self.end, anchor: .bottom) }
            }
        }
        .background(Color(nsColor: chrome))
        .task(id: task.id) { await feed.watch([task], limit: Self.lines) }
    }

    private static let end = "end"

    private var heading: String {
        guard task.kind == .subagent, let caption = entry?.caption else { return task.title }
        return "\(task.title) · \(caption)"
    }

    /// The artifact's rule on top of the feed's own: output that says error
    /// or failed is red, one that says passed (or just Done) green, and the
    /// rest white at .7.
    static func color(_ style: FeedLine.Style, text: String, ink: Color) -> Color {
        if style == .action || style == .words {
            if text.range(of: "error|failed", options: [.regularExpression, .caseInsensitive]) != nil { return color(.failed, ink: ink) }
            if text == "Done" || text.contains("passed") { return color(.done, ink: ink) }
            return ink.opacity(0.7)
        }
        return color(style, ink: ink)
    }

    static func color(_ style: FeedLine.Style, ink: Color) -> Color {
        switch style {
        case .brief: ink.opacity(0.45)
        case .action: ink.opacity(0.7)
        case .failed: Color(red: 0.95, green: 0.4, blue: 0.4)
        case .words: ink.opacity(0.9)
        case .done: Color(red: 0.4, green: 0.8, blue: 0.5)
        }
    }
}

/// PaneTaskView over the terminal while one is open.
struct PaneTaskOverlay: View {
    @ObservedObject var model: ExtensionSidebarModel
    @ObservedObject private var tasks = PaneTasks.shared

    var body: some View {
        if let id = model.openTaskID, let pane = model.focusedSurfaceID,
           let task = tasks.lists[pane]?.first(where: { $0.id == id }) {
            // The Lostty window style (wex) opens and closes it at once.
            PaneTaskView(task: task, model: model)
                .transition(LosttyWindowStyle.isMockup ? .identity : .opacity)
        }
    }
}
#endif
