#if os(macOS)
import AppKit
import LosttyRemote
import SwiftUI

/// A zone's settings, over the canvas: Zone Settings, Preferences and
/// Rules. Opened from the gear beside the zone's name; edits apply as
/// they're made. Which zone, page and rule are showing.
@MainActor
final class CanvasZoneSettingsModel: ObservableObject {
    enum Page: String, CaseIterable {
        case general = "Zone Settings", preferences = "Preferences", rules = "Rules"

        fileprivate var glyph: ZoneGlyph {
            switch self {
            case .general: .general
            case .preferences: .preferences
            case .rules: .rules
            }
        }
    }

    /// A rule by where it's kept: its profile, and its place there.
    struct Place: Equatable {
        let profile: ZoneRules.Profile
        let index: Int
    }

    /// The rule being written: one there, or a new one.
    enum Writing: Equatable { case new, rule(Place) }

    struct Removed: Equatable {
        let place: Place
        let text: String
    }

    /// How long a removed rule can be put back.
    static let undoSeconds: TimeInterval = 8

    weak var canvas: CanvasController?
    @Published private(set) var zone: UUID?
    /// The zone that was showing, while its page closes.
    private var leaving: UUID?
    /// Where the gear it opened from is, in the popup's own space, top left up.
    @Published private(set) var origin = CGPoint.zero
    @Published private(set) var page = Page.general
    /// The tab picked in Rules, one of the jobs.
    @Published private(set) var profile = ZoneRules.Profile.captain
    @Published private(set) var writing: Writing?
    @Published var draft = "" { didSet { if draft != oldValue { problem = nil } } }
    /// Who the rule being written is for: the tab's profile, or everyone.
    @Published var target = ZoneRules.Profile.captain
    @Published private(set) var removed: Removed?
    /// The rule just saved, which flashes.
    @Published private(set) var fresh: Place?
    @Published private(set) var problem: String?
    private var expiry: DispatchWorkItem?
    /// A click beside the page, in the popup's own space.
    var clickedOutside: (CGPoint) -> Void = { _ in }
    /// Told the name of a zone the page removed.
    var removedZone: (String) -> Void = { _ in }

    init(canvas: CanvasController?) { self.canvas = canvas }

    var current: CanvasZone? { (zone ?? leaving).flatMap { canvas?.model.zone($0) } }
    var parent: CanvasZone? { current?.parent.flatMap { canvas?.model.zone($0) } }
    /// Something typed and not saved, which a stray click mustn't lose.
    var hasDraft: Bool { writing != nil && !ZoneRules.tidy(draft).isEmpty }

    func rules(_ profile: ZoneRules.Profile) -> [String] {
        current.map { ZoneRules.shared.rules(profile, in: $0.id) } ?? []
    }

    func open(_ id: UUID, from point: CGPoint) {
        origin = point
        leaving = nil
        show(id, .general)
    }

    func close() {
        settle()
        leaving = zone
        zone = nil
    }

    /// Goes to a page, and drops what was being written or could be undone.
    func show(_ id: UUID? = nil, _ page: Page? = nil, _ profile: ZoneRules.Profile? = nil) {
        settle()
        if let id { zone = id }
        if let page { self.page = page }
        if let profile { self.profile = profile }
    }

    func update(_ change: (inout CanvasZone) -> Void) {
        guard let zone else { return }
        objectWillChange.send()
        canvas?.updateZone(zone, change)
    }

    func removeZone() {
        guard let current else { return }
        close()
        leaving = nil
        canvas?.removeZone(current.id)
        removedZone(current.shownName)
    }

    // MARK: Rules

    func write(_ what: Writing) {
        settle()
        target = profile
        if case .rule(let place) = what {
            let rules = rules(place.profile)
            draft = rules.indices.contains(place.index) ? rules[place.index] : ""
            target = place.profile
        }
        writing = what
    }

    func settle() {
        expiry?.cancel()
        writing = nil
        draft = ""
        removed = nil
        fresh = nil
        problem = nil
    }

    func save() {
        let text = ZoneRules.tidy(draft)
        guard let writing, !text.isEmpty else { return }
        var from: Place?
        if case .rule(let place) = writing { from = place }
        var next = rules(target)
        let stays = from?.profile == target
        if let same = next.firstIndex(of: text), !(stays && same == from?.index) {
            problem = "That rule is already here."
            return
        }
        let place: Place
        if let from, stays {
            guard next.indices.contains(from.index) else { return settle() }
            next[from.index] = text
            place = from
        } else {
            place = Place(profile: target, index: next.count)
            next.append(text)
        }
        guard store(next, target) else { return }
        // Moved between a profile and everyone: added there first, so a failure loses nothing.
        if let from, !stays {
            var old = rules(from.profile)
            if old.indices.contains(from.index) { old.remove(at: from.index) }
            guard store(old, from.profile) else { return }
        }
        settle()
        fresh = place
    }

    func remove(_ place: Place) {
        var next = rules(place.profile)
        guard next.indices.contains(place.index) else { return }
        let text = next.remove(at: place.index)
        guard store(next, place.profile) else { return }
        settle()
        removed = Removed(place: place, text: text)
        let expiry = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.17)) { self?.removed = nil } }
        self.expiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.undoSeconds, execute: expiry)
    }

    func undoRemove() {
        guard let removed else { return }
        var next = rules(removed.place.profile)
        let index = min(removed.place.index, next.count)
        next.insert(removed.text, at: index)
        guard store(next, removed.place.profile) else { return }
        settle()
        fresh = Place(profile: removed.place.profile, index: index)
    }

    private func store(_ rules: [String], _ profile: ZoneRules.Profile) -> Bool {
        guard let zone else { return false }
        do {
            try ZoneRules.shared.set(rules, profile, in: zone)
            return true
        } catch {
            problem = "Couldn’t save the rule. Nothing changed."
            return false
        }
    }
}

struct CanvasZoneSettings: View {
    @ObservedObject var model: CanvasZoneSettingsModel
    @ObservedObject var menu: WexMenuModel
    @ObservedObject var store = ZoneRules.shared

    var body: some View {
        GeometryReader { space in
            let size = CGSize(width: SettingsLook.width, height: min(SettingsLook.height, space.size.height - 56))
            let corner = CGPoint(x: (space.size.width - size.width) / 2, y: max((space.size.height - size.height) / 2, 44))
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { model.clickedOutside($0) }
                    .accessibilityHidden(true)
                if let zone = model.current {
                    window(zone)
                        .frame(width: size.width, height: size.height)
                        .background(SettingsLook.window)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .background(RoundedRectangle(cornerRadius: 13).fill(SettingsLook.rowSelected).padding(-1))
                        .shadow(color: .black.opacity(0.45), radius: 11, y: 8)
                        .shadow(color: .black.opacity(0.72), radius: 40, y: 30)
                        .offset(x: corner.x, y: corner.y)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Zone settings")
                }
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(SettingsLook.amber)
    }

    private func window(_ zone: CanvasZone) -> some View {
        HStack(spacing: 0) {
            sidebar(zone)
            VStack(spacing: 0) {
                Text(model.page.rawValue)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(SettingsLook.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 22)
                    .frame(height: 48)
                    .overlay(alignment: .bottom) { SettingsLook.rule.frame(height: 1) }
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch model.page {
                        case .general: ZoneGeneralPane(model: model, menu: menu, zone: zone)
                        case .preferences: ZonePreferencesPane(model: model, zone: zone)
                        case .rules: ZoneRulesPane(model: model, menu: menu, zone: zone)
                        }
                    }
                    .padding(EdgeInsets(top: 16, leading: 22, bottom: 18, trailing: 22))
                    .modifier(ZoneArrives())
                    .id("\(zone.id)\(model.page)\(model.profile)")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func sidebar(_ zone: CanvasZone) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ZoneCloseDot { model.close() }
                ForEach(0..<2, id: \.self) { _ in Circle().fill(Color(losttyHex: 0x3A3541)).frame(width: 12, height: 12) }
            }
            .frame(height: 28)
            .padding(.leading, 2)
            .padding(.bottom, 6)
            // A long name takes the space of the outer zone's, whose square stays.
            ViewThatFits(in: .horizontal) {
                path(zone, outerNamed: true).fixedSize()
                path(zone, outerNamed: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 28)
            .padding(.leading, 4)
            .padding(.bottom, 8)
            ForEach(CanvasZoneSettingsModel.Page.allCases, id: \.self) { page in
                ZoneNavItem(page: page, count: page == .rules ? ruleCount(zone) : nil, chosen: model.page == page) {
                    model.show(nil, page)
                }
                .padding(.bottom, 2)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .frame(width: SettingsLook.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(SettingsLook.sidebar)
        .overlay(alignment: .trailing) { SettingsLook.sidebarEdge.frame(width: 1) }
    }

    /// Where the zone is: "■ Wex › ■ App". The outer zone opens its own settings.
    private func path(_ zone: CanvasZone, outerNamed: Bool) -> some View {
        HStack(spacing: 1) {
            if let parent = model.parent {
                ZonePress(radius: 7, action: { model.show(parent.id) }, label: { hovering in
                    HStack(spacing: 7) {
                        ZoneSquare(zone: parent, parent: nil, size: 10)
                        if outerNamed { Text(parent.shownName).lineLimit(1).frame(maxWidth: 66).fixedSize() }
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(hovering ? SettingsLook.ink : SettingsLook.secondary)
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? SettingsLook.raised : .clear))
                    .contentShape(Rectangle())
                })
                .help("Open \(parent.shownName)’s settings")
                .accessibilityLabel("Open \(parent.shownName)’s settings")
                ZoneGlyph.right.drawn(10, width: 1.5).foregroundStyle(SettingsLook.tertiary)
            }
            HStack(spacing: 7) {
                ZoneSquare(zone: zone, parent: model.parent, size: 10)
                Text(zone.shownName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(SettingsLook.ink)
                    .lineLimit(1)
                    .help(zone.shownName)
            }
            .padding(.leading, 6)
            .frame(height: 26)
        }
    }

    /// Every rule its agents can follow: its own and the outer zone's.
    private func ruleCount(_ zone: CanvasZone) -> Int {
        [zone.id, zone.parent].compactMap { $0 }.reduce(0) { sum, id in
            sum + ZoneRules.Profile.allCases.reduce(0) { $0 + store.rules($1, in: id).count }
        }
    }
}

// MARK: - Zone Settings

private struct ZoneGeneralPane: View {
    @ObservedObject var model: CanvasZoneSettingsModel
    @ObservedObject var menu: WexMenuModel
    let zone: CanvasZone
    @State private var name: String
    @State private var folder: String
    @State private var brief: String
    @State private var keyPrefix: String
    @State private var pickedOutside = false
    @State private var showsAll = false
    @State private var showsBoundary = false

    private static let shownInside = 6

    init(model: CanvasZoneSettingsModel, menu: WexMenuModel, zone: CanvasZone) {
        self.model = model
        self.menu = menu
        self.zone = zone
        _name = State(initialValue: zone.name)
        _folder = State(initialValue: zone.folder ?? "")
        _brief = State(initialValue: zone.brief)
        _keyPrefix = State(initialValue: zone.keyPrefix ?? "")
    }

    private var parent: CanvasZone? { model.parent }
    private var isDomain: Bool { zone.parent != nil }
    private var projectFolder: String? {
        parent?.folder.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    var body: some View {
        stage
        ZoneGroup {
            ZoneRow(title: "Name") { ZoneField(label: "Name", placeholder: "Untitled", text: $name).frame(width: 230) }
            SettingsDivider()
            ZoneRow(title: "Color") {
                if let parent {
                    HStack(spacing: 8) {
                        ZoneSquare(zone: parent, parent: nil, size: 11)
                        Text("Same as \(parent.shownName)")
                    }
                    .font(.system(size: 12.5))
                    .foregroundStyle(SettingsLook.secondary)
                } else {
                    HStack(spacing: 4) {
                        ForEach(CanvasZone.Color.allCases, id: \.self) { color in
                            ZoneSwatch(color: color, chosen: zone.color == color) { model.update { $0.color = color } }
                        }
                    }
                }
            }
            SettingsDivider()
            ZoneRow(title: isDomain ? "Subfolder" : "Folder", caption: folderNote.text, isWarning: folderNote.isWarning) {
                HStack(spacing: 6) {
                    ZoneField(label: "Folder", placeholder: isDomain ? "In the project’s folder" : "None", text: $folder)
                        .frame(width: isDomain ? 170 : 178)
                    ZonePill(title: "Choose…", action: choose)
                }
                .disabled(isDomain && projectFolder == nil)
                .opacity(isDomain && projectFolder == nil ? 0.45 : 1)
            }
            if !isDomain {
                SettingsDivider()
                ZoneRow(title: "Ticket key prefix", caption: "\(zone.ticketPrefix)-1, \(zone.ticketPrefix)-2…") {
                    ZoneField(label: "Ticket key prefix", placeholder: CanvasZone.defaultTicketPrefix(name), text: $keyPrefix)
                        .frame(width: 80)
                }
            }
        }
        ZoneGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text("Brief").font(.system(size: 13, weight: .medium)).foregroundStyle(SettingsLook.ink)
                ZoneField(label: "Brief", placeholder: "What’s true on your desk, like “test Stripe in test mode only”",
                          text: $brief, lines: 2...6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        ZoneGroup { boundary }
        ZoneGroup {
            ZoneRow(title: "Remove zone", caption: removal) {
                ZonePill(title: "Remove Zone", kind: .red) { model.removeZone() }
            }
        }
        .onChange(of: name) { _, value in model.update { $0.name = value } }
        .onChange(of: brief) { _, value in model.update { $0.brief = value } }
        .onChange(of: folder) { _, value in
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            model.update { $0.folder = trimmed.isEmpty ? nil : trimmed }
        }
        .onChange(of: keyPrefix) { _, value in
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            model.update { $0.keyPrefix = trimmed.isEmpty ? nil : trimmed }
        }
    }

    /// The zone as the canvas draws it, with what's in it.
    private var stage: some View {
        let style = WexCanvas.ZoneStyle(color: parent?.color ?? zone.color, sub: isDomain)
        let inside = inside
        let few = showsAll || inside.count <= Self.shownInside ? inside : Array(inside.prefix(Self.shownInside - 1))
        return SettingsStage(dot: Color(losttyHex: 0x201D25), spacing: 14, fill: Color(losttyHex: 0x0C0B0E), radius: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                ForEach(Array(few.enumerated()), id: \.offset) { _, name in ZoneTile(text: name) }
                if few.count < inside.count {
                    ZonePress(radius: 6, action: { showsAll = true }, label: { hovering in
                        ZoneTile(text: "+\(inside.count - few.count) more", ink: hovering ? SettingsLook.ink : SettingsLook.secondary,
                                 fill: hovering ? SettingsLook.rowHover : ZoneTile.fill)
                    })
                }
                if inside.isEmpty { SettingsCaption("Nothing here yet.").frame(height: 26) }
            }
            .padding(11 + style.borderWidth)
            .background(RoundedRectangle(cornerRadius: style.radius, style: .circular).fill(Color(nsColor: style.fill)))
            .overlay(RoundedRectangle(cornerRadius: style.radius, style: .circular)
                .strokeBorder(Color(nsColor: style.border), lineWidth: style.borderWidth))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) {
                    ZoneSquare(zone: zone, parent: parent, size: 11)
                    Text(zone.shownName).lineLimit(1)
                }
                .font(.system(size: style.labelSize, weight: .semibold))
                .foregroundStyle(SettingsLook.ink)
                .frame(height: 26)
                .padding(.trailing, 116)
                .offset(x: style.borderWidth + 4, y: style.borderWidth - 30)
            }
            .padding(EdgeInsets(top: 46, leading: 16, bottom: 16, trailing: 16))
        }
        .overlay(alignment: .topTrailing) {
            ZonePill(title: "Zoom to Zone") {
                let id = zone.id
                model.close()
                model.canvas?.zoomToZone(id)
            }
            .padding(.top, 8)
            .padding(.trailing, 10)
        }
    }

    /// The names of what's in the zone and the zones inside it.
    private var inside: [String] {
        guard let canvas = model.canvas else { return [] }
        let zones = Set([zone.id] + canvas.model.zones.filter { $0.parent == zone.id }.map(\.id))
        let tickets = canvas.ticketPanels.keys.filter { id in
            canvas.model.card(id).flatMap { canvas.model.zone(for: $0.frame) }.map(zones.contains) == true
        }
        return menu.snapshot.panes.filter { $0.zone.map(zones.contains) == true }.map(\.name) + tickets.map { _ in "Tickets" }
    }

    private var folderNote: (text: String, isWarning: Bool) {
        if isDomain, projectFolder == nil { return ("Set \(parent?.shownName ?? "the outer zone")’s folder first.", false) }
        if pickedOutside, let projectFolder { return ("Pick a folder inside \(projectFolder).", true) }
        return ("New terminals start here.", false)
    }

    private var removal: String {
        model.canvas?.model.zones.contains { $0.parent == zone.id } == true
            ? "The zones in it go too. Terminals stay. You can undo." : "Its terminals stay. You can undo."
    }

    private var boundary: some View {
        VStack(spacing: 0) {
            ZonePress(radius: 9, inset: true, action: { withAnimation(.easeOut(duration: 0.17)) { showsBoundary.toggle() } }, label: { hovering in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Boundary").font(.system(size: 13, weight: .medium)).foregroundStyle(SettingsLook.ink)
                        SettingsCaption("Agents here message only agents in \((parent ?? zone).shownName)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ZoneGlyph.right.drawn(11, width: 2.2)
                        .foregroundStyle(SettingsLook.secondary)
                        .rotationEffect(.degrees(showsBoundary ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 9).fill(hovering ? SettingsLook.rowHover : .clear).padding(1))
                .contentShape(Rectangle())
            })
            .accessibilityValue(showsBoundary ? "Open" : "Closed")
            if showsBoundary {
                SettingsCaption((isDomain ? "" : "Its inner zones are included. ") + "This covers Wex’s own channels only. It doesn’t cover "
                    + "tmux (any process can still run tmux -L lostty send-keys) or anything outside Wex.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 0, leading: 14, bottom: 12, trailing: 14))
            }
        }
    }

    /// A project picks any folder, kept with a tilde; a domain picks one in
    /// its project's folder, kept relative to it.
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        let start = isDomain ? projectFolder : folder.isEmpty ? nil : folder
        if let start { panel.directoryURL = URL(fileURLWithPath: (start as NSString).expandingTildeInPath) }
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        guard isDomain else {
            folder = (path as NSString).abbreviatingWithTildeInPath
            return
        }
        guard let projectFolder, let sub = CanvasModel.subfolder(path, of: projectFolder) else {
            pickedOutside = true
            return
        }
        pickedOutside = false
        folder = sub
    }
}

// MARK: - Preferences

private struct ZonePreferencesPane: View {
    @ObservedObject var model: CanvasZoneSettingsModel
    let zone: CanvasZone

    private var parent: CanvasZone? { model.parent }

    var body: some View {
        ZoneGroup {
            ZoneRow(title: "New terminals start as") {
                HStack(spacing: 6) {
                    SettingsMenu(label: "Agent", sections: [agents], selection: Binding(
                        get: { zone.startsWith ?? parent?.startsWith ?? TerminalAgent.claude.rawValue },
                        set: { agent in model.update { $0.startsWith = agent } }), minWidth: 86)
                    SettingsMenu(label: "Job", sections: [Self.jobs], selection: Binding(
                        get: { zone.startsJob ?? parent?.startsJob ?? ZoneRules.Profile.feature.rawValue },
                        set: { job in model.update { $0.startsJob = job } }), minWidth: 92)
                }
            }
            SettingsDivider()
            ZoneRow(title: "Put idle Claude to sleep") {
                SettingsMenu(label: "Put idle Claude to sleep", sections: [sleeps], selection: Binding(
                    get: { zone.sleepMinutes }, set: { minutes in model.update { $0.sleepMinutes = minutes } }), minWidth: 150)
            }
            SettingsDivider()
            ZoneRow(title: "Mute this zone", caption: "Approval prompts still show.") {
                if let parent, parent.muted == true {
                    locked("On", parent)
                } else {
                    SettingsSwitch(label: "Mute this zone", isOn: Binding(
                        get: { zone.muted == true }, set: { on in model.update { $0.muted = on ? true : nil } }))
                }
            }
        }
        ZoneHeading { Text("Tickets") }
        ZoneGroup {
            ZoneRow(title: "Start tickets automatically") {
                if let parent {
                    locked(parent.autoStart == true ? "On" : "Off", parent)
                } else {
                    SettingsSwitch(label: "Start tickets automatically", isOn: Binding(
                        get: { zone.autoStart == true }, set: { on in model.update { $0.autoStart = on } }))
                }
            }
            SettingsDivider()
            ZoneRow(title: "Manager") {
                let project = parent ?? zone
                let terminals = model.canvas?.projectTerminals(of: project.id) ?? []
                if let parent {
                    locked(terminals.first { $0.pane == project.manager }?.title ?? "None", parent)
                } else {
                    SettingsMenu(
                        label: "Manager",
                        sections: [[(UUID?.none, "None")] + terminals.map { (UUID?.some($0.pane), $0.title) }],
                        // A manager that's left the project shows as None until another's picked.
                        selection: Binding(
                            get: { terminals.contains { $0.pane == zone.manager } ? zone.manager : nil },
                            set: { pane in model.update { $0.manager = pane } }),
                        minWidth: 110)
                }
            }
        }
    }

    private var agents: [(value: String, title: String)] {
        TerminalAgent.allCases.map { ($0.rawValue, $0.name) } + [(CanvasZone.shell, "Shell")]
    }

    private static let jobs: [(value: String, title: String)] = [(CanvasZone.noJob, "None")]
        + ["Feature", "Installer", "Monitor"].map { ($0, $0) }

    private var sleeps: [(value: Int?, title: String)] {
        [(nil, "Same as \(parent?.sleepMinutes == nil ? "Settings" : parent?.shownName ?? "Settings")")]
            + SleepPreferences.choices.map { ($0, $0 == 0 ? "Never" : "After \($0) minutes") }
    }

    /// Set in the outer zone, for all the zones in it.
    private func locked(_ value: String, _ parent: CanvasZone) -> some View {
        HStack(spacing: 8) {
            Text(value).font(.system(size: 12.5)).foregroundStyle(SettingsLook.secondary).lineLimit(1)
            ZonePill(title: "Open \(parent.shownName)", quiet: true) { model.show(parent.id) }
        }
    }
}

// MARK: - Rules

private struct ZoneRulesPane: View {
    @ObservedObject var model: CanvasZoneSettingsModel
    @ObservedObject var menu: WexMenuModel
    @ObservedObject var store = ZoneRules.shared
    let zone: CanvasZone

    private static let shownReaders = 2

    var body: some View {
        let own = store.rules(model.profile, in: zone.id)
        let everyone = store.rules(.everyone, in: zone.id)
        ZoneSegments {
            ForEach(ZoneRules.Profile.jobs) { profile in
                ZoneSegment(title: profile.rawValue, count: count(profile), chosen: model.profile == profile, fills: true) {
                    model.show(nil, nil, profile)
                }
            }
        }
        ZoneGroup {
            if own.isEmpty, model.writing != .new, model.removed?.place.profile != model.profile {
                empty
            } else {
                rows(own, model.profile)
                if !own.isEmpty || model.removed?.place.profile == model.profile { SettingsDivider() }
                if model.writing == .new {
                    ZoneRuleEditor(model: model, action: "Add rule")
                } else {
                    ZoneAddRule(profile: model.profile) { model.write(.new) }
                }
            }
        }
        if model.writing == nil, let problem = model.problem {
            Text(problem).font(.system(size: 11.5)).foregroundStyle(ZonePill.red).padding(.horizontal, 2)
        }
        if !everyone.isEmpty || model.removed?.place.profile == .everyone {
            ZoneHeading { Text("Everyone") }
            ZoneGroup { rows(everyone, .everyone) }
        }
        if let parent = model.parent {
            let outer = store.rules(model.profile, in: parent.id) + store.rules(.everyone, in: parent.id)
            if !outer.isEmpty {
                ZoneHeading {
                    ZoneSquare(zone: parent, parent: nil, size: 9)
                    Text("From \(parent.shownName)")
                    Spacer()
                    ZoneTextButton(title: "Change in \(parent.shownName)") { model.show(parent.id, .rules) }
                }
                ZoneGroup {
                    ForEach(Array(outer.enumerated()), id: \.offset) { index, rule in
                        if index > 0 { SettingsDivider() }
                        ZoneRuleText(rule, ink: SettingsLook.secondary).padding(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 8))
                    }
                }
            }
        }
        readers
        if zone.parent == nil {
            SettingsCaption("Zones inside \(zone.shownName) follow these too.").padding(.horizontal, 2)
        }
    }

    @ViewBuilder
    private func rows(_ rules: [String], _ profile: ZoneRules.Profile) -> some View {
        let gone = model.removed.flatMap { $0.place.profile == profile ? min($0.place.index, rules.count) : nil }
        ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
            let place = CanvasZoneSettingsModel.Place(profile: profile, index: index)
            if gone == index {
                ZoneRemovedRule { model.undoRemove() }
                SettingsDivider()
            }
            if model.writing == .rule(place) {
                ZoneRuleEditor(model: model, action: "Save")
            } else {
                ZoneRuleRow(text: rule, isFresh: model.fresh == place, edit: { model.write(.rule(place)) }, remove: { model.remove(place) })
            }
            if index < rules.count - 1 || gone == rules.count { SettingsDivider() }
        }
        if gone == rules.count { ZoneRemovedRule { model.undoRemove() } }
    }

    /// All the rules a profile here follows.
    private func count(_ profile: ZoneRules.Profile) -> Int {
        store.rules(profile, in: zone.id).count + store.alsoFollows(profile, in: zone.id, parent: zone.parent).count
    }

    private var empty: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Capsule().frame(height: 5)
                Capsule().frame(width: 116, height: 5)
            }
            .foregroundStyle(Color(losttyHex: 0x37313F))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 210)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(losttyHex: 0x16131B)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(losttyHex: 0x4A4453), style: StrokeStyle(dash: [3, 3])))
            .padding(.bottom, 13)
            .accessibilityHidden(true)
            Text("No rules just for \(model.profile.rawValue) yet")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SettingsLook.ink)
                .padding(.bottom, 12)
            ZonePill(title: "Add a rule", kind: .go) { model.write(.new) }
        }
        .padding(EdgeInsets(top: 22, leading: 20, bottom: 20, trailing: 20))
        .frame(maxWidth: .infinity)
        .background(SettingsStage(dot: Color(losttyHex: 0x2A2631), spacing: 14, fill: Color(losttyHex: 0x16131B), radius: 10) {
            Color.clear.frame(maxHeight: .infinity)
        })
    }

    /// The agents here that follow this tab's rules.
    private var readers: some View {
        let zones = Set([zone.id] + (model.canvas?.model.zones.filter { $0.parent == zone.id }.map(\.id) ?? []))
        let names = menu.snapshot.panes.filter { pane in
            !pane.isShell && pane.zone.map(zones.contains) == true && ZoneRules.Profile.of(pane.job) == model.profile
        }.map(\.name)
        let rest = names.dropFirst(Self.shownReaders)
        return HStack(spacing: 6) {
            if names.isEmpty {
                SettingsCaption("No \(model.profile.rawValue) here now. The next one reads these.")
            } else {
                SettingsCaption("Read by").fixedSize()
                ForEach(Array(names.prefix(Self.shownReaders).enumerated()), id: \.offset) { _, name in reader(name).help(name) }
                if !rest.isEmpty { reader("\(rest.count) more").fixedSize().help(rest.joined(separator: "\n")) }
            }
        }
        .frame(minHeight: 23)
        .padding(.horizontal, 2)
    }

    private func reader(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 11))
            .foregroundStyle(WexTheme.terminalForeground)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 23)
            .background(RoundedRectangle(cornerRadius: 6).fill(ZoneTile.fill))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SettingsLook.line))
    }
}

private struct ZoneRuleText: View {
    let text: String
    let ink: Color

    init(_ text: String, ink: Color = Color(losttyHex: 0xE2DDE7)) {
        self.text = text
        self.ink = ink
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(ink)
            .lineSpacing(3.75)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
    }
}

private struct ZoneRuleRow: View {
    let text: String
    let isFresh: Bool
    let edit: () -> Void
    let remove: () -> Void
    @State private var hovering = false
    @State private var flash = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZoneRuleText(text)
            HStack(spacing: 2) {
                icon(.edit, "Edit rule", SettingsLook.ink, SettingsLook.ink.opacity(0.1), edit)
                icon(.remove, "Remove rule", ZonePill.red, Color(losttyHex: 0xE5484D).opacity(0.18), remove)
            }
            .opacity(hovering ? 1 : 0)
            .padding(.vertical, -3)
        }
        .padding(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 8))
        .background {
            // The row around the words, which can be selected, edits it too.
            Button(action: edit) { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(RowPress(hovering: hovering))
                .accessibilityHidden(true)
        }
        .background(SettingsLook.amber.opacity(flash ? 0.2 : 0))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onAppear(perform: light)
        .onChange(of: isFresh) { light() }
        .accessibilityElement(children: .contain)
    }

    private struct RowPress: ButtonStyle {
        let hovering: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label.background(configuration.isPressed ? SettingsLook.rowSelected
                : hovering ? SettingsLook.rowHover : .clear)
        }
    }

    private func light() {
        guard isFresh else { return }
        flash = true
        withAnimation(.easeOut(duration: 1.1).delay(0.5)) { flash = false }
    }

    private func icon(_ glyph: ZoneGlyph, _ label: String, _ lit: Color, _ tile: Color, _ action: @escaping () -> Void) -> some View {
        ZonePress(radius: 6, action: action, label: { hovering in
            glyph.drawn(14, width: 1.4)
                .foregroundStyle(hovering ? lit : SettingsLook.secondary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? tile : .clear))
                .contentShape(Rectangle())
        })
        .help(label == "Edit rule" ? "Edit" : "Remove")
        .accessibilityLabel(label)
    }
}

private struct ZoneRemovedRule: View {
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("Rule removed").font(.system(size: 12.5)).foregroundStyle(SettingsLook.secondary)
            Spacer()
            ZonePill(title: "Undo", action: undo)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 42)
        .modifier(ZoneArrives())
    }
}

private struct ZoneRuleEditor: View {
    @ObservedObject var model: CanvasZoneSettingsModel
    let action: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Such as: ask me before you pause a build", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsLook.ink)
                .lineSpacing(3)
                .lineLimit(2...8)
                .focused($focused)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 6).fill(SettingsLook.field))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? SettingsLook.amber.opacity(0.65) : SettingsLook.line))
                .accessibilityLabel("Rule")
            if let problem = model.problem {
                Text(problem).font(.system(size: 11.5)).foregroundStyle(ZonePill.red)
            }
            HStack(spacing: 6) {
                Text("For").font(.system(size: 12)).foregroundStyle(SettingsLook.secondary).padding(.trailing, 2)
                ZoneSegments {
                    ForEach([model.profile, .everyone]) { profile in
                        ZoneSegment(title: profile.rawValue, chosen: model.target == profile) { model.target = profile }
                    }
                }
                .fixedSize()
                Spacer()
                ZonePill(title: "Cancel", kind: .bare) { model.settle() }
                ZonePill(title: action, kind: .go) { model.save() }
                    .disabled(ZoneRules.tidy(model.draft).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color(losttyHex: 0x201C26)).padding(1))
        .modifier(ZoneArrives())
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

private struct ZoneAddRule: View {
    let profile: ZoneRules.Profile
    let action: () -> Void

    var body: some View {
        ZonePress(radius: 9, inset: true, action: action, label: { hovering in
            HStack(spacing: 9) {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(SettingsLook.amber)
                    .frame(width: 17)
                    .scaleEffect(hovering ? 1.2 : 1)
                Text("Add a rule for \(profile.rawValue)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(hovering ? SettingsLook.amberBright : SettingsLook.ink)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                .fill(hovering ? SettingsLook.rowHover : .clear).padding([.horizontal, .bottom], 1))
            .contentShape(Rectangle())
        })
    }
}

// MARK: - Parts

/// Draft A's own drawings, in the box each was drawn in.
enum ZoneGlyph {
    case gear, general, preferences, rules, edit, remove, right

    var side: CGFloat {
        switch self {
        case .gear: 20
        case .right: 10
        default: 16
        }
    }

    var path: Path {
        switch self {
        case .gear:
            OrcaSVG.path("M12.6 10a2.6 2.6 0 1 1 -5.2 0a2.6 2.6 0 1 1 5.2 0zM8.6 2.5h2.8l.5 2.1 1.6.9 2.1-.6 1.4 2.4-1.6 1.5v2.4l1.6 1.5"
                + "-1.4 2.4-2.1-.6-1.6.9-.5 2.1H8.6l-.5-2.1-1.6-.9-2.1.6L3 12.7l1.6-1.5V8.8L3 7.3l1.4-2.4 2.1.6 1.6-.9z")
        case .general:
            Path { path in
                path.addRoundedRect(in: CGRect(x: 2, y: 3, width: 12, height: 10), cornerSize: CGSize(width: 2.5, height: 2.5))
                path.addRoundedRect(in: CGRect(x: 4.6, y: 5.6, width: 3, height: 2.6), cornerSize: CGSize(width: 0.6, height: 0.6))
                path.addRoundedRect(in: CGRect(x: 9, y: 7.8, width: 2.8, height: 2.6), cornerSize: CGSize(width: 0.6, height: 0.6))
            }
        case .preferences:
            OrcaSVG.path("M2 5h5M11.5 5H14M2 11h2.5M9 11h5M11.2 5a2 2 0 1 1 -4 0a2 2 0 1 1 4 0zM8.7 11a2 2 0 1 1 -4 0a2 2 0 1 1 4 0z")
        case .rules:
            OrcaSVG.path("M6.5 4H14M6.5 8H14M6.5 12H14M2 4l.9.9L4.5 3.2M2 8l.9.9 1.6-1.7M2 12l.9.9 1.6-1.7")
        case .edit:
            OrcaSVG.path("M3 13l.6-2.7L10.8 3a1.5 1.5 0 0 1 2.1 2.1l-7.2 7.3z")
        case .remove:
            OrcaSVG.path("M3 4.5h10M6.5 4.3V3h3v1.3M4.4 4.5l.6 8.5h6l.6-8.5M7 7v3.6M9 7v3.6")
        case .right:
            OrcaSVG.path("M3.5 2l3 3-3 3")
        }
    }

    /// `points` a side, its line `width` in the drawing's own box.
    @MainActor
    func drawn(_ points: CGFloat, width: CGFloat = 1.5) -> some View {
        OrcaGlyph(path: path, box: CGRect(x: 0, y: 0, width: side, height: side))
            .stroke(style: StrokeStyle(lineWidth: width * points / side, lineCap: .round, lineJoin: .round))
            .frame(width: points, height: points)
    }
}

/// A button with its hover, press, hand, haptic and keyboard ring; `label`
/// draws it for the hover.
private struct ZonePress<Label: View>: View {
    let radius: CGFloat
    /// The ring inside its edge, for a row that fills its box.
    var inset = false
    let action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button {
            settingsHaptic()
            action()
        } label: { label(hovering) }
            .buttonStyle(SettingsPress())
            .focused($focused)
            .focusEffectDisabled()
            .overlay(RoundedRectangle(cornerRadius: inset ? radius : radius + 2)
                .strokeBorder(SettingsLook.amber.opacity(focused ? 0.75 : 0), lineWidth: 2)
                .padding(inset ? 0 : -3)
                .allowsHitTesting(false))
            .animation(.easeOut(duration: 0.12), value: hovering)
            .settingsPointer($hovering)
    }
}

/// Fades up into place, as each page and row does.
private struct ZoneArrives: ViewModifier {
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(here ? 1 : 0)
            .offset(y: here || reduceMotion ? 0 : 3)
            .onAppear { withAnimation(.easeOut(duration: 0.17)) { here = true } }
    }
}

private struct ZoneCloseDot: View {
    let close: () -> Void

    var body: some View {
        ZonePress(radius: 6, action: close, label: { hovering in
            Circle()
                .fill(Color(losttyHex: 0xFF5F57))
                .brightness(hovering ? 0.08 : 0)
                .frame(width: 12, height: 12)
                // A click a little off the dot still lands on it.
                .contentShape(Rectangle().inset(by: -4))
        })
        .help("Close")
        .accessibilityLabel("Close")
    }
}

private struct ZoneNavItem: View {
    let page: CanvasZoneSettingsModel.Page
    let count: Int?
    let chosen: Bool
    let pick: () -> Void

    var body: some View {
        ZonePress(radius: 8, action: pick, label: { hovering in
            HStack(spacing: 9) {
                page.glyph.drawn(16)
                    .foregroundStyle(chosen ? SettingsLook.amber : hovering ? SettingsLook.ink : SettingsLook.secondary)
                Text(page.rawValue)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(chosen || hovering ? SettingsLook.ink : SettingsLook.secondary)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)").font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(SettingsLook.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(chosen ? SettingsLook.rowSelected : hovering ? SettingsLook.rowHover : .clear))
            .contentShape(Rectangle())
        })
        .accessibilityLabel(count.map { "\(page.rawValue), \($0)" } ?? page.rawValue)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A box of rows, whose highlights keep to its corners.
private struct ZoneGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        SettingsGroup { VStack(spacing: 0) { content }.clipShape(RoundedRectangle(cornerRadius: 10)) }
    }
}

private struct ZoneRow<Control: View>: View {
    let title: String
    var caption: String?
    var isWarning = false
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(SettingsLook.ink)
                if let caption {
                    Text(caption)
                        .font(.system(size: 11.5))
                        .foregroundStyle(isWarning ? ZonePill.red : SettingsLook.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.layoutPriority(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 46)
        .accessibilityElement(children: .contain)
    }
}

private struct ZoneSquare: View {
    let zone: CanvasZone
    let parent: CanvasZone?
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3)
            .fill(parent.map { WexTheme.subZoneSquare($0.color) } ?? WexTheme.zone(zone.color))
            .frame(width: size, height: size)
            .animation(.easeOut(duration: 0.2), value: zone.color)
    }
}

private struct ZoneTile: View {
    static let fill = Color(losttyHex: 0x18151D)

    let text: String
    var ink = SettingsLook.ink
    var fill = Self.fill

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(ink)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SettingsLook.line))
            .help(text)
    }
}

private struct ZoneField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 1...1
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let isBox = lines.upperBound > 1
        TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(SettingsLook.muted), axis: isBox ? .vertical : .horizontal)
            .textFieldStyle(.plain)
            .font(.system(size: isBox ? 12.5 : 13))
            .foregroundStyle(SettingsLook.ink)
            .lineLimit(isBox ? lines : 1...1)
            .lineSpacing(isBox ? 3 : 0)
            .focused($focused)
            .padding(.horizontal, isBox ? 10 : 9)
            .padding(.vertical, isBox ? 8 : 0)
            .frame(minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(hovering && !focused ? Color(losttyHex: 0x18161C) : SettingsLook.field))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? SettingsLook.amber.opacity(0.65) : SettingsLook.line))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: focused)
            .accessibilityLabel(label)
    }
}

private struct ZoneSwatch: View {
    let color: CanvasZone.Color
    let chosen: Bool
    let pick: () -> Void

    var body: some View {
        ZonePress(radius: 12, action: pick, label: { hovering in
            Circle()
                .fill(WexTheme.zone(color))
                .frame(width: 16, height: 16)
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(WexTheme.zone(color), lineWidth: chosen ? 1.5 : 0))
                .scaleEffect(hovering ? 1.14 : 1)
                .contentShape(Circle())
        })
        .help(color.rawValue.capitalized)
        .accessibilityLabel(color.rawValue.capitalized)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The page's buttons: plain, amber (Save), red (Remove) and bare (Cancel).
private struct ZonePill: View {
    enum Kind { case plain, go, red, bare }

    static let red = Color(losttyHex: 0xF2777B)
    private static let danger = Color(losttyHex: 0xE5484D)

    let title: String
    var kind = Kind.plain
    /// Its words dimmed, beside a value it can't change.
    var quiet = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        ZonePress(radius: 7, action: action, label: { hovering in
            Text(title)
                .font(.system(size: 12, weight: kind == .go ? .semibold : .medium))
                .foregroundStyle(ink(hovering))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(fill(hovering)))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(line(hovering)))
                .contentShape(Rectangle())
        })
    }

    private func ink(_ hovering: Bool) -> Color {
        switch kind {
        case .plain: quiet && !hovering ? SettingsLook.secondary : SettingsLook.ink
        case .go: Color(losttyHex: isEnabled ? 0x1A1300 : 0x8D7A4E)
        case .red: Self.red
        case .bare: hovering ? SettingsLook.ink : SettingsLook.secondary
        }
    }

    private func fill(_ hovering: Bool) -> Color {
        switch kind {
        case .plain: hovering ? Color(losttyHex: 0x2B2632) : SettingsLook.raised
        case .go: !isEnabled ? Color(losttyHex: 0x3A3325) : hovering ? SettingsLook.amberBright : SettingsLook.amber
        case .red: hovering ? Self.danger.opacity(0.16) : SettingsLook.raised
        case .bare: hovering ? SettingsLook.rowHover : .clear
        }
    }

    private func line(_ hovering: Bool) -> Color {
        switch kind {
        case .plain: hovering ? SettingsLook.ruleStrong : SettingsLook.line
        case .red: hovering ? Self.danger.opacity(0.4) : SettingsLook.line
        case .go, .bare: .clear
        }
    }
}

private struct ZoneTextButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        ZonePress(radius: 6, action: action, label: { hovering in
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? SettingsLook.ink : SettingsLook.secondary)
                .padding(.horizontal, 6)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? SettingsLook.raised : .clear))
                .contentShape(Rectangle())
        })
    }
}

private struct ZoneSegments<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 8).fill(SettingsLook.well))
    }
}

private struct ZoneSegment: View {
    let title: String
    var count: Int?
    let chosen: Bool
    var fills = false
    let pick: () -> Void

    var body: some View {
        ZonePress(radius: 6, action: pick, label: { hovering in
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 12, weight: chosen ? .medium : .regular))
                    .foregroundStyle(chosen ? .white : Color(losttyHex: 0xBEB7C7))
                if let count {
                    Text("\(count)").font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(chosen ? SettingsLook.amber : SettingsLook.tertiary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(maxWidth: fills ? .infinity : nil)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(chosen ? SettingsLook.chosen : hovering ? Color.white.opacity(0.06) : .clear))
            .contentShape(Rectangle())
        })
        .accessibilityLabel(count.map { "\(title), \($0) rules" } ?? title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct ZoneHeading<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 7) { content }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(SettingsLook.secondary)
            .padding(.horizontal, 2)
            .padding(.top, 4)
            .padding(.bottom, -6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// "App zone removed", with Undo, at the foot of the canvas.
private struct ZoneRemovedToast: View {
    let name: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text("\(name) zone removed").font(.system(size: 13, weight: .medium)).foregroundStyle(SettingsLook.ink).lineLimit(1)
            ZonePill(title: "Undo", action: undo)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 11).fill(SettingsLook.raised))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color(losttyHex: 0x3A3541)))
        .shadow(color: .black.opacity(0.55), radius: 15, y: 12)
        .padding(EdgeInsets(top: 20, leading: 32, bottom: 44, trailing: 32))
        .modifier(ZoneArrives())
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Over the canvas

/// Holds the settings page over the canvas window, which stays still and
/// takes no keys behind it.
final class CanvasZoneSettingsPopup: NSView {
    let model: CanvasZoneSettingsModel
    private let list: WexMenuModel
    private var host: NSView?
    private var watch: Any?
    /// The page on its way back into the gear.
    private var closing: NSView?
    private static let closingTime: TimeInterval = 0.2
    private var toast: NSView?
    private var toastEnd: DispatchWorkItem?
    private var undoWatch: Any?
    /// Told which zone's page is open, nil once closed.
    var shows: (UUID?) -> Void = { _ in }

    init(canvas: CanvasController, list: WexMenuModel) {
        model = CanvasZoneSettingsModel(canvas: canvas)
        self.list = list
        super.init(frame: .zero)
        isHidden = true
        model.clickedOutside = { [weak self] in self?.clickedOutside($0) }
        model.removedZone = { [weak self] in self?.offerUndo($0) }
        watch = model.$zone.removeDuplicates().dropFirst().sink { [weak self] zone in self?.zoneChanged(zone) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    var isOpen: Bool { host != nil }

    /// Opens zone `id`'s page, growing out of `source`.
    func open(_ id: UUID, from source: NSView) {
        guard !isOpen else { return }
        closing?.removeFromSuperview()
        closing = nil
        dropToast()
        list.refresh()
        model.open(id, from: convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), from: source))
    }

    /// Whether the open page, or its Undo message, takes a click at `point`, in the window.
    func covers(_ point: NSPoint) -> Bool {
        guard !isHidden, let superview else { return false }
        return hitTest(superview.convert(point, from: nil)) != nil
    }

    /// A click beside the page closes it, or on another zone's gear goes to
    /// that zone. A rule half written stays put.
    private func clickedOutside(_ point: CGPoint) {
        guard !model.hasDraft else { return }
        let zone = model.zone
        model.close()
        guard let gear = model.canvas?.surface.zones.gear(at: convert(point, to: nil)), gear.id != zone else { return }
        open(gear.id, from: gear.view)
    }

    /// Whether a key is the page's: Esc drops the rule being written, else
    /// closes the page; Return, with ⌘ or without, saves the rule.
    func takes(_ event: NSEvent) -> Bool {
        let text = window?.firstResponder as? NSTextView
        guard isOpen, text?.hasMarkedText() != true else { return false }
        switch event.keyCode {
        case 53:
            if model.writing != nil { model.settle() } else { model.close() }
        case 36, 76:
            guard model.writing != nil, text != nil else { return false }
            model.save()
        default:
            return false
        }
        return true
    }

    private func zoneChanged(_ zone: UUID?) {
        shows(zone)
        guard let zone, model.canvas?.model.zone(zone) != nil else { return hide() }
        guard host == nil else { return }
        let host = FirstClick(rootView: CanvasZoneSettings(model: model, menu: list))
        host.sizingOptions = []
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        self.host = host
        isHidden = false
        (window as? CanvasWindow)?.shield = self
        NSCursor.arrow.set()
        window?.invalidateCursorRects(for: self)
        window?.makeFirstResponder(host)
        grow(host, open: true)
    }

    /// The page grows out of the gear, and goes back into it. The layer is
    /// scaled, not the views: AppKit's text boxes and scroll views would round
    /// their places at the small size, and keep them.
    private func grow(_ page: NSView, open: Bool) {
        page.wantsLayer = true
        guard let layer = page.layer else { return }
        let center = model.origin
        let small = CATransform3DTranslate(
            CATransform3DScale(CATransform3DMakeTranslation(center.x, center.y, 0), 0.06, 0.06, 1), -center.x, -center.y, 0)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = open ? small : CATransform3DIdentity
        scale.toValue = open ? CATransform3DIdentity : small
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = open ? [0, 1, 1] : [1, 1, 0]
        fade.keyTimes = open ? [0, 0.35, 1] : [0, 0.65, 1]
        let both = CAAnimationGroup()
        both.animations = still ? [fade] : [scale, fade]
        both.duration = open ? 0.34 : Self.closingTime
        both.timingFunction = open ? CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.3, 1) : CAMediaTimingFunction(name: .easeIn)
        both.isRemovedOnCompletion = open
        both.fillMode = .forwards
        layer.add(both, forKey: "grow")
    }

    private func hide() {
        guard let old = host else { return }
        host = nil
        (window as? CanvasWindow)?.shield = nil
        // The terminal gets the keys back.
        window?.makeFirstResponder(model.canvas?.focusedCard?.focusedSurface)
        closing = old
        window?.invalidateCursorRects(for: self)
        grow(old, open: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closingTime) { [weak self] in
            guard let self, self.closing === old else { return }
            old.removeFromSuperview()
            self.closing = nil
            self.isHidden = self.toast == nil
        }
    }

    // MARK: Undo a removed zone

    private static let removal = "Remove Zone"
    private var undoer: UndoManager? { (NSApp.delegate as? AppDelegate)?.undoManager }

    /// Undo at the foot of the canvas, for as long as it would undo this.
    private func offerUndo(_ name: String) {
        dropToast()
        guard let undoer, undoer.undoActionName == Self.removal else { return }
        let toast = FirstClick(rootView: ZoneRemovedToast(name: name) { [weak self] in
            self?.dropToast()
            if undoer.undoActionName == Self.removal { undoer.undo() }
        })
        self.toast = toast
        addSubview(toast)
        isHidden = false
        placeToast()
        let end = DispatchWorkItem { [weak self] in self?.dropToast() }
        toastEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + CanvasZoneSettingsModel.undoSeconds, execute: end)
        undoWatch = NotificationCenter.default.publisher(for: .NSUndoManagerCheckpoint, object: undoer)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in if undoer.undoActionName != Self.removal { self?.dropToast() } }
    }

    private func dropToast() {
        toastEnd?.cancel()
        undoWatch = nil
        toast?.removeFromSuperview()
        toast = nil
        if host == nil, closing == nil { isHidden = true }
    }

    private func placeToast() {
        guard let toast else { return }
        let size = toast.fittingSize
        let canvas = model.canvas?.surface.convert(model.canvas?.surface.bounds ?? .zero, to: self) ?? bounds
        toast.frame = CGRect(x: canvas.midX - size.width / 2, y: bounds.height - size.height, width: size.width, height: size.height)
    }

    override func layout() {
        super.layout()
        placeToast()
    }

    /// Closed, only the toast takes clicks; the canvas is live around it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if isOpen { return super.hitTest(point) }
        guard let toast, let superview else { return nil }
        let inside = convert(point, from: superview)
        // Its box, without the room around it for the shadow.
        let box = CGRect(x: toast.frame.minX + 32, y: toast.frame.minY + 20, width: toast.frame.width - 64, height: 44)
        return box.contains(inside) ? toast.hitTest(inside) : nil
    }

    override func scrollWheel(with event: NSEvent) { if !isOpen { super.scrollWheel(with: event) } }
    override func magnify(with event: NSEvent) {}
    override func smartMagnify(with event: NSEvent) {}

    private final class FirstClick<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}
#endif
