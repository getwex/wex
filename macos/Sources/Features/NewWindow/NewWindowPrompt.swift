#if os(macOS)
import AppKit
import LosttyRemote
import SwiftUI

/// The question over a new window or canvas card from a repo: what's it
/// for? Its keys are the question's while it shows (1, 2, 3, Return for a
/// new worktree, Esc to go back or continue), so typing never reaches the
/// terminal under it; ⌘ shortcuts still work. 3 asks where and which agent
/// in one popup: a search field over three columns, left to right the
/// folders beside this one (most recent first), the agents (Claude, Codex,
/// Gemini, Shell) and the job the terminal starts on (Feature, Bug fix…,
/// its row's label). Typing "co hu" picks Codex (once a space follows its
/// name) and searches the folders for "hu", and "/bug" picks the job; 1–4
/// (with nothing typed) and clicks pick too, Tab moves the job, ↑↓ the
/// folder. Return, the Start button or a double-click starts it; Esc clears
/// what's typed, then cancels the new terminal.
/// Picking a repo asks the same about it (or makes its worktree, in a
/// zone), and any other folder starts the terminal there. A terminal
/// outside any repo (a zone with no folder) starts on that popup. A
/// terminal with no project to ask about asks only which agent and job
/// (`NewWindowAgentCard`), as a zone's card does while its worktree is made.
@MainActor
final class NewWindowPrompt: ObservableObject, Identifiable {
    enum Stage: Equatable { case choosing, projects, naming, creating, working, agent, starting }
    /// The agent card's focus, in order: the agents, the jobs, then Start
    /// (once both are green). Down, Tab and Return go forward; up goes back.
    enum Row: Equatable, CaseIterable { case agent, job, start }

    /// The repo the choices are about: the terminal's, or a project picked;
    /// nil until one is picked when the terminal isn't in a repo.
    @Published private(set) var repo: NewWindowRepo?
    /// The terminal's repo.
    private let start: NewWindowRepo?
    /// The folder whose folders 3 lists, and a new one is made in.
    private let projectsFolder: String
    var projectsFolderName: String { (projectsFolder as NSString).abbreviatingWithTildeInPath }
    /// The projects 3 lists, and the search typed over them.
    private(set) var projects: [NewWindowProject] = []
    @Published var query = "" { didSet { if typedFolder(query) != typedFolder(oldValue) { selected = 0 } } }
    /// The agent clicked in the popup's agent column, into `choices`.
    @Published private(set) var clickedAgent = 0
    /// The job picked in the popup's last column, into `jobs`.
    @Published private(set) var jobIndex = 0
    /// The job lit in the agent card, into `cardJobs`: Feature at first.
    @Published private(set) var cardJob = 1
    /// The agent card's row with the focus, where the keys 1-4 and the side
    /// arrows pick.
    @Published private(set) var row: Row = .agent
    /// The checkout the terminal starts in, once settled: its corner names
    /// the repo and branch.
    @Published private(set) var readyRepo: NewWindowRepo?
    /// The colour of the zone the card is in, for the project's name; nil
    /// outside every zone.
    var zoneTint: NSColor?
    /// The job the terminal starts on, once picked in the popup; nil when
    /// the popup wasn't asked.
    private(set) var job: String?
    /// The agent picked with the folder, so it starts without asking again:
    /// nil until then, `.some(nil)` for a plain shell.
    @Published private var agentPicked: TerminalAgent??
    private var ended = false
    /// Into `shown`; one past its end is the new folder's row.
    @Published private(set) var selected = 0
    /// A new folder's name, as typed.
    @Published var folderName = ""
    /// Bumped when a key meant for the question found a terminal focused
    /// instead: the question's field takes the keyboard back.
    @Published private(set) var focusField = 0
    /// Whether a new folder gets a git repo and a private GitHub repo too.
    @Published var wantsGitHub = false
    /// The new folder, made, while its GitHub repo isn't.
    @Published private(set) var madeFolder: NewWindowProject?
    /// Gives a folder its repos: why it couldn't, or nil.
    private let makeRepo: @Sendable (String) -> NewProjectRepo.Failure?
    /// "window" or "card".
    let noun: String
    @Published private(set) var stage: Stage = .choosing
    /// The folder picked, nil to keep the terminal's, while the agent is asked.
    private var chosenFolder: String?
    private var placeholder: String?

    /// A canvas card in a project's zone asks nothing: it makes a worktree
    /// at once, and with no project yet, once one is picked.
    let worktreeAtOnce: Bool
    @Published private(set) var error: String?
    /// How long the starting screen shows after Start before the terminal
    /// opens (0 in unit tests, brief in the app so Cancel can stop it).
    private let startDelay: TimeInterval
    private var startTask: Task<Void, Never>?
    /// Ends the question: the folder to start the terminal over in, or nil
    /// to keep it, and the agent to start there, or nil for a shell.
    private let finish: (String?, TerminalAgent?) -> Void
    /// Takes the new terminal away (Esc in the popup); nil starts a plain
    /// shell there instead.
    private let cancel: (() -> Void)?
    private weak var window: NSWindow?
    /// Whether the question takes the window's keys now: a card's only
    /// while it's the focused card.
    private let takesKeys: () -> Bool
    nonisolated(unsafe) private var monitor: Any?

    init(
        repo: NewWindowRepo?, projectsIn folder: String? = nil, worktreeAtOnce: Bool = false, window: NSWindow,
        noun: String = "window", homeFirst: Bool = false, startDelay: TimeInterval = 0,
        takesKeys: @escaping () -> Bool = { true },
        makeRepo: @escaping @Sendable (String) -> NewProjectRepo.Failure? = { NewProjectRepo.make(in: $0) },
        cancel: (() -> Void)? = nil,
        finish: @escaping (String?, TerminalAgent?) -> Void
    ) {
        self.cancel = cancel
        self.makeRepo = makeRepo
        self.worktreeAtOnce = worktreeAtOnce
        self.startDelay = startDelay
        self.repo = repo
        self.start = repo
        projectsFolder = repo.map { ($0.root as NSString).deletingLastPathComponent } ?? folder ?? NSHomeDirectory()
        self.noun = noun
        self.window = window
        self.takesKeys = takesKeys
        self.finish = finish
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.take(event) ? nil : event
        }
        if repo == nil && folder == nil {
            stage = .agent
        } else if repo == nil {
            pickProject()
            // Made outside every zone: the home folder is picked, not the project used last.
            if homeFirst, let home = projects.firstIndex(where: \.isHome) { selected = home }
        } else if worktreeAtOnce {
            newWorktree()
        }
    }

    /// The agents the last question offers, its keys 1, 2, 3 in this order.
    static var agents: [TerminalAgent] { TerminalAgent.allCases }
    /// The popup's agent column: the agents, then nil for a plain shell.
    static var choices: [TerminalAgent?] { agents.map { $0 } + [nil] }

    static func name(_ choice: TerminalAgent?) -> String { choice?.name ?? "Shell" }

    /// The jobs a terminal starts on, as its row names them (`lostty +job`). Each does something:
    /// an Installer's card shows the install queue, a Monitor's shows what's loading the Mac,
    /// and a Captain coordinates the zone.
    static let jobs = ["Feature", "Installer", "Monitor", "Captain"]
    /// The agent card's jobs: None first (key 0), then `jobs` (keys 1-4).
    static let cardJobs: [String?] = [nil] + jobs.map(Optional.some)

    /// Whether `agent` can take `job`: a Captain's chat reads only Claude.
    static func takes(_ job: String?, _ agent: TerminalAgent?) -> Bool { job != "Captain" || agent == .claude }

    /// A Finder panel for a folder the list doesn't show; the folder picked
    /// starts like one clicked in the list.
    func browse() {
        guard stage == .projects, let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: projectsFolder)
        panel.prompt = "Open Here"
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let url = panel.url, let self else { return }
            self.choose(NewWindowProject(name: url.lastPathComponent, path: url.path))
        }
    }

    /// The zone's own agent and job (`CanvasZone.startsWith`, `startsJob`)
    /// are the ones lit at first; nil leaves the usual one.
    func prefer(agent: String?, job: String?) {
        if let agent, let index = Self.choices.firstIndex(of: TerminalAgent(rawValue: agent)) { clickedAgent = index }
        guard let job else { return }
        if let index = Self.cardJobs.firstIndex(of: job.isEmpty ? nil : job) { cardJob = index }
        if let index = Self.jobs.firstIndex(of: job) { jobIndex = index }
    }

    func pickJob(_ index: Int) {
        guard Self.jobs.indices.contains(index), Self.takes(Self.jobs[index], agentChoice) else { return }
        if index != jobIndex { Self.tap() }
        jobIndex = index
        if Self.split(query).job != nil { dropTyped(agent: false) }
    }

    /// Whether the agent card shows: asked which agent, or while the
    /// worktree it starts in is made, unless one was picked already.
    var asksAgent: Bool { stage == .agent || (stage == .working && worktreeAtOnce && agentPicked == nil) }

    /// Whether the starting screen shows: after Start, while the terminal
    /// opens or its worktree finishes being made.
    var isStarting: Bool { stage == .starting || (stage == .working && worktreeAtOnce && agentPicked != nil) }

    /// The agent lit is confirmed, green: by a second click on it, Return
    /// or down, or by moving on to the jobs. Picking another clears it.
    @Published private(set) var agentDone = false
    /// The job lit is confirmed, green, the same ways.
    @Published private(set) var jobDone = false
    /// Both are settled: Start and Return start the terminal.
    var ready: Bool { agentDone && jobDone }

    /// A click on an agent selects it, focusing the agents if they weren't
    /// (green only once the row is left); on the one already selected in
    /// the focused row, it confirms it and the jobs come next.
    func clickAgent(_ index: Int) {
        if row == .agent, index == clickedAgent { forward() } else { focus(.agent); selectInRow(index) }
    }

    /// A click on a job: like an agent's; confirming the job moves to Start.
    func clickJob(_ index: Int) {
        if row == .job, index == cardJob { forward() } else { focus(.job); selectInRow(index) }
    }

    /// Bumped each time Start gets the focus: it flashes.
    @Published private(set) var startFlashes = 0

    /// Confirming the agent (its card again, or Return) skips a job already
    /// green and goes to Start; down and Tab always go one row down.
    private func forward(skipGreen: Bool = true) {
        switch row {
        case .agent: focus(skipGreen && jobDone ? .start : .job)
        case .job, .start: focus(.start)
        }
    }

    private func backward() {
        switch row {
        case .agent, .job: focus(.agent)
        case .start: focus(.job)
        }
    }

    private func selectInRow(_ index: Int) {
        switch row {
        case .agent:
            guard Self.choices.indices.contains(index), clickedAgent != index else { return }
            clickedAgent = index
            agentDone = false
            if !Self.takes(Self.cardJobs[cardJob], Self.choices[index]) {
                cardJob = 1
                jobDone = false
            }
        case .job:
            guard Self.cardJobs.indices.contains(index), cardJob != index,
                  Self.takes(Self.cardJobs[index], Self.choices[clickedAgent]) else { return }
            cardJob = index
            jobDone = false
        case .start: return
        }
        Self.tap()
    }

    /// The focus moves: the row left confirms its choice, green; a row
    /// come back to keeps its green until another card is picked there.
    private func focus(_ next: Row) {
        guard next != row else { return }
        switch row {
        case .agent: agentDone = true
        case .job: jobDone = true
        case .start: break
        }
        if next == .start { startFlashes += 1 }
        row = next
        Self.tap()
    }

    /// Start, or Return once both are picked: the agent and job start;
    /// while the worktree is made, once it's ready.
    func startAgent() {
        guard asksAgent, !ended, ready else { return }
        job = Self.cardJobs[cardJob]
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        let agent = Self.choices[clickedAgent]
        if stage == .working {
            agentPicked = .some(agent)
        } else if startDelay > 0 {
            agentPicked = .some(agent)
            stage = .starting
            let delay = startDelay
            startTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, !self.ended, self.stage == .starting else { return }
                self.finishStarting(agent)
            }
        } else {
            pickAgent(agent)
        }
    }

    private func cancelCard(_ close: () -> Void) {
        ended = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        close()
        if let placeholder { discardPlaceholder(placeholder) }
    }

    private func discardPlaceholder(_ path: String) {
        Task.detached(priority: .utility) { _ = WorktreeCleanup.clean(path) }
    }

    /// Cancel on the starting screen (or Esc): stops the launch and closes
    /// the card before the terminal opens.
    func cancelStarting() {
        guard isStarting, !ended else { return }
        Self.tap()
        startTask?.cancel()
        startTask = nil
        if let cancel {
            cancelCard(cancel)
        } else {
            finishStarting(nil)
        }
    }

    private func finishStarting(_ agent: TerminalAgent?) {
        guard !ended else { return }
        ended = true
        startTask?.cancel()
        startTask = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        finish(chosenFolder, agent)
    }

    private static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// The agent a first word typed starts the name of ("co" is Codex), and
    /// the rest, which searches the folders. A first word no agent starts
    /// with searches the folders too.
    /// What's typed in the popup, read: an agent, the folder search, a job.
    struct Typed: Equatable {
        /// The agent named, `.some(nil)` for the shell; nil if none.
        var agent: TerminalAgent??
        var agentWord = ""
        var folder = ""
        /// Into `jobs`, for a last word like "/bug".
        var job: Int?
        var jobWord = ""
    }

    /// The agent a first word starts the name of, once a space follows it
    /// ("co " is Codex, while "core" still searches the folders); a last
    /// word after a slash, a job ("/bug"); the rest searches the folders.
    static func split(_ typed: String) -> Typed {
        var out = Typed()
        var rest = typed
        if let slash = rest.range(of: " /", options: .backwards) ?? (rest.hasPrefix("/") ? rest.startIndex..<rest.index(after: rest.startIndex) : nil) {
            let word = rest[slash.upperBound...].trimmingCharacters(in: .whitespaces)
            if !word.isEmpty, !word.contains(" "),
               let job = jobs.firstIndex(where: { $0.lowercased().hasPrefix(word.lowercased()) }) {
                out.job = job
                out.jobWord = word
                rest = String(rest[..<slash.lowerBound])
            }
        }
        if let space = rest.firstIndex(of: " ") {
            let first = rest[..<space].lowercased()
            if !first.isEmpty, let agent = choices.first(where: { name($0).lowercased().hasPrefix(first) }) {
                out.agent = .some(agent)
                out.agentWord = String(rest[..<space])
                rest = String(rest[rest.index(after: space)...])
            }
        }
        out.folder = rest.trimmingCharacters(in: .whitespaces)
        return out
    }

    private func typedFolder(_ typed: String) -> String { Self.split(typed).folder }

    /// Whether something is typed: the popup's folders widen to show what it found.
    var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The folder search typed, after any agent's name.
    var folderQuery: String { typedFolder(query) }
    /// The agent the popup will start: the one typed, else the one clicked.
    var agentChoice: TerminalAgent? { Self.split(query).agent ?? Self.choices[clickedAgent] }
    /// The job the popup will start on: the one typed, else the one picked; Feature if the agent can't take it.
    var jobChoice: Int {
        let job = Self.split(query).job ?? jobIndex
        return Self.takes(Self.jobs[job], agentChoice) ? job : 0
    }

    /// What's typed, less the agent's or the job's word: a click gives way to it.
    private func dropTyped(agent: Bool) {
        let typed = Self.split(query)
        query = [agent ? nil : (typed.agent == nil ? nil : typed.agentWord), typed.folder,
                 agent ? (typed.job == nil ? nil : "/" + typed.jobWord) : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Picks an agent in the popup; the folder picks when it starts.
    func click(_ agent: TerminalAgent?) {
        guard let index = Self.choices.firstIndex(of: agent) else { return }
        clickedAgent = index
        if Self.split(query).agent != nil { dropTyped(agent: true) }
    }

    /// Lights a folder in the popup's list; Return or a double-click starts it.
    func select(_ index: Int) {
        if shown.indices.contains(index) { selected = index }
    }

    /// Starts `agent` in the terminal, or nil for just a shell.
    func pickAgent(_ agent: TerminalAgent?) {
        guard stage == .agent, !ended else { return }
        ended = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        finish(chosenFolder, agent)
    }

    /// Whether the question took a key pressed in its window.
    func take(_ event: NSEvent) -> Bool {
        guard event.window === window, takesKeys() else { return false }
        if key(event) { return true }
        // Until the question is answered, nothing reaches the terminal
        // behind it: what's typed there goes to the question's field.
        guard window?.firstResponder is Ghostty.SurfaceView else { return false }
        let paste = event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "v"
        if event.modifierFlags.contains(.command) && !paste { return false }
        focusField += 1
        if paste {
            type(NSPasteboard.general.string(forType: .string) ?? "")
        } else if event.keyCode == 36 || event.keyCode == 76 {
            if stage == .projects { chooseSelected() } else if stage == .naming { makeFolder() }
        } else if event.keyCode == 51 {
            if stage == .projects, !query.isEmpty { query.removeLast() }
            if stage == .naming, !folderName.isEmpty { folderName.removeLast() }
        } else {
            type(event.characters ?? "")
        }
        return true
    }

    /// Text typed while a terminal had the keyboard, into the field showing.
    private func type(_ text: String) {
        let typed = String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
            .map(Character.init))
        if stage == .projects { query += typed } else if stage == .naming { folderName += typed }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    /// Whether the choices are about a project picked with 3.
    var picked: Bool { repo?.checkout != start?.checkout }

    /// On in the picked repo's main folder, or where the terminal is.
    func continueHere() { done(picked ? repo?.checkout : nil) }

    func pickProject() {
        error = nil
        projects = NewWindowProject.list(in: projectsFolder, leaving: start?.root)
        query = ""
        stage = .projects
    }

    /// The projects whose names hold the folder search typed.
    var shown: [NewWindowProject] {
        let typed = folderQuery
        return typed.isEmpty ? projects : projects.filter { $0.name.localizedCaseInsensitiveContains(typed) }
    }

    /// A repo asks what the terminal is for there; anything else starts it
    /// there, with the agent picked beside it.
    func choose(_ project: NewWindowProject) {
        if stage == .projects { pickedInPopup() }
        guard let picked = NewWindowRepo.read(pwd: project.path) else { return done(project.path) }
        repo = picked
        stage = .choosing
        if worktreeAtOnce { newWorktree() }
    }

    func chooseSelected() {
        let list = shown
        if list.indices.contains(selected) { choose(list[selected]) } else { nameFolder() }
    }

    /// Asks a new folder's name, starting from what was searched for.
    func nameFolder() {
        error = nil
        if stage == .projects { pickedInPopup() }
        folderName = folderQuery
        stage = .naming
    }

    /// Makes the named folder, with its repos if asked for, and starts the
    /// terminal there. An error stays on the card; once the folder is made,
    /// this tries its repos again.
    func makeFolder() {
        guard stage == .naming else { return }
        error = nil
        let folder: NewWindowProject
        if let madeFolder {
            folder = madeFolder
        } else {
            switch NewWindowProject.make(folderName, in: projectsFolder) {
            case .success(let made): folder = made
            case .failure(let failure): return error = failure.message
            }
        }
        guard wantsGitHub else { return done(folder.path) }
        madeFolder = folder
        stage = .creating
        Task { [makeRepo] in
            // Off the main thread: GitHub takes a moment.
            let failure = await Task.detached { makeRepo(folder.path) }.value
            guard let failure else { return done(folder.path) }
            error = failure.message
            stage = .naming
        }
    }

    /// Starts in the new folder, its GitHub repo not made.
    func openMadeFolder() {
        if stage == .naming, let madeFolder { done(madeFolder.path) }
    }

    /// Back from a name to the list, and from the list to the choices; with
    /// no repo to choose about, the terminal stays where it is.
    func back() {
        error = nil
        if stage == .naming {
            // A folder whose GitHub repo failed is there to pick.
            projects = NewWindowProject.list(in: projectsFolder, leaving: start?.root)
            madeFolder = nil
            stage = .projects
        } else if repo == nil {
            done(nil)
        } else {
            stage = .choosing
        }
    }

    /// Makes a worktree on a placeholder branch (`wt-3`), then starts the
    /// terminal there; the branch takes the feature's name when its agent
    /// runs `+ticket working`. An error stays on the card.
    func newWorktree() {
        guard stage == .choosing, let repo else { return }
        error = nil
        stage = .working
        Task {
            // Off the main thread: checking out a big repo takes a moment.
            let made = await Task.detached { NewWindowRepo.addPlaceholderWorktree(repo) }.value
            switch made {
            case .success(let path):
                // Git can finish after the user has closed the picker.
                guard !ended else { discardPlaceholder(path); return }
                placeholder = path
                done(path)
            case .failure(let failure):
                guard !ended else { return }
                agentPicked = nil
                error = failure.message
                stage = .choosing
            }
        }
    }

    private func pickedInPopup() {
        agentPicked = .some(agentChoice)
        job = Self.jobs[jobChoice]
    }

    /// The folder is settled: next, which agent, unless it was picked with
    /// the folder.
    private func done(_ folder: String?) {
        guard !ended else { return }
        error = nil
        chosenFolder = folder
        readyRepo = folder.flatMap(NewWindowRepo.read(pwd:)) ?? (folder == nil ? repo : nil)
        stage = .agent
        if let agentPicked { pickAgent(agentPicked) }
    }

    /// Whether the card took `event`.
    private func key(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) { return false }
        let escape = event.keyCode == 53
        switch stage {
        case .projects:
            // The search field types and Return starts; arrows move. With
            // nothing typed, a number starts that agent in the folder lit.
            // Esc clears what's typed, then starts a plain shell where the
            // terminal is (or goes back to what it's for).
            switch event.keyCode {
            case 125: selected = min(selected + 1, max(shown.count - 1, 0))
            case 126: selected = max(selected - 1, 0)
            case 48:
                let step = event.modifierFlags.contains(.shift) ? Self.jobs.count - 1 : 1
                var next = jobChoice
                repeat { next = (next + step) % Self.jobs.count } while !Self.takes(Self.jobs[next], agentChoice)
                jobIndex = next
            case 53:
                if searching {
                    query = ""
                } else if repo == nil, let cancel {
                    ended = true
                    if let monitor { NSEvent.removeMonitor(monitor) }
                    monitor = nil
                    cancel()
                } else if repo == nil {
                    agentPicked = .some(nil)
                    done(nil)
                } else {
                    back()
                }
            default:
                guard !searching, let number = event.charactersIgnoringModifiers.flatMap(Int.init),
                      Self.choices.indices.contains(number - 1) else { return false }
                clickedAgent = number - 1
            }
            return true
        case .naming:
            if escape { back() }
            return escape
        case .choosing:
            switch event.charactersIgnoringModifiers {
            case "1": continueHere()
            case "2", "\r": newWorktree()
            case "3": pickProject()
            default: if escape { continueHere() }
            }
            return true
        case .agent:
            return agentKey(event)
        case .starting:
            if escape { cancelStarting() }
            return true
        case .working:
            if isStarting {
                if escape { cancelStarting() }
                return true
            }
            return asksAgent ? agentKey(event) : true
        case .creating:
            return true
        }
    }

    /// The agent card's keys: 1-4 (and 0, None, for the jobs) and the side
    /// arrows select in the focused row; down, Tab and Return move forward (agents, jobs, Start: the row
    /// left turns green), up and shift-Tab back; Return on Start, or once
    /// both are green, starts; Esc takes the new card away (a window, with
    /// nothing to take away, starts a plain shell).
    private func agentKey(_ event: NSEvent) -> Bool {
        let typed = event.charactersIgnoringModifiers ?? ""
        let count = row == .job ? Self.cardJobs.count : Self.choices.count
        let lit = row == .job ? cardJob : clickedAgent
        let enter = {
            switch self.row {
            case .agent, .job: self.forward()
            case .start: self.startAgent()
            }
        }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 53:
            if let cancel {
                cancelCard(cancel)
            } else if stage == .agent {
                pickAgent(nil)
            }
        case 36, 76: enter()
        case 48 where row == .start && !shift: focus(.agent)
        case 48 where shift, 126: backward()
        case 48, 125: forward(skipGreen: false)
        case 123, 124:
            let step = event.keyCode == 124 ? 1 : count - 1
            var next = (lit + step) % count
            while row == .job, !Self.takes(Self.cardJobs[next], Self.choices[clickedAgent]) { next = (next + step) % count }
            selectInRow(next)
        default:
            if typed == "\r" {
                enter()
            } else if let number = Int(typed) {
                // Agents: keys 1-4. Jobs: 0 is None, then 1-4.
                let index = row == .job ? number : number - 1
                if (0..<count).contains(index) { selectInRow(index) }
            }
        }
        return true
    }
}

/// The new window's question, over everything in it.
/// Covers a window's or card's terminals, its shell not started for real
/// yet, and centers the question on them, not on the bars around them.
struct NewWindowPromptOverlay: View {
    static let space = "lostty-terminal-view"

    @ObservedObject var sidebar: ExtensionSidebarModel

    var body: some View {
        if let prompt = sidebar.newWindowPrompt {
            GeometryReader { proxy in
                let rect = sidebar.terminalsFrame ?? CGRect(origin: .zero, size: proxy.size)
                ZStack {
                    // Takes the clicks meant for what's behind.
                    Color.black.opacity(0.001)
                    Rectangle()
                        .fill(Color(nsColor: sidebar.paneColor ?? sidebar.chromeColor ?? .windowBackgroundColor))
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                    NewWindowPromptCard(prompt: prompt, chrome: sidebar.chromeColor ?? .windowBackgroundColor)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .transition(.opacity)
        }
    }
}

private struct NewWindowPromptCard: View {
    @ObservedObject var prompt: NewWindowPrompt
    let chrome: NSColor

    /// Whether it shows where and which agent, in one popup.
    private var onPopup: Bool { prompt.stage == .projects }
    /// Whether it wears the popup's colors: the popup, the agent card, or
    /// the starting screen.
    private var inked: Bool { onPopup || prompt.asksAgent || prompt.isStarting }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if prompt.asksAgent {
                NewWindowAgentCard(prompt: prompt, ink: NewWindowPopupInk(dark: !chrome.isLightColor))
            } else if prompt.isStarting {
                NewWindowStartingCard(prompt: prompt, ink: NewWindowPopupInk(dark: !chrome.isLightColor))
            } else if prompt.stage == .naming || prompt.stage == .creating {
                NewWindowFolderName(prompt: prompt)
            } else if let repo = prompt.repo, prompt.stage != .projects {
                choosing(repo)
            } else {
                NewWindowProjectList(prompt: prompt)
            }
        }
        .padding(onPopup ? NewWindowProjectList.padding : 20)
        .padding(.horizontal, prompt.asksAgent || prompt.isStarting ? 1 : 0)
        .padding(.vertical, prompt.asksAgent ? -2 : prompt.isStarting ? 2 : 0)
        .frame(width: onPopup ? NewWindowProjectList.width : 420)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(inked ? NewWindowPopupInk(dark: !chrome.isLightColor).popup : Color(nsColor: chrome))
                .shadow(color: .black.opacity(inked ? 0.6 : 0.35), radius: inked ? 25 : 24, y: inked ? 18 : 8))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(inked ? NewWindowPopupInk(dark: !chrome.isLightColor).edge : Color.primary.opacity(0.14),
                              lineWidth: 1))
        .environment(\.colorScheme, chrome.isLightColor ? .light : .dark)
        .padding(16)
    }

    private func choosing(_ repo: NewWindowRepo) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            header("What's this \(prompt.noun) for?",
                   "In \(repo.name)\(repo.branch.map { " on \($0)" } ?? ""). \(prompt.noun.capitalized)s in one folder "
                    + "share its branch: switching it in one switches it in all of them.")
            VStack(spacing: 4) {
                row("1", "arrow.turn.down.right", repo.branch.map { "Continue on \($0)" } ?? "Continue here",
                    prompt.picked ? "The project's main folder." : "The same folder as your other \(prompt.noun)s.",
                    prompt.continueHere)
                row("2 ↩", "arrow.triangle.branch", "Same project but new branch/worktree",
                    "Its own folder and branch, named once the work has a name.", prompt.newWorktree)
                row("3", "folder.badge.plus", "Another project", "Pick or make a folder, or your home folder.",
                    prompt.pickProject)
            }
            .disabled(prompt.stage == .working)
            if prompt.stage == .working {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Making the worktree…").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if let error = prompt.error {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(red: 0.95, green: 0.33, blue: 0.30))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func header(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(
        _ key: String, _ symbol: String, _ title: String, _ detail: String, _ action: @escaping () -> Void
    ) -> some View {
        NewWindowPromptRow(key: key, symbol: symbol, title: title, detail: detail, action: action)
    }
}

/// An agent's symbol in its own color: Claude's orange asterisk, Codex's
/// code brackets, Gemini's blue sparkle.
struct NewWindowAgentMark: View {
    let agent: TerminalAgent

    var body: some View {
        let tint = Self.color(for: agent, fallback: .primary)
        if agent == .agy {
            GeometryReader { proxy in
                let scale = min(proxy.size.width, proxy.size.height) / 24
                Self.sparkle.applying(CGAffineTransform(scaleX: scale, y: scale))
                    .fill(tint)
            }
        } else {
            Image(systemName: agent == .claude ? "asterisk" : "chevron.left.forwardslash.chevron.right")
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .foregroundStyle(tint)
        }
    }

    private static let sparkle = Path { path in
        path.move(to: CGPoint(x: 12, y: 1.5))
        path.addCurve(to: CGPoint(x: 22.5, y: 12), control1: CGPoint(x: 12.7, y: 8.1), control2: CGPoint(x: 15.9, y: 11.3))
        path.addCurve(to: CGPoint(x: 12, y: 22.5), control1: CGPoint(x: 15.9, y: 12.7), control2: CGPoint(x: 12.7, y: 15.9))
        path.addCurve(to: CGPoint(x: 1.5, y: 12), control1: CGPoint(x: 11.3, y: 15.9), control2: CGPoint(x: 8.1, y: 12.7))
        path.addCurve(to: CGPoint(x: 12, y: 1.5), control1: CGPoint(x: 8.1, y: 11.3), control2: CGPoint(x: 11.3, y: 8.1))
    }

    static func color(for agent: TerminalAgent?, fallback: Color) -> Color {
        switch agent {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .agy: Color(red: 82 / 255, green: 140 / 255, blue: 250 / 255)
        case .codex, nil: fallback
        }
    }
}

/// One choice: lit on hover, its number key at the right.
private struct NewWindowPromptRow: View {
    let key: String
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 22)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(key)
                    .font(ClaudeUsageFont.font(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, key.count > 1 ? 5 : 0)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(hovered ? 0.08 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
#endif
