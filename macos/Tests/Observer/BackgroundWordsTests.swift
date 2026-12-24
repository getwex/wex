#if os(macOS)
import Foundation
import Testing
@testable import Lostty

@MainActor
struct BackgroundWordsTests {
    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "background-words-\(UUID())"))
    }

    @Test func nothingIsSentBeforeTheNoticeAndEverythingAfterIt() throws {
        let defaults = try defaults()
        var told = 0
        #expect(!BackgroundWords.allowed(told: false, in: defaults) { told += 1 })
        #expect(told == 1)
        #expect(BackgroundWords.allowed(told: true, in: defaults) { told += 1 })
        #expect(told == 1)
    }

    @Test func turnedOffItNeverSendsOrAsks() throws {
        let defaults = try defaults()
        defaults.set(false, forKey: BackgroundWords.key)
        #expect(!BackgroundWords.allowed(told: false, in: defaults) { Issue.record("asked") })
        #expect(!BackgroundWords.allowed(told: true, in: defaults) { Issue.record("asked") })
    }

    @Test func theNoticesButtonsKeepItOnOrTurnItOffAndItDoesNotComeBack() throws {
        for on in [true, false] {
            let defaults = try defaults()
            let center = LosttyNotifications(muted: { false }, schedule: { _, _ in })
            center.tellAboutBackgroundWords(defaults: defaults)
            let note = try #require(center.current(.backgroundWords))
            (on ? note.action : note.secondaryAction)?()
            #expect(center.items.isEmpty)
            #expect(BackgroundWords.isOn(in: defaults) == on)
            #expect(BackgroundWords.allowed(told: false, in: defaults) { Issue.record("asked again") } == on)
        }
    }
}
#endif
