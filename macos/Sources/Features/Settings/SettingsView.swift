#if os(macOS)
import SwiftUI

/// Wex Settings: preferences that live in the app rather than the config
/// file, in six panes picked from a sidebar.
struct SettingsView: View {
    @ObservedObject var observer: ObserverPreferences
    @ObservedObject var font: TerminalFontPreferences
    @ObservedObject var updates: UpdatePreferences
    @ObservedObject var sleep: SleepPreferences
    @ObservedObject var notifications: NotificationPreferences
    @ObservedObject var look = CardLookPreferences.shared
    /// A build made on this Mac updates with install.sh, not the updater.
    var hasUpdateFeed = UpdateFeed.current != nil
    /// Turn summaries, while the observer is on.
    var observesTurns = LosttyChannel.current.observesTurns
    /// Plain Wex has no Monitor terminals or page templates.
    var isCore = LosttyEdition.current.isCore
    @State var pane: SettingsPane = .appearance
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(pane: $pane)
            VStack(spacing: 0) {
                Text(pane.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(SettingsLook.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .frame(height: 48)
                    .overlay(alignment: .bottom) { SettingsLook.rule.frame(height: 1) }
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    paneContent(for: pane)
                        .id(pane)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 3)))
                }
                .scrollIndicators(.automatic)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SettingsLook.window)
        }
        .frame(width: SettingsLook.width, height: SettingsLook.height)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(SettingsLook.amber)
    }

    func paneContent(for pane: SettingsPane) -> some View {
        VStack(alignment: .leading, spacing: 12) { content(for: pane) }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 18)
    }

    @ViewBuilder private func content(for pane: SettingsPane) -> some View {
        switch pane {
        case .appearance: AppearancePane(look: look)
        case .terminal: TerminalPane(font: font)
        case .quickMessages: QuickMessagesPane()
        case .agents: AgentsPane(observer: observer, sleep: sleep, observesTurns: observesTurns, isCore: isCore)
        case .notifications: NotificationsPane(notifications: notifications)
        case .updates: UpdatesPane(updates: updates, hasUpdateFeed: hasUpdateFeed)
        }
    }
}

/// The panes, in the sidebar's order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case appearance, terminal, quickMessages, agents, notifications, updates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .terminal: "Terminal"
        case .quickMessages: "Quick Messages"
        case .agents: "Agents"
        case .notifications: "Notifications"
        case .updates: "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "macwindow"
        case .terminal: "chevron.right.square"
        case .quickMessages: "text.bubble"
        case .agents: "sparkles"
        case .notifications: "bell"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }
}

/// "SETTINGS" beside the window's buttons, then a row per pane.
private struct SettingsSidebar: View {
    @Binding var pane: SettingsPane

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("SETTINGS")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.44)
                .foregroundStyle(SettingsLook.tertiary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: 28)
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
            ForEach(SettingsPane.allCases) { item in
                SettingsNavItem(pane: item, chosen: pane == item) {
                    withAnimation(.easeOut(duration: 0.17)) { pane = item }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .frame(width: SettingsLook.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(SettingsLook.sidebar)
        .overlay(alignment: .trailing) { SettingsLook.sidebarEdge.frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings categories")
    }
}

private struct SettingsNavItem: View {
    let pane: SettingsPane
    let chosen: Bool
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            if !chosen { settingsHaptic() }
            pick()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: pane.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 16)
                    .foregroundStyle(chosen ? SettingsLook.amber : hovering ? SettingsLook.ink : SettingsLook.secondary)
                Text(pane.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(chosen || hovering ? SettingsLook.ink : SettingsLook.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(chosen ? SettingsLook.rowSelected : hovering ? SettingsLook.rowHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(SettingsPress())
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.15), value: chosen)
        .settingsPointer($hovering)
        .accessibilityLabel(pane.title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

// MARK: - Appearance

private struct AppearancePane: View {
    @ObservedObject var look: CardLookPreferences

    var body: some View {
        SettingsStage(dot: Color(losttyHex: 0xF4F1F6).opacity(0.08), spacing: 14, fill: Color(losttyHex: 0x0C0B0E), radius: 10) {
            SettingsLiveCard(look: look)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
        SettingsAppearanceControls(look: look)
    }
}

struct SettingsAppearanceControls: View {
    @ObservedObject var look: CardLookPreferences

    var body: some View {
        SettingsGroup {
            SettingsRow(title: "Coloured outline on the active terminal",
                        caption: "Active card uses the accent below; off uses a white outline.") {
                SettingsSwitch(label: "Coloured outline on the active terminal", isOn: $look.coralOutline)
            }
            SettingsDivider()
            HStack {
                Text("Colour")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SettingsLook.ink)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(AccentColor.allCases) { color in
                        AccentSwatch(color: color, chosen: look.color == color) { look.color = color }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            SettingsDivider()
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Working animation")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SettingsLook.ink)
                    Spacer(minLength: 12)
                    Text(look.animation.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsLook.secondary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .animation(.easeOut(duration: 0.15), value: look.animation)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(WorkingAnimation.allCases) { animation in
                        WorkingTile(animation: animation, color: look.color, chosen: look.animation == animation) {
                            look.animation = animation
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }
}

/// A working agent's card as the canvas draws it, in the chosen outline,
/// colour and working animation: the header's smoke or drift and the edge
/// glow are the canvas's own.
struct SettingsLiveCard: View {
    @ObservedObject var look: CardLookPreferences

    var body: some View {
        let accent = look.color.preview
        let edge = look.coralOutline ? Color(nsColor: accent) : Color(losttyHex: 0xF4F1F6).opacity(0.72)
        let shape = RoundedRectangle(cornerRadius: 9)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                WexFidget()
                Text("api-refactor")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SettingsLook.ink)
                Spacer()
                Text("Claude · Working")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(SettingsLook.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .orcaSmoke(working: true, tint: accent, full: true)
            .background(Color(losttyHex: 0x18151D))
            .overlay(alignment: .bottom) { SettingsLook.sidebarEdge.frame(height: 1) }
            VStack(alignment: .leading, spacing: 0) {
                Text("▸ ").foregroundColor(SettingsLook.terminalDim)
                    + Text("Updating route handlers in ")
                    + Text("src/server.ts").foregroundColor(SettingsLook.amber)
                Text("✓ ").foregroundColor(SettingsLook.terminalGreen)
                    + Text("14 unit tests passing ")
                    + Text("· 1.2s").foregroundColor(SettingsLook.terminalDim)
            }
            .font(.custom("Menlo", size: 12))
            .lineSpacing(5)
            .foregroundStyle(SettingsLook.terminalText)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsLook.field)
        .overlay { SettingsGlow(animation: look.animation, color: accent) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(edge, lineWidth: 1.5))
        .shadow(color: look.coralOutline ? Color(nsColor: accent).opacity(0.22) : Color.white.opacity(0.08), radius: 9)
        .animation(.easeOut(duration: 0.18), value: look.color)
        .animation(.easeOut(duration: 0.18), value: look.coralOutline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: a working terminal card, \(look.animation.title)")
    }
}

/// The canvas's edge animation layers over the preview card.
private struct SettingsGlow: NSViewRepresentable {
    let animation: WorkingAnimation
    let color: NSColor

    func makeNSView(context: Context) -> CardWorkingGlow { CardWorkingGlow(frame: .zero) }

    func updateNSView(_ glow: CardWorkingGlow, context: Context) {
        glow.show(animation, color: color)
    }
}

// MARK: - Terminal

private struct TerminalPane: View {
    @ObservedObject var font: TerminalFontPreferences
    @State private var installed: [String] = []

    private static let spacings: [(value: String?, title: String)] = [
        (nil, "Normal"), ("10%", "+10%"), ("20%", "+20%"), ("30%", "+30%"),
    ]

    var body: some View {
        SettingsStage(height: 151) {
            TerminalFontSample(settings: font.settings)
        }
        SettingsGroup {
            SettingsRow(title: "Font") {
                SettingsMenu(label: "Font", sections: fontSections, selection: binding(\.family))
            }
            SettingsDivider()
            SettingsRow(title: "Size") {
                SettingsStepper(
                    label: "Font size",
                    value: "\(Int(size)) pt",
                    decrease: size > 9 ? { setSize(size - 1) } : nil,
                    increase: size < 32 ? { setSize(size + 1) } : nil)
            }
            SettingsDivider()
            SettingsRow(title: "Line spacing") {
                SettingsSegmented(label: "Line spacing", choices: spacings, selection: binding(\.cellHeight))
            }
        }
        SettingsCaption("Applies to every open terminal right away, including Claude Code. "
                        + "Larger sizes and extra line spacing help most.")
            .padding(.horizontal, 4)
        if let error = font.error {
            Text(error).font(.system(size: 11.5)).foregroundStyle(.red).padding(.horizontal, 4)
        }
        Color.clear.frame(height: 0)
            .onAppear { installed = TerminalFontCatalog.installedFamilies() }
    }

    private var size: Double { font.settings.size ?? TerminalFontSettings.defaultSize }

    private func setSize(_ size: Double) {
        var settings = font.settings
        settings.size = size == TerminalFontSettings.defaultSize ? nil : size
        font.set(settings)
    }

    /// The built-in font; the suggested families that are installed; then
    /// everything else. A family set by hand that isn't installed still
    /// shows, so the picker never loses the current choice.
    private var fontSections: [[(value: String?, title: String)]] {
        let readable = TerminalFontCatalog.readable.filter(installed.contains)
        var others = installed.filter { !TerminalFontCatalog.readable.contains($0) }
        if let family = font.settings.family, !installed.contains(family), !readable.contains(family) {
            others.insert(family, at: 0)
        }
        var sections: [[(value: String?, title: String)]] = [[(nil, "\(TerminalFontSettings.defaultFamily) (built in)")]]
        if !readable.isEmpty {
            sections.append(readable.map { family in
                (family, BundledTerminalFonts.families.contains(family) ? "\(family) (included)" : family)
            })
        }
        if !others.isEmpty { sections.append(others.map { ($0, $0) }) }
        return sections
    }

    private var spacings: [(value: String?, title: String)] {
        guard let custom = font.settings.cellHeight,
              !Self.spacings.contains(where: { $0.value == custom }) else { return Self.spacings }
        return Self.spacings + [(custom, custom)]
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<TerminalFontSettings, Value>) -> Binding<Value> {
        Binding(
            get: { font.settings[keyPath: keyPath] },
            set: { value in
                var settings = font.settings
                settings[keyPath: keyPath] = value
                font.set(settings)
            })
    }
}

/// A few lines of a terminal in the chosen font, size and line spacing. The
/// built-in font lives in the terminal engine, so the preview shows it, and
/// any family the Mac can't load, in Menlo.
struct TerminalFontSample: View {
    let settings: TerminalFontSettings

    var body: some View {
        let size = min(settings.size ?? TerminalFontSettings.defaultSize, 22) - 1
        let extra = settings.cellHeight.flatMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "%"))) } ?? 0
        let family = settings.family ?? TerminalFontSettings.defaultFamily
        let loaded = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) != nil
        let gap = size * (19.0 / 12.0 * (1 + extra / 100) - 1.17)
        VStack(alignment: .leading, spacing: gap) {
            Text("❯ ").foregroundColor(SettingsLook.amber) + Text("swift test")
            Text("✓ ").foregroundColor(SettingsLook.terminalGreen) + Text("12 tests passed")
            Text("  0 failures in 0.84s")
        }
        .font(.custom(loaded ? family : "Menlo", size: size))
        .foregroundStyle(SettingsLook.terminalText)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .animation(.easeOut(duration: 0.12), value: size)
        .animation(.easeOut(duration: 0.12), value: extra)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(family) at \(Int(size + 1)) points")
    }
}

// MARK: - Quick messages

private struct QuickMessagesPane: View {
    @ObservedObject private var quick = QuickMessagesPreferences.shared

    var body: some View {
        SettingsGroup {
            ForEach(Array(QuickMessagesConfig.keys.enumerated()), id: \.element) { index, key in
                if index > 0 { SettingsDivider() }
                QuickMessageRow(key: key, text: Binding(
                    get: { quick.messages[key] ?? "" },
                    set: { quick.set(key, $0) }))
            }
        }
        SettingsCaption("Press the key in a focused terminal to type its message and press Return.")
            .padding(.horizontal, 4)
        if let error = quick.error {
            Text(error).font(.system(size: 11.5)).foregroundStyle(.red).padding(.horizontal, 4)
        }
    }
}

private struct QuickMessageRow: View {
    let key: String
    @Binding var text: String
    @FocusState private var focused: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            Text(key.uppercased())
                .font(.custom("Menlo", size: 11))
                .foregroundStyle(Color(losttyHex: 0xDED8E7))
                .frame(width: 24)
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(losttyHex: 0x494351)))
                .overlay(alignment: .bottom) {
                    Color(losttyHex: 0x494351).frame(height: 1).padding(.horizontal, 2)
                }
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text("Nothing").foregroundColor(SettingsLook.muted))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(SettingsLook.ink)
                .focused($focused)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering && !focused ? Color(losttyHex: 0x18161C) : SettingsLook.field))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(SettingsLook.amber.opacity(focused ? 0.45 : 0), lineWidth: 1))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: focused)
                .accessibilityLabel("Quick message for \(key.uppercased())")
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
    }
}

// MARK: - Agents

private struct AgentsPane: View {
    @ObservedObject var observer: ObserverPreferences
    @ObservedObject var sleep: SleepPreferences
    let observesTurns: Bool
    let isCore: Bool
    @AppStorage(BackgroundWords.key, store: .ghostty) private var words = true
    @AppStorage(MonitorDetail.key, store: .ghostty) private var detail = MonitorDetail.comprehensive.rawValue
    @State private var templates = PageTemplates.on
    @State private var deletesCopies = TestCopyCleanup.unasked

    var body: some View {
        if observesTurns {
            SettingsGroup {
                SettingsRow(title: "Summarize turns in the background",
                            caption: "Updates each turn's summary using Claude Haiku, Codex, or Apple Intelligence. "
                                + "Off summarizes only when asked.") {
                    SettingsSwitch(label: "Summarize turns in the background", isOn: $observer.background)
                }
            }
        }
        SettingsGroup {
            SettingsRow(title: "Name and summarize chats automatically",
                        caption: words
                            ? "Sends a short part of a chat to your own Claude or Codex account."
                            : "Nothing is sent. Chats keep the names their agents give them.") {
                SettingsSwitch(label: "Name and summarize chats automatically", isOn: $words)
            }
            .onChange(of: words) { _, _ in
                UserDefaults.ghostty.set(true, forKey: BackgroundWords.toldKey)
                LosttyNotifications.shared.dismiss(kind: .backgroundWords)
            }
        }
        SettingsGroup {
            SettingsRow(title: "Put idle Claude terminals to sleep",
                        caption: "Quits idle Claude to free memory under a blurred cover. Click to wake and resume.") {
                SettingsMenu(label: "Put idle Claude terminals to sleep",
                             sections: [SleepPreferences.choices.map { ($0, $0 == 0 ? "Never" : "After \($0) minutes") }],
                             selection: $sleep.minutes, minWidth: 152)
            }
        }
        if !isCore {
            SettingsGroup {
                SettingsRow(title: "Monitor detail",
                            caption: detail == MonitorDetail.lean.rawValue
                                ? "Wex's own terminals only, and the meters. Lightest on the Mac."
                                : "Includes every app's memory and, on Measure, every folder on disk.") {
                    SettingsSegmented(label: "Monitor detail",
                                      choices: MonitorDetail.allCases.map { ($0.rawValue, $0.title) },
                                      selection: $detail)
                }
                SettingsDivider()
                SettingsRow(title: "Agents use my page templates",
                            caption: templates
                                ? "A UI design comes as a screen on a canvas with notes under it; a VFX design as takes side by side."
                                : "Agents design each page their own way, unless you name a template.") {
                    SettingsSwitch(label: "Agents use my page templates", isOn: $templates)
                }
                .onChange(of: templates) { _, on in PageTemplates.on = on }
                SettingsDivider()
                SettingsRow(title: "Delete test copies without asking",
                            caption: deletesCopies
                                ? "When a feature is done, the test copies of Wex its agent opened are deleted."
                                : "When a feature is done, Wex asks before deleting its test copies.") {
                    SettingsSwitch(label: "Delete test copies without asking", isOn: $deletesCopies)
                }
                .onChange(of: deletesCopies) { _, on in TestCopyCleanup.unasked = on }
            }
        }
    }
}

// MARK: - Notifications

private struct NotificationsPane: View {
    @ObservedObject var notifications: NotificationPreferences
    @AppStorage(MessageTrail.offKey, store: .ghostty) private var trailsOff = false

    var body: some View {
        SettingsGroup {
            SettingsRow(title: "When a terminal needs you",
                        caption: notifications.style == .arrows
                            ? "Off-screen terminals waiting on you show an edge pill with an arrow. Click to jump there."
                            : "A bubble at the top right says which terminal finished.",
                        disabled: notifications.muted) {
                SettingsSegmented(label: "When a terminal needs you",
                                  choices: NotificationPreferences.Style.allCases.map { ($0, $0.title) },
                                  selection: $notifications.style)
            }
            SettingsDivider()
            SettingsRow(title: "Show messages between terminals",
                        caption: "Sparkles travel across the canvas from sender to recipient.") {
                SettingsSwitch(label: "Show messages between terminals",
                               isOn: Binding(get: { !trailsOff }, set: { trailsOff = !$0 }))
            }
        }
        SettingsGroup {
            SettingsRow(title: "Mute notifications",
                        caption: "Hides bubbles, edge pills, Mac banners, and sounds. Approval prompts still show.") {
                SettingsSwitch(label: "Mute notifications", isOn: $notifications.muted)
            }
        }
    }
}

// MARK: - Updates

private struct UpdatesPane: View {
    @ObservedObject var updates: UpdatePreferences
    let hasUpdateFeed: Bool

    var body: some View {
        SettingsGroup {
            SettingsRow(title: "Install updates automatically",
                        caption: hasUpdateFeed
                            ? "Downloads in the background and offers Restart to Update without closing terminals. "
                                + "Config auto-update wins if set."
                            : UpdateFeed.localBuildMessage,
                        disabled: !hasUpdateFeed) {
                SettingsSwitch(label: "Install updates automatically", isOn: $updates.installsAutomatically)
            }
            HStack {
                SettingsCaption(LosttyChannel.current.appName)
                Spacer()
                if hasUpdateFeed {
                    SettingsPillButton(title: "Check now") {
                        NSApp.sendAction(#selector(AppDelegate.checkForUpdates(_:)), to: nil, from: nil)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(Color(losttyHex: 0x0C0B0E).opacity(0.35))
            .overlay(alignment: .top) { SettingsLook.rule.frame(height: 1) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        SettingsGroup {
            SettingsRow(title: "Terminal configuration file",
                        caption: "Engine settings live in ~/.config/wex/config (Wex → Preferences…).") {
                SettingsPillButton(title: "Open file") { Ghostty.App.openConfig() }
            }
        }
    }
}

/// Whether agents build pages from the owner's templates, or design each page their own way.
/// The owner's page templates switch. A file, not a default, so agents' skills can read it:
/// while `off` exists, agents design pages their own way.
enum PageTemplates {
    static let off = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Wex/editions/orca/templates-off")

    static var on: Bool {
        get { !FileManager.default.fileExists(atPath: off.path) }
        set {
            if newValue {
                try? FileManager.default.removeItem(at: off)
            } else {
                try? FileManager.default.createDirectory(at: off.deletingLastPathComponent(), withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: off.path, contents: Data())
            }
        }
    }

    /// The line in every zone agent's brief while templates are on.
    static let brief = """
        The owner's page templates are on: for a UI design (a screen mockup), follow \
        ~/.claude/skills/artifact-templates/templates/ui-design/README.md, and list the page with \
        `wex +visual --category "UI design"`. For a VFX design (takes on one animation, such as a logo reveal or exit), \
        follow ~/.claude/skills/artifact-templates/templates/vfx-design/README.md, and list it with \
        `wex +visual --category "VFX design"`.
        """
}

/// A Monitor terminal's detail, chosen in Settings.
enum MonitorDetail: String, CaseIterable {
    case comprehensive, lean
    static let key = "WexMonitorDetail"

    var title: String { self == .lean ? "Lean" : "Comprehensive" }
}

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        SettingsView(
            observer: ObserverPreferences(defaults: UserDefaults(suiteName: "preview")!),
            font: TerminalFontPreferences(configURL: { nil }, reloadConfig: {}),
            updates: UpdatePreferences(defaults: UserDefaults(suiteName: "preview")!),
            sleep: SleepPreferences(defaults: UserDefaults(suiteName: "preview")!),
            notifications: NotificationPreferences(defaults: UserDefaults(suiteName: "preview")!, marker: nil))
    }
}
#endif
