#if os(macOS)
import AppKit
import GhosttyKit
import LosttyRemote
import SwiftUI
import Testing
@testable import Lostty

/// Writes PNGs of the axolotl when LOSTTY_RENDER_DIR is set (for review and
/// for the iPhone launch image); does nothing otherwise.
@MainActor
struct LosttyRenderTests {
    @Test func renderAxolotl() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let poses = HStack(spacing: 40) {
            Axolotl(pose: .resting).frame(width: 200, height: 200)
            Axolotl(pose: .waiting).frame(width: 200, height: 200)
            Axolotl(pose: .happy).frame(width: 200, height: 200)
        }
        .padding(40)
        .background(LosttyTheme.background)
        try write(poses, scale: 2, to: "\(dir)/axolotl-poses.png")
        for scale in [1, 2, 3] {
            try write(Axolotl(pose: .resting).frame(width: 120, height: 120), scale: CGFloat(scale),
                      to: "\(dir)/LaunchAxolotl@\(scale)x.png")
        }
    }

    #if DEBUG
    /// The Phone Access gallery's states as the window draws them (and the
    /// pairing sheet), for review.
    @Test func renderPhoneAccess() async throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        for (title, store) in PhoneAccessGallery.variants() {
            let name = title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            let window = NSWindow(contentViewController: NSHostingController(rootView: PhoneAccessView().environmentObject(store)))
            window.styleMask = [.titled, .closable, .resizable]
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(LosttyTheme.background)
            window.titlebarAppearsTransparent = true
            window.setContentSize(NSSize(width: 560, height: 900))
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .seconds(1.5))
            try snapshot(window.contentView!, to: "\(dir)/mac-\(String(name)).png")
            if let sheet = window.attachedSheet {
                try snapshot(sheet.contentView!, to: "\(dir)/mac-\(String(name))-sheet.png")
            }
            window.close()
        }
    }

    /// The task rows at a card's foot under the pinned request at its top,
    /// on the terminal's ground, for review.
    @Test func renderTaskRows() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let now = Date()
        func agent(_ id: String, _ ago: TimeInterval, _ status: PaneTask.Status = .running, took: TimeInterval? = nil) -> PaneTask {
            var task = PaneTask(id: id, kind: .subagent, title: "Agent", path: nil)
            task.status = status
            task.started = now - ago
            task.ended = took.map { now - ago + $0 }
            return task
        }
        var shell = PaneTask(id: "s", kind: .shell, title: "Build the Debug app", path: nil)
        shell.started = now - 90
        let tasks = [agent("a", 192), agent("b", 48), shell, agent("c", 70, .done, took: 65), agent("d", 30, .failed, took: 22)]
        let entries = [
            "a": TaskFeedEntry(caption: "Explore: where the rows get their tokens", tokens: 6_640),
            "b": TaskFeedEntry(caption: "Review the rows change", tokens: 830),
            "c": TaskFeedEntry(caption: "Check the pin's colors", tokens: 2_100),
            "d": TaskFeedEntry(caption: "Search for old names", tokens: 412),
        ]
        let width: CGFloat = 720
        let terminal = Text("● Reading the rows' drawing code\n  Writing the change\n\n❯ ")
            .font(Font(TurnPin.font())).foregroundStyle(Color(white: 0.75))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, LosttyWindowStyle.mockupPaddingX).padding(.top, 40)
        let card = VStack(spacing: 0) {
            ZStack(alignment: .top) {
                terminal
                TurnPinRows(
                    ask: "update the sub-agent rows so they look like the request body sticky at the top, but stuck to the bottom",
                    light: false, grid: TurnPinGrid(top: 6, left: LosttyWindowStyle.mockupPaddingX, width: width - 2 * LosttyWindowStyle.mockupPaddingX, row: 18),
                    state: TurnPinState(now: TurnNow(mood: .working, text: "Working", since: nil), started: now - 17, ended: nil, light: false))
            }
            PaneTaskRows(tasks: tasks, entries: entries, changed: [:], openID: nil, look: PaneTaskLook(light: false))
                .frame(height: PaneTaskRows.height(rows: tasks.count))
                .padding(.bottom, 6)
        }
        .frame(width: width, height: 330)
        .background(WexTheme.terminalBackground)
        try write(card, scale: 2, to: "\(dir)/task-rows.png")
    }

    /// A real terminal's frame as sleep copies it, and the cover over it,
    /// asleep and waking. The window sits off screen.
    @Test func renderSleepCover() async throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let app = try #require((NSApp.delegate as? AppDelegate)?.ghostty.app)
        let size = NSSize(width: 640, height: 360)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let view = Ghostty.SurfaceView(app)
        view.frame = NSRect(origin: .zero, size: size)
        window.contentView?.addSubview(view)
        window.orderFrontRegardless()
        defer { window.close() }
        view.sizeDidChange(size)
        try await Task.sleep(for: .seconds(2))
        view.surfaceModel?.sendText("printf '\\n  wex: the terminal before it sleeps\\n  line two, in color: \\033[32mgreen\\033[0m\\n'\n")
        for _ in 0..<10 {
            if let surface = view.surface { ghostty_surface_refresh(surface) }
            try await Task.sleep(for: .milliseconds(200))
        }
        let shot = try #require(SleepSnapshots.take(view))
        let rep = NSBitmapImageRep(cgImage: shot)
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(dir)/sleep-snapshot.png"))
        let covers = VStack(spacing: 16) {
            HStack(spacing: 16) {
                SleepCover(picture: shot, background: WexTheme.terminalBackground, state: .asleep).frame(width: size.width, height: size.height)
                SleepCover(picture: shot, background: WexTheme.terminalBackground, state: .hover).frame(width: size.width, height: size.height)
            }
            HStack(alignment: .top, spacing: 16) {
                SleepCover(picture: shot, background: WexTheme.terminalBackground, state: .waking).frame(width: size.width, height: size.height)
                SleepCover(picture: shot, background: WexTheme.terminalBackground, state: .asleep).frame(width: 320, height: 200)
            }
        }
        .padding(16)
        .background(Color.black)
        try write(covers, scale: 2, to: "\(dir)/sleep-cover.png")
    }

    /// Settings' Terminal look section: the outline switch and a tile per
    /// working animation.
    @Test func renderCardLookSettings() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let look = CardLookPreferences(defaults: UserDefaults(suiteName: "render-card-look")!)
        look.color = .blue
        let form = SettingsAppearanceControls(look: look)
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(width: SettingsLook.width - SettingsLook.sidebarWidth)
            .environment(\.colorScheme, .dark)
            .background(SettingsLook.window)
        try write(form, scale: 2, to: "\(dir)/card-look-settings.png")
    }

    /// The edge animations' layers on a card-sized view, as their still
    /// frame draws them: which edge each sits on.
    @Test func renderWorkingGlow() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        for animation in [WorkingAnimation.sweep, .breathe, .scan] {
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor(white: 0.07, alpha: 1).cgColor
            let glow = CardWorkingGlow(frame: host.bounds)
            host.addSubview(glow)
            glow.show(animation, color: CardAccent.coral)
            glow.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: "\(dir)/glow-\(animation.rawValue).png"))
        }
    }

    /// A row of a card of several terminals with each edge animation on it,
    /// as its first frame draws it.
    @Test func renderWorkingRowMarks() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let size = CGSize(width: 300, height: 40)
        let rows = VStack(spacing: 10) {
            ForEach([WorkingAnimation.sweep, .orbit, .breathe, .scan], id: \.self) { animation in
                ZStack {
                    Color(white: 0.09)
                    Text("Gemini: sleeping look · \(animation.title)").font(.system(size: 12)).foregroundStyle(.white)
                    WorkingRowMark(animation: animation, color: CardAccent.coral, size: size)
                }
                .frame(width: size.width, height: size.height)
            }
        }
        .padding(12)
        .background(Color.black)
        try write(rows, scale: 2, to: "\(dir)/row-marks.png")
    }

    /// A working tab of a card of several terminals under each edge animation:
    /// the turning dots stay beside its title in all of them.
    @Test func renderWorkingTabs() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let look = CardLookPreferences.shared
        let saved = look.animation
        defer { look.animation = saved }
        for animation in [WorkingAnimation.sweep, .orbit, .breathe, .scan, .off] {
            look.animation = animation
            let tab = HStack {
                Text("Gemini: sleeping look").font(.system(size: 12)).foregroundStyle(.white).orcaSmokeText()
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(width: 280, height: 30)
            .orcaSmoke(working: true, tint: CardAccent.coral)
            .environment(\.workingRowMarks, true)
            .padding(8)
            .background(Color(white: 0.07))
            try write(tab, scale: 2, to: "\(dir)/tab-\(animation.rawValue).png")
        }
    }

    /// A working side menu row under each animation Settings can pick.
    @Test func renderSideMenuWorkingRows() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let look = CardLookPreferences.shared
        let saved = look.animation
        defer { look.animation = saved }
        for animation in [WorkingAnimation.smoke, .sweep, .orbit, .breathe, .scan] {
            look.animation = animation
            let row = HStack {
                Text("Gemini: sleeping look").font(.system(size: 13)).foregroundStyle(.white).orcaSmokeText()
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(width: 260, height: 46)
            .wexRowSmoke(working: true, ink: CardAccent.coral)
            .padding(8)
            .background(Color(white: 0.07))
            try write(row, scale: 2, to: "\(dir)/side-row-\(animation.rawValue).png")
        }
    }

    /// The card header's fold button in each state, on the header's surface:
    /// helpers stacked (up), folded into one row (down), each under the pointer.
    /// The bottom bar's Queue panel: asking, then the card that came back.
    @Test func renderQueuePanel() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let card = """
        ● Queue

          TASK                          FROM              STATE
          Queue button in the bar       you               ▸ now
          1 Newest page first           you, via artifact  ◦ next
          2 Share button in the pop-up  you               ◦ next
          Now row redesign              you               ! pick A, B or C?
          Sleeping terminal cover       you               ✓ installed

          Next: the button, then newest page first. Say "do 2 first" to
          change the order.
        """
        let asking = UUID(), answered = UUID()
        PaneQueue.shared.ask(asking, agent: nil)
        PaneQueue.shared.received(card, from: answered, at: Date().addingTimeInterval(-12 * 60))
        let both = HStack(alignment: .top, spacing: 16) {
            QueuePanel(pane: asking, agent: .claude)
            QueuePanel(pane: answered, agent: .claude)
        }
        .padding(16)
        .background(Color.black)
        try write(both, scale: 2, to: "\(dir)/queue-panel.png")
    }

    @Test func renderFoldButton() throws {
        guard let dir = ProcessInfo.processInfo.environment["LOSTTY_RENDER_DIR"] else { return }
        let states: [(String, Bool, Bool)] = [("Stacked", false, false), ("Stacked, hover", false, true),
                                              ("Folded", true, false), ("Folded, hover", true, true)]
        let row = HStack(spacing: 28) {
            ForEach(states, id: \.0) { name, folded, lit in
                VStack(spacing: 8) {
                    WexFoldButton(folded: folded, lit: lit)
                    Text(name).font(.system(size: 10)).foregroundStyle(WexTheme.textSecondary)
                }
            }
        }
        .padding(18)
        .background(WexTheme.surface)
        try write(row, scale: 4, to: "\(dir)/fold-button.png")
    }

    private func snapshot(_ view: NSView, to path: String) throws {
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
    #endif

    private func write(_ view: some View, scale: CGFloat, to path: String) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        let image = try #require(renderer.nsImage)
        let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
#endif
