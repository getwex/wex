#if os(macOS)
import AppKit
import SwiftUI

/// A project the new-window question's 3 offers: a folder beside the
/// terminal's repo, or the home folder.
struct NewWindowProject: Equatable {
    let name: String
    let path: String
    /// When it was last used, for the list's "2 hr. ago".
    var used: Date = .distantPast

    var isHome: Bool { path == NSHomeDirectory() }

    /// The folders in the folder holding `root` (`~/projectrepos` for
    /// `~/projectrepos/lostty`), `root` left out, the one used last first;
    /// then the home folder.
    static func list(near root: String) -> [NewWindowProject] {
        list(in: (root as NSString).deletingLastPathComponent, leaving: root)
    }

    /// Where a terminal outside any repo looks for projects: the folder
    /// holding the first of `folders` (the canvas's zones') that exists,
    /// else `~/projectrepos`, else home.
    static func folder(near folders: [String]) -> String {
        let files = FileManager.default
        if let first = folders.first(where: { files.fileExists(atPath: $0) }) {
            return (first as NSString).deletingLastPathComponent
        }
        let repos = (NSHomeDirectory() as NSString).appendingPathComponent("projectrepos")
        return files.fileExists(atPath: repos) ? repos : NSHomeDirectory()
    }

    /// The folders in `parent` (a new project's may not be a repo yet),
    /// `root` left out, the one used last first; then the home folder.
    static func list(in parent: String, leaving root: String?) -> [NewWindowProject] {
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .map { (parent as NSString).appendingPathComponent($0) }
            .filter { $0 != root && isFolder($0) }
            .map { (path: $0, used: lastUsed($0)) }
            .sorted { $0.used > $1.used }
            .map { NewWindowProject(name: ($0.path as NSString).lastPathComponent, path: $0.path, used: $0.used) }
        return folders + [NewWindowProject(name: "Home folder", path: NSHomeDirectory())]
    }

    struct Failure: Error, Equatable { let message: String }

    /// Makes the folder `name` in `parent`.
    static func make(_ name: String, in parent: String) -> Result<NewWindowProject, Failure> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .failure(Failure(message: "Type a name.")) }
        // A hidden folder would never be listed, and "..", "a/b" go elsewhere.
        if name.hasPrefix(".") || name.contains("/") {
            return .failure(Failure(message: "A name can't start with a dot or have a slash."))
        }
        let path = (parent as NSString).appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: path) {
            return .failure(Failure(message: "There's already a \u{201C}\(name)\u{201D} here."))
        }
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        } catch {
            return .failure(Failure(message: error.localizedDescription))
        }
        return .success(NewWindowProject(name: name, path: path))
    }

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// When git last touched a repo's index (a status, checkout or commit);
    /// when another folder last changed.
    private static func lastUsed(_ folder: String) -> Date {
        let files = FileManager.default
        for path in [folder + "/.git/index", folder + "/.git", folder] {
            if let date = (try? files.attributesOfItem(atPath: path))?[.modificationDate] as? Date { return date }
        }
        return .distantPast
    }
}

/// Where, which agent and which job, in one popup: a search field over
/// three columns, read left to right (folders, agents, jobs), the ones lit
/// starting with Return, the Start button or a double-click on a folder.
/// The folders get a little more room than the others at rest, and half
/// while typing, to show what it found.
struct NewWindowProjectList: View {
    @ObservedObject var prompt: NewWindowPrompt
    @FocusState private var fieldFocused: Bool
    @Environment(\.colorScheme) private var scheme

    static let width: CGFloat = 640
    /// Inside the popup's edge, on every side.
    static let padding: CGFloat = 16
    private static let rowHeight: CGFloat = 30
    private static let rowSpacing: CGFloat = 2
    private static let columnGap: CGFloat = 10
    /// The columns' height, with their labels.
    private static let columnsHeight: CGFloat = 228

    private var ink: NewWindowPopupInk { NewWindowPopupInk(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            field
            HStack(alignment: .top, spacing: Self.columnGap) {
                column(prompt.searching ? "Search results" : "Recent folders", actions: {
                    action("Browse\u{2026}", prompt.browse)
                    action("New +", prompt.nameFolder)
                }) { folders }
                    .frame(width: width(prompt.searching ? 0.5 : 0.44))
                column("Agent") { agents }.frame(width: width(prompt.searching ? 0.25 : 0.28))
                column("Job") { jobs }.frame(width: width(prompt.searching ? 0.25 : 0.28))
            }
            .frame(height: Self.columnsHeight, alignment: .top)
            .animation(.easeOut(duration: 0.16), value: prompt.searching)
        }
        .foregroundStyle(ink.text)
    }

    /// A column's share of the popup's inside, less its part of the gaps.
    private func width(_ share: CGFloat) -> CGFloat {
        ((Self.width - 2 * Self.padding) * share - 7).rounded()
    }

    /// The search field, its Start button at the right end inside it.
    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ink.icon)
            TextField("", text: $prompt.query,
                      prompt: Text("Type an agent and a folder, like \u{201C}co hu\u{201D}").foregroundStyle(ink.placeholder))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($fieldFocused)
                .onSubmit { prompt.chooseSelected() }
                .onAppear { DispatchQueue.main.async { fieldFocused = true } }
            Button(action: prompt.chooseSelected) {
                Text("Start \u{21A9}")
                    .font(.system(size: 12))
                    .foregroundStyle(ink.text)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ink.button))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ink.field))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(fieldFocused ? ink.fieldFocus : ink.fieldEdge, lineWidth: 1))
    }

    private func column<Content: View, Actions: View>(
        _ title: String, @ViewBuilder actions: () -> Actions = { EmptyView() }, @ViewBuilder _ content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(title).foregroundStyle(ink.label)
                Spacer(minLength: 0)
                actions()
            }
            .font(.system(size: 11))
            .padding(.leading, 9)
            .frame(height: 16)
            content()
        }
    }

    /// A small button in a column's header.
    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(.plain).foregroundStyle(ink.headerButton)
    }

    private var jobs: some View {
        VStack(spacing: Self.rowSpacing) {
            ForEach(Array(NewWindowPrompt.jobs.enumerated()), id: \.offset) { index, job in
                row(lit: index == prompt.jobChoice, { prompt.pickJob(index) }) {
                    let typed = NewWindowPrompt.split(prompt.query)
                    Text(highlight(job, typed.job == index ? typed.jobWord : ""))
                } detail: {
                    EmptyView()
                }
                .disabled(!NewWindowPrompt.takes(job, prompt.agentChoice))
                .opacity(NewWindowPrompt.takes(job, prompt.agentChoice) ? 1 : 0.4)
                .help(NewWindowPrompt.takes(job, prompt.agentChoice) ? "" : "Captain works with Claude")
            }
        }
    }

    private var agents: some View {
        VStack(spacing: Self.rowSpacing) {
            let typed = NewWindowPrompt.split(prompt.query)
            ForEach(Array(NewWindowPrompt.choices.enumerated()), id: \.offset) { index, agent in
                row(lit: agent == prompt.agentChoice, { prompt.click(agent) }) {
                    Group {
                        if let agent {
                            NewWindowAgentMark(agent: agent)
                        } else {
                            PaneTaskIcon(kind: .shell)
                                .stroke(ink.text, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                        }
                    }
                    .frame(width: 15, height: 15)
                    Text(highlight(NewWindowPrompt.name(agent), typed.agent == .some(agent) ? typed.agentWord : ""))
                } detail: {
                    Text("\(index + 1)")
                }
            }
        }
    }

    private var folders: some View {
        let shown = prompt.shown
        let typed = prompt.folderQuery
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: Self.rowSpacing) {
                    if shown.isEmpty {
                        Text("No folders match \u{201C}\(typed)\u{201D}.")
                            .font(.system(size: 12))
                            .foregroundStyle(ink.label)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .frame(height: Self.rowHeight)
                        row(lit: true, prompt.nameFolder) {
                            folderIcon("folder")
                            Text("Create \u{201C}\(typed)\u{201D}\u{2026}")
                        } detail: {
                            EmptyView()
                        }
                        row(lit: false, prompt.browse) {
                            folderIcon("folder")
                            Text("Browse in Finder\u{2026}")
                        } detail: {
                            EmptyView()
                        }
                    }
                    ForEach(Array(shown.enumerated()), id: \.element.path) { index, project in
                        rowLook(lit: index == prompt.selected) {
                            folderIcon(project.isHome ? "house" : "folder")
                            Text(highlight(project.name, typed)).truncationMode(.middle)
                        } detail: {
                            Text(detail(project))
                        }
                        // One click lights it; two start it.
                        .onTapGesture(count: 2) { prompt.choose(project) }
                        .onTapGesture { prompt.select(index) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { prompt.choose(project) }
                        .id(project.path)
                    }
                }
            }
            .scrollIndicators(.never)
            .onChange(of: prompt.selected) { _, selected in
                if shown.indices.contains(selected) { proxy.scrollTo(shown[selected].path) }
            }
        }
    }

    private func folderIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12))
            .foregroundStyle(ink.icon)
            .frame(width: 15)
    }

    /// Where a found folder is while typing; how long since it was used before.
    private func detail(_ project: NewWindowProject) -> String {
        if project.isHome { return prompt.searching ? "~" : "" }
        if prompt.searching {
            return ((project.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
        }
        guard project.used > .distantPast else { return "" }
        let format = RelativeDateTimeFormatter()
        format.unitsStyle = .short
        format.dateTimeStyle = .named
        return format.localizedString(for: project.used, relativeTo: Date())
    }

    /// `text` with the first run matching `typed` in the match color.
    private func highlight(_ text: String, _ typed: String) -> AttributedString {
        var out = AttributedString(text)
        guard !typed.isEmpty, let range = out.range(of: typed, options: .caseInsensitive) else { return out }
        out[range].foregroundColor = ink.match
        out[range].font = .system(size: 13, weight: .semibold)
        return out
    }

    private func row<Label: View, Detail: View>(
        lit: Bool, _ action: @escaping () -> Void, @ViewBuilder label: () -> Label, @ViewBuilder detail: () -> Detail
    ) -> some View {
        Button(action: action) { rowLook(lit: lit, label: label, detail: detail) }.buttonStyle(.plain)
    }

    private func rowLook<Label: View, Detail: View>(
        lit: Bool, @ViewBuilder label: () -> Label, @ViewBuilder detail: () -> Detail
    ) -> some View {
        NewWindowPopupRow(lit: lit, ink: ink, content: HStack(spacing: 8) {
            label()
            Spacer(minLength: 8)
            detail()
                .font(.system(size: 11))
                .foregroundStyle(ink.label)
        })
    }
}

/// A row of the popup: lit when chosen, faintly on hover.
private struct NewWindowPopupRow<Content: View>: View {
    let lit: Bool
    let ink: NewWindowPopupInk
    let content: Content
    @State private var hovered = false

    var body: some View {
        content
            .font(.system(size: 13))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(lit ? ink.lit : hovered ? ink.hover : .clear))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

/// The popup's colors, as its design has them in dark; light keeps the
/// system's.
struct NewWindowPopupInk {
    let dark: Bool

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    var popup: Color { dark ? Self.rgb(0x232027) : Color(nsColor: .windowBackgroundColor) }
    var edge: Color { dark ? Self.rgb(0x3A3640) : Color.primary.opacity(0.14) }
    var text: Color { dark ? Self.rgb(0xE8E2EE) : .primary }
    var label: Color { dark ? Self.rgb(0x857D8D) : .secondary }
    var headerButton: Color { dark ? Self.rgb(0xA39BA9) : .secondary }
    var icon: Color { dark ? Self.rgb(0xA39BA9) : .secondary }
    var placeholder: Color { dark ? Self.rgb(0x7D7685) : .secondary }
    var field: Color { dark ? Self.rgb(0x17151A) : Color.primary.opacity(0.05) }
    var fieldEdge: Color { dark ? Self.rgb(0x3D3944) : Color.primary.opacity(0.15) }
    var fieldFocus: Color { dark ? Self.rgb(0x7A7085) : Color.accentColor.opacity(0.6) }
    var button: Color { dark ? Self.rgb(0x35313C) : Color.primary.opacity(0.08) }
    var lit: Color { dark ? Self.rgb(0x3A3542) : Color.primary.opacity(0.12) }
    var hover: Color { dark ? Self.rgb(0x2C2932) : Color.primary.opacity(0.06) }
    var match: Color { dark ? Self.rgb(0xF2D08A) : Color(red: 0.72, green: 0.45, blue: 0.05) }
    var edgeStrong: Color { dark ? Self.rgb(0x524C5B) : Color.primary.opacity(0.22) }
    var jobText: Color { dark ? Self.rgb(0xBDB5C6) : .secondary }
    var litEdge: Color { dark ? Self.rgb(0x605968) : Color.primary.opacity(0.25) }
    var hoverEdge: Color { dark ? Self.rgb(0x665F70) : Color.primary.opacity(0.2) }
    var green: Color { Self.rgb(0x3FB27F) }
    var greenFill: Color { dark ? Self.rgb(0x1D3A2C) : Self.rgb(0x3FB27F).opacity(0.16) }
    var greenInk: Color { Self.rgb(0x102419) }
}

/// A new folder's name, typed, and whether it gets a GitHub repo; Return
/// makes it and starts the terminal there.
struct NewWindowFolderName: View {
    @ObservedObject var prompt: NewWindowPrompt
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New folder").font(.system(size: 15, weight: .semibold))
                Text("In \(prompt.projectsFolderName)."
                    + (prompt.madeFolder == nil ? " Return to make it, Esc to go back." : ""))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            NewWindowField(symbol: "folder.badge.plus", placeholder: "Folder name", text: $prompt.folderName)
                .focused($fieldFocused)
                .onSubmit { prompt.makeFolder() }
                .onAppear { DispatchQueue.main.async { fieldFocused = true } }
                .disabled(prompt.madeFolder != nil)
            Toggle(isOn: $prompt.wantsGitHub) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Create a private GitHub repo").font(.system(size: 13))
                    Text("Sets up git in the folder too.").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .disabled(prompt.madeFolder != nil)
            if let error = prompt.error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(red: 0.95, green: 0.33, blue: 0.30))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if busy {
                    ProgressView().controlSize(.small)
                    Text("Making the GitHub repo…").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                if prompt.madeFolder == nil {
                    Button("Back") { prompt.back() }
                    Button("Create") { prompt.makeFolder() }
                } else if !busy {
                    Button("Open Without It") { prompt.openMadeFolder() }
                    Button("Try Again") { prompt.makeFolder() }
                }
            }
        }
    }

    private var busy: Bool { prompt.stage == .creating }
}

/// The question's text field, its symbol inside it.
private struct NewWindowField<Accessory: View>: View {
    let symbol: String
    let placeholder: String
    @Binding var text: String
    /// At the field's right end, inside it.
    @ViewBuilder var accessory: () -> Accessory

    init(symbol: String, placeholder: String, text: Binding<String>,
         @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }) {
        self.symbol = symbol
        self.placeholder = placeholder
        _text = text
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            TextField(placeholder, text: $text).textFieldStyle(.plain)
            accessory()
        }
        .font(.system(size: 13))
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
    }
}
#endif
