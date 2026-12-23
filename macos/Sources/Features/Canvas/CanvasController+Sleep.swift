#if os(macOS)
import AppKit
import Combine
import LosttyRemote

/// Sleep on the canvas (`PaneSleep`): once a minute, each Claude card idle
/// long enough, with nothing under way or waiting for it, no scheduled
/// work, no Keep Awake mark and an empty input box, falls asleep.
extension CanvasController {
    static let sleepCheckInterval: TimeInterval = 60

    func watchForSleep() {
        guard sleepTimer == nil else { return }
        let timer = Timer(timeInterval: Self.sleepCheckInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleepIdleCards() }
        }
        timer.tolerance = Self.sleepCheckInterval / 4
        RunLoop.main.add(timer, forMode: .common)
        sleepTimer = timer
        // The Mac runs short of memory or hot: idle cards sleep sooner
        // (`MacStrain.sleepMinutes`), starting now.
        MacStrainWatch.shared.start()
        SleepSignals.shared.start()
        strainWatch = MacStrainWatch.shared.$strain
            .removeDuplicates()
            .filter { $0 >= .high }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.sleepIdleCards() }
        // The lid closed over a Mac kept awake: no card draws until it opens.
        lidWatch = MacStrainWatch.shared.$lidShut
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateVisibility() }
    }

    func sleepIdleCards() {
        PaneSleep.shared.keep(Set(LastSessionStore.openPanes()))
        let strain = MacStrainWatch.shared.strain
        fallAsleep(readyToSleep { pane in
            let zone = self.model.setting(\.sleepMinutes, in: self.membership.panes.zones[pane])
            return strain.sleepMinutes(setting: zone ?? SleepPreferences.shared.minutes)
        })
    }

    func readyToSleep(idle minutes: Int) -> [Ghostty.SurfaceView] { readyToSleep { _ in minutes } }

    /// The panes that would fall asleep now, idle `minutes` or more; 0 never does.
    func readyToSleep(idle minutes: (UUID) -> Int) -> [Ghostty.SurfaceView] {
        let sleep = PaneSleep.shared
        let runtime = ClaudeRuntime.shared
        let signals = SleepSignals.shared
        let now = Date()
        // A card zoomed to one pane (helper tabs share their opener's card) shows only that pane.
        var focused = Set(focusedCard.map { card -> [UUID] in
            if case .leaf(let shown) = card.surfaceTree.zoomed { return [shown.id] }
            return card.surfaceTree.map(\.id)
        } ?? [])
        if let view = NSApp.keyWindow?.firstResponder as? Ghostty.SurfaceView { focused.insert(view.id) }
        let pid = ProcessInfo.processInfo.processIdentifier
        return cards.flatMap { Array($0.surfaceTree) }.filter { view in
            let id = view.id
            let minutes = minutes(id)
            guard minutes > 0, sleep.phase(id) == nil else { return false }
            runtime.foundIdle(id)
            return SleepCandidate(
                agent: LastSessionStore.shared.agent(in: id),
                working: !runtime.phase(id).isOff,
                asking: runtime.actions[id] != nil,
                tasks: PaneTasks.shared.hasRunning(id) || runtime.pendingWork.contains(id),
                keptAwake: isKeptAwake(id, pid: pid),
                guardWaiting: GuardRuntime.shared.pending(for: id) != nil,
                focused: focused.contains(id),
                onPhone: SessionSync.shared.phonePanes.contains(id),
                deliveryWaiting: deliveryWaits(for: id),
                idleSince: runtime.idleSince(id),
                asksOwner: signals.asksOwner.contains(id),
                wokenByWork: signals.wokenByWork[id],
                macWokeAt: signals.macWokeAt
            ).qualifies(now: now, minutes: minutes)
        }
    }

    /// Puts `views` to sleep: those whose conversation can resume. How many fell asleep.
    @discardableResult
    func fallAsleep(_ views: [Ghostty.SurfaceView]) -> Int {
        let sleep = PaneSleep.shared
        let pid = ProcessInfo.processInfo.processIdentifier
        var count = 0
        for view in views {
            guard let session = TmuxOwnership.showing(view.id, ownedBy: pid, in: tmuxSessions).first,
                  let conversation = LastSessionStore.shared.conversation(in: view.id),
                  let kind = HookAgent(rawValue: conversation.agent),
                  let folder = view.pwd,
                  idleBox(of: view, kind, session: session.id) else { continue }
            // A Claude helper `+open-terminal` started has no name: it resumes without one.
            sleep.fallAsleep(SleepingAgent(
                pane: view.id, sessionId: conversation.id, name: agentName(of: view.id) ?? "", tmux: session.name, folder: folder,
                model: conversation.model, agent: kind.rawValue))
            count += 1
        }
        return count
    }

    /// The owner marked the pane's tmux session Keep Awake.
    func isKeptAwake(_ pane: UUID, pid: Int32 = ProcessInfo.processInfo.processIdentifier) -> Bool {
        TmuxOwnership.showing(pane, ownedBy: pid, in: tmuxSessions).contains(where: \.keepAwake)
    }

    /// Marks every pane of `card` Keep Awake, or not, and wakes the
    /// sleeping ones it marks.
    func setKeepAwake(_ on: Bool, for card: CardController) {
        let panes = card.surfaceTree.map(\.id)
        if on { for pane in panes { PaneSleep.shared.wake(pane) } }
        let pid = ProcessInfo.processInfo.processIdentifier
        Task.detached(priority: .userInitiated) {
            let client = TmuxClient()
            for pane in panes { client.setKeepAwake(on, surface: pane, ownedBy: pid) }
        }
    }

    /// The pane's agent sits at its empty input box: Claude's, or Codex's or Gemini's with no
    /// "esc to interrupt" or "esc to cancel" over it, which they show while a turn runs.
    private func idleBox(of view: Ghostty.SurfaceView, _ kind: HookAgent, session: String) -> Bool {
        guard kind != .claude else { return inputBox(of: view) == .empty }
        let screen = TicketDelivery.screen(of: view, session: session)
        guard let agent = TerminalAgent(rawValue: kind.rawValue),
              TicketDelivery.draft(in: screen, of: agent) == .empty else { return false }
        let tail = screen.split(separator: "\n").suffix(12).joined(separator: "\n").lowercased()
        return !tail.contains("esc to interrupt") && !tail.contains("esc to cancel")
    }

    /// What the pane's screen shows of Claude's input box, read from its
    /// tmux session where it has one.
    func inputBox(of view: Ghostty.SurfaceView) -> TicketDelivery.Input {
        let pid = ProcessInfo.processInfo.processIdentifier
        let session = TmuxOwnership.showing(view.id, ownedBy: pid, in: tmuxSessions).first?.id
        return TicketDelivery.input(in: TicketDelivery.screen(of: view, session: session))
    }

    /// An agent messaged a sleeping one, and the hook held the message:
    /// it wakes, and the message goes in once its Claude is back. Only a
    /// pane that sleeps here: anything in a pane can print the user var.
    func messageForSleeper(_ wake: ClaudeMessage.SleepWake) {
        guard PaneSleep.shared.phase(wake.pane) != nil else { return }
        PaneSleep.shared.wake(wake.pane)
        SleepSignals.shared.wokeForWork(wake.pane)
        guard let message = wake.message else { return }
        tell(wake.pane, "Message from \(wake.from ?? "another agent"): \(message)")
    }

    /// A click on a sleeping card wakes it; the click goes on as ever.
    func wakeClicked(_ event: NSEvent) {
        guard !surface.floats(at: event.locationInWindow) else { return }
        let point = scrollView.document.convert(event.locationInWindow, from: nil)
        guard scrollView.documentVisibleRect.contains(point), let id = model.card(at: point),
              let card = cards.first(where: { $0.id == id }) else { return }
        let asleep = card.surfaceTree.contains { if case .asleep = PaneSleep.shared.phase($0.id) { true } else { false } }
        if asleep { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
        for pane in card.surfaceTree { PaneSleep.shared.wake(pane.id) }
    }

    /// Whether a ticket or an inbox line waits to be typed into `pane`: an
    /// inbox line for it, or a ticket that may start in its feature, which
    /// isn't its project's manager.
    func deliveryWaits(for pane: UUID) -> Bool {
        if agentInbox[pane]?.isEmpty == false { return true }
        guard let domain = membership.panes.zones[pane], let parent = model.zone(domain)?.parent,
              let project = model.zone(parent), project.manager != pane else { return false }
        return TicketQueue.next(
            in: domain, of: tickets, autoStart: project.autoStart == true, startedByHand: startedByHand) != nil
    }
}
#endif
