#if os(macOS)
import AppKit
import AVFoundation
import os

/// Backtick dictation for every agent: in a pane running Claude, Codex or
/// Gemini, the backtick key starts Lostty listening (Parakeet, on this
/// Mac) and captions across the bottom of the pane show the words as they
/// come (VoiceCaptions). When you stop talking the send bar fills
/// (VoiceWatch), and when it's full the words are typed into the agent and
/// sent. Backtick again sends at once, Escape
/// drops it, and typing in the pane holds the send. Elsewhere backtick is
/// just a backtick. A text field can take dictation too (`VoiceField`):
/// its words show in the field as they come, and are sent from there.
@MainActor
final class VoiceDictation {
    static let shared = VoiceDictation()
    static let key = "`"
    static let tick: TimeInterval = 0.3
    /// How often the sound wave moves.
    static let waveTick: TimeInterval = 0.05
    /// How long it listens to nothing before it gives up.
    static let giveUp: TimeInterval = 20
    /// The longest the captions stay up once you've sent.
    static let sendWait: TimeInterval = 2
    /// A second Escape this soon after the one that dropped a message goes
    /// nowhere: in Claude it would stop the turn.
    static let escapeAgain: TimeInterval = 0.6
    private static let loadingNote = "Getting voice ready… keep talking, your words will show up."
    private static let escape: UInt16 = 53
    private static let log = Logger(subsystem: "com.lawliang.lostty", category: "voice")

    /// The one dictation: the pane it types into, or the field it fills.
    @MainActor
    private final class Take {
        let pane: UUID?
        weak var field: VoiceField?
        let recorder = VoiceRecorder()
        let captions = VoiceCaptions()
        var started = Date()
        var watch = VoiceWatch()
        var listening = false

        init(pane: UUID?, field: VoiceField?) {
            self.pane = pane
            self.field = field
        }
    }

    /// The text field that takes dictation now, if one has the keys.
    var field: () -> VoiceField? = { nil }

    private var take: Take?
    private var timer: Timer?
    private var waveTimer: Timer?
    private var dropped = Date.distantPast
    /// The models are loaded. Until then a dictation records and says so.
    private var ready = false
    private var loading: Task<Void, Never>?

    func start() {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !isTesting, VoiceEngine.isDownloaded { load() }
        _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { VoiceDictation.shared.keyDown(event) }
        }
    }

    private func keyDown(_ event: NSEvent) -> NSEvent? {
        let view = NSApp.keyWindow?.firstResponder as? Ghostty.SurfaceView
        let field = view == nil ? self.field() : nil
        guard view != nil || field != nil else { return event }
        let isKey = event.characters == Self.key && event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        if let take, view.map({ take.pane == $0.id }) ?? (take.field === field) {
            if isKey {
                if !event.isARepeat { finish() }
                return nil
            }
            if event.keyCode == Self.escape {
                drop()
                dropped = Date()
                return nil
            }
            take.watch.typed(now: Date())
            return event
        }
        if event.keyCode == Self.escape, Date().timeIntervalSince(dropped) < Self.escapeAgain { return nil }
        guard isKey, field != nil || view.map({ PaneAgentModels.shared.agents[$0.id] != nil }) == true else { return event }
        if !event.isARepeat {
            finish()
            if let view { begin(view) } else if let field { begin(field) }
        }
        return nil
    }

    private func load() {
        guard !ready, loading == nil else { return }
        loading = Task {
            do {
                try await VoiceEngine.shared.prepare()
                ready = true
            } catch {
                Self.log.error("voice: models didn't load: \(error.localizedDescription, privacy: .public)")
                end()?.captions.leave(saying: "Voice couldn't load. Press backtick to try again.", after: 4)
            }
            loading = nil
        }
    }

    private func begin(_ view: Ghostty.SurfaceView) {
        guard let take = record(Take(pane: view.id, field: nil), retry: { VoiceDictation.shared.begin(view) }, warn: { VoiceCaptions.flash($0, on: view) }) else { return }
        take.captions.model.live = true
        if !ready { take.captions.model.note = Self.loadingNote }
        take.captions.model.progress = { [weak take] now in take?.watch.progress(now: now) ?? 0 }
        take.captions.attach(to: view)
    }

    private func begin(_ field: VoiceField) {
        guard record(Take(pane: nil, field: field), retry: { VoiceDictation.shared.begin(field) }, warn: { field.voiceEnded(nil, note: $0) }) != nil else { return }
        field.voiceBegan(note: ready ? nil : Self.loadingNote)
    }

    /// Starts the mic for `take` and the timers that listen; nil when there's no mic.
    private func record(_ take: Take, retry: @escaping @MainActor () -> Void, warn: (String) -> Void) -> Take? {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                guard granted else { return }
                Task { @MainActor in retry() }
            }
            return nil
        default:
            warn("Allow Wex the microphone in System Settings › Privacy")
            return nil
        }
        do {
            try take.recorder.start()
        } catch {
            Self.log.error("voice: no mic: \(error.localizedDescription, privacy: .public)")
            warn("Wex can't hear the microphone")
            return nil
        }
        self.take = take
        load()
        timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { _ in
            MainActor.assumeIsolated { VoiceDictation.shared.listen() }
        }
        waveTimer = Timer.scheduledTimer(withTimeInterval: Self.waveTick, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let take = VoiceDictation.shared.take else { return }
                let level = Double(VoiceLevel.of(take.recorder.level) - 1) / 7
                take.captions.model.level(level)
                take.field?.voiceTick(level: level, progress: take.watch.progress(now: Date()))
            }
        }
        return take
    }

    /// One pass over everything heard so far.
    private func listen() {
        guard let take else { return }
        if let pane = take.pane, PaneTyping.surface(pane) == nil { return drop() }
        if take.pane == nil, take.field == nil { return drop() }
        guard ready else {
            take.started = Date()
            return
        }
        guard !take.listening else { return }
        let heard = take.recorder.heard
        take.listening = true
        Task {
            let words = try? await VoiceEngine.shared.heard(heard.samples)
            take.listening = false
            guard self.take === take else { return }
            let model = take.captions.model
            let now = Date()
            if let words {
                model.note = nil
                model.words.heard(words.text, settled: words.settled, now: now)
                take.field?.voiceHeard(model.words.text)
            }
            let step = take.watch.update(VoiceFrame(words: model.words.text, level: heard.level), now: now)
            if step == .send { finish() }
            if model.words.words.isEmpty && now.timeIntervalSince(take.started) > Self.giveUp { drop() }
        }
    }

    /// Stops listening and types what it heard into the pane, then Return.
    /// Before the models are loaded nothing was heard, so nothing is sent:
    /// words landing a minute later would go into whatever you're doing then.
    private func finish() {
        guard let take = end() else { return }
        guard ready else {
            take.captions.leave(saying: "Voice wasn't ready yet, so nothing was sent.", after: 1.5)
            take.field?.voiceEnded(nil, note: "Voice wasn't ready yet, so nothing was sent.")
            return
        }
        let samples = take.recorder.heard.samples
        let model = take.captions.model
        if let field = take.field {
            Task {
                if let words = try? await VoiceEngine.shared.text(of: samples) { model.words.heard(words, now: Date(), final: true) }
                let message = model.words.text.trimmingCharacters(in: .whitespacesAndNewlines)
                field.voiceEnded(message.isEmpty ? nil : message, note: nil)
            }
            return
        }
        model.note = nil
        model.sent = true
        take.captions.remove(after: Self.sendWait)
        Task {
            if let words = try? await VoiceEngine.shared.text(of: samples) { model.words.heard(words, now: Date(), final: true) }
            take.captions.remove(after: 0.6)
            let message = model.words.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !message.isEmpty, let pane = take.pane else { return }
            PaneSharpens.shared.noteDictated(message, in: pane)
            PaneTyping.type(pane, [.text(message)])
            try? await Task.sleep(for: .seconds(TicketDelivery.enterDelay))
            PaneTyping.type(pane, [.enter])
        }
    }

    private func drop() {
        guard let take = end() else { return }
        take.captions.remove()
        take.field?.voiceEnded(nil, note: nil)
    }

    @discardableResult
    private func end() -> Take? {
        guard let take else { return nil }
        self.take = nil
        timer?.invalidate()
        timer = nil
        waveTimer?.invalidate()
        waveTimer = nil
        take.recorder.stop()
        return take
    }
}
/// A text field that takes backtick dictation in place of a pane.
@MainActor
protocol VoiceField: AnyObject {
    /// Listening: `note` says the voice is still loading.
    func voiceBegan(note: String?)
    /// Everything heard so far.
    func voiceHeard(_ words: String)
    /// The mic's level (0 to 1) and how far the send bar has filled.
    func voiceTick(level: Double, progress: Double)
    /// Done: the words to send, or nil when it was dropped or failed (`note` says why).
    func voiceEnded(_ words: String?, note: String?)
}
#endif
