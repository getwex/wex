#if os(macOS)
import Foundation

/// The titles and summaries Wex has a model write on its own. Each sends a short part of a chat to the user's own
/// Claude or Codex account, so Wex says so before the first one, and a switch in Settings → Agents turns them off.
@MainActor
enum BackgroundWords {
    nonisolated static let key = "BackgroundWords"
    nonisolated static let toldKey = "BackgroundWordsTold"
    /// The notice went up this launch (muted, it doesn't). It comes back at the next one until it's answered.
    private static var asked = false

    static func isOn(in defaults: UserDefaults = .ghostty) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    /// Whether a model may write now. The first time, it shows the notice and says no.
    static func allowed() -> Bool {
        allowed(told: asked, in: .ghostty) {
            LosttyNotifications.shared.tellAboutBackgroundWords()
            asked = LosttyNotifications.shared.current(.backgroundWords) != nil
        }
    }

    static func allowed(told: Bool, in defaults: UserDefaults, tell: () -> Void) -> Bool {
        guard isOn(in: defaults) else { return false }
        guard !told, !defaults.bool(forKey: toldKey) else { return true }
        tell()
        return false
    }
}

extension LosttyNotifications {
    func tellAboutBackgroundWords(defaults: UserDefaults = .ghostty) {
        func answer(_ on: Bool) -> @MainActor () -> Void {
            { [weak self] in
                defaults.set(on, forKey: BackgroundWords.key)
                defaults.set(true, forKey: BackgroundWords.toldKey)
                self?.dismiss(kind: .backgroundWords)
            }
        }
        var note = LosttyNotification(
            kind: .backgroundWords,
            title: "Wex names your chats for you",
            detail: "To write titles and summaries, it sends a short part of a chat to your own Claude or Codex account. "
                + "You can change this in Settings → Agents.",
            actionTitle: "Keep on",
            action: answer(true))
        note.secondaryTitle = "Turn off"
        note.secondaryAction = answer(false)
        post(note)
    }
}
#endif
