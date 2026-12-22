#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct VoiceWatchTests {
    @Test func noNewWordsCountsDownThenSends() {
        let start = Date()
        var watch = VoiceWatch()
        #expect(watch.update(VoiceFrame(words: ""), now: start) == .wait)
        #expect(watch.update(VoiceFrame(words: "Just"), now: start + 1) == .wait)
        #expect(watch.update(VoiceFrame(words: "Just testing"), now: start + 1.5) == .wait)
        #expect(watch.update(VoiceFrame(words: "Just testing"), now: start + 2) == .wait)
        #expect(watch.sendsAt == nil)
        #expect(watch.update(VoiceFrame(words: "Just testing"), now: start + 2.5) == .wait)
        #expect(watch.sendsAt == start + 5.5)
        #expect(watch.update(VoiceFrame(words: "Just testing"), now: start + 4) == .wait)
        #expect(watch.update(VoiceFrame(words: "Just testing"), now: start + 5) == .wait)
        #expect(watch.update(VoiceFrame(words: "Just testing"), now: start + 5.5) == .send)
    }

    @Test func newWordsCallTheCountdownOff() {
        let start = Date()
        var watch = VoiceWatch()
        _ = watch.update(VoiceFrame(words: "fix it"), now: start)
        _ = watch.update(VoiceFrame(words: "fix it"), now: start + 1)
        #expect(watch.sendsAt != nil)
        _ = watch.update(VoiceFrame(words: "fix it and also"), now: start + 2)
        #expect(watch.sendsAt == nil)
    }

    @Test func maybeSpeechNearTheEndPutsTheSendOff() {
        let start = Date()
        var watch = VoiceWatch()
        _ = watch.update(VoiceFrame(words: "fix it", level: 2), now: start)
        _ = watch.update(VoiceFrame(words: "fix it", level: 2), now: start + 1)
        #expect(watch.sendsAt == start + 4)
        // You start again just before it sends: the bar empties before any word lands.
        #expect(watch.update(VoiceFrame(words: "fix it", level: 5), now: start + 3.9) == .wait)
        #expect(watch.sendsAt == nil)
        #expect(watch.progress(now: start + 3.9) == 0)
        #expect(watch.update(VoiceFrame(words: "fix it", level: 2), now: start + 4.5) == .wait)
        // Its words arrive in time, and nothing sends.
        _ = watch.update(VoiceFrame(words: "fix it and also", level: 3), now: start + 5)
        #expect(watch.sendsAt == nil)
    }

    @Test func roomNoiseDoesntPutTheSendOff() {
        let start = Date()
        var watch = VoiceWatch()
        _ = watch.update(VoiceFrame(words: "fix it", level: 3), now: start)
        _ = watch.update(VoiceFrame(words: "fix it", level: 2), now: start + 1)
        #expect(watch.update(VoiceFrame(words: "fix it", level: 3), now: start + 3) == .wait)
        #expect(watch.update(VoiceFrame(words: "fix it", level: 2), now: start + 4) == .send)
    }

    @Test func aNoiseWithNoWordsStillSendsAfterListening() {
        let start = Date()
        var watch = VoiceWatch()
        _ = watch.update(VoiceFrame(words: "fix it", level: 1), now: start)
        _ = watch.update(VoiceFrame(words: "fix it", level: 1), now: start + 1)
        _ = watch.update(VoiceFrame(words: "fix it", level: 6), now: start + 3.5)
        // The pause starts over: a second of quiet, then the countdown.
        #expect(watch.update(VoiceFrame(words: "fix it", level: 1), now: start + 4.5) == .wait)
        #expect(watch.sendsAt == start + 7.5)
        #expect(watch.update(VoiceFrame(words: "fix it", level: 1), now: start + 7) == .wait)
        #expect(watch.update(VoiceFrame(words: "fix it", level: 1), now: start + 7.5) == .send)
    }

    @Test func silenceFromTheStartNeverSends() {
        let start = Date()
        var watch = VoiceWatch()
        for second in 0..<20 {
            #expect(watch.update(VoiceFrame(words: ""), now: start + Double(second)) == .wait)
        }
        #expect(watch.sendsAt == nil)
    }

    @Test func typingHoldsTheSend() {
        let start = Date()
        var watch = VoiceWatch()
        _ = watch.update(VoiceFrame(words: "fix it"), now: start)
        _ = watch.update(VoiceFrame(words: "fix it"), now: start + 1)
        #expect(watch.sendsAt != nil)
        watch.typed(now: start + 2)
        #expect(watch.sendsAt == nil)
        #expect(watch.update(VoiceFrame(words: "fix it"), now: start + 2.5) == .wait)
    }

    /// `passes` heard one after another, half a second apart.
    private func words(after passes: [String], from start: Date = Date()) -> VoiceWords {
        var words = VoiceWords()
        for (index, pass) in passes.enumerated() { words.heard(pass, now: start + Double(index) * 0.5) }
        return words
    }

    @Test func wordsShowOneByOneOnceTwoPassesAgree() {
        let start = Date()
        #expect(words(after: ["fix the header"]).text == "")
        let shown = words(after: ["fix the header", "fix the header so"], from: start)
        #expect(shown.text == "fix the header")
        let gaps = shown.words.map { $0.shows.timeIntervalSince(start) }
        #expect(zip(gaps, [0.5, 0.57, 0.64]).allSatisfy { abs($0 - $1) < 0.001 })
    }

    @Test func aGuessTheNextPassTakesBackNeverShows() {
        #expect(words(after: ["open the", "open the canvas is", "open the can"]).text == "open the")
        #expect(words(after: ["open the", "open the canvas is", "open the can", "open the can please"]).text == "open the can")
    }

    @Test func whatOnePassHeardShowsAsDotsNotWords() {
        let shown = words(after: ["open the can"])
        #expect(shown.words.isEmpty)
        #expect(shown.pending)
    }

    @Test func wordsTooCloseToTheEndWaitEvenWhenPassesAgree() {
        var shown = VoiceWords()
        let start = Date()
        shown.heard("open the zone page", settled: 2, now: start)
        shown.heard("open the zone page", settled: 2, now: start + 0.3)
        #expect(shown.text == "open the")
        #expect(shown.pending)
        shown.heard("open the zone page", settled: 4, now: start + 0.6)
        #expect(shown.text == "open the zone page")
        #expect(!shown.pending)
    }

    @Test func wordsThatShowNeverChangeWhileYouTalk() {
        let shown = words(after: ["tell codec to go", "tell codec to go", "tell codex to go", "tell codex to go"])
        #expect(shown.text == "tell codec to go")
        let early = words(after: ["run test now", "run test now", "run the test now please", "run the test now please"])
        #expect(early.text == "run test now please")
    }

    @Test func theFinalPassIsTakenAtItsWordKeepingThePlacesOfWordsItShares() {
        let start = Date()
        var shown = words(after: ["tell codec to go", "tell codec to go"], from: start)
        shown.heard("Tell Codex to go, please.", now: start + 2, final: true)
        #expect(shown.text == "Tell Codex to go, please.")
        #expect(shown.words.map(\.id) == [0, 4, 2, 3, 5])
        #expect(!shown.pending)
    }

    @Test func theFinalPassIsTakenAtItsWord() {
        var shown = words(after: ["fix the", "fix the"])
        shown.heard("Fix the header, please.", now: Date() + 2, final: true)
        #expect(shown.text == "Fix the header, please.")
    }

    @Test func aWordEndsWhereItsLastPieceEnds() {
        let ends = VoiceEngine.wordEnds([("\u{2581}open", 0.4), ("\u{2581}the", 0.6), ("\u{2581}can", 0.9), ("vas", 1.1), (",", 1.15)])
        #expect(ends == [0.4, 0.6, 1.15])
        #expect(VoiceEngine.settled(ends, duration: 1.5) == 2)
        #expect(VoiceEngine.settled(ends, duration: 2.0) == 3)
        #expect(VoiceEngine.wordEnds([(" open", 0.4), (" the", 0.6)]) == [0.4, 0.6])
        #expect(VoiceEngine.wordEnds([(" open", 0.4), (" ", 0.45), ("the", 0.6)]) == [0.4, 0.6])
    }

    @Test func theSendBarFillsOverTheCountdownAndEmptiesOnWords() {
        let start = Date()
        var watch = VoiceWatch()
        _ = watch.update(VoiceFrame(words: "fix it"), now: start)
        #expect(watch.progress(now: start + 0.5) == 0)
        _ = watch.update(VoiceFrame(words: "fix it"), now: start + 1)
        #expect(watch.progress(now: start + 2.5) == 0.5)
        #expect(watch.progress(now: start + 9) == 1)
        _ = watch.update(VoiceFrame(words: "fix it now"), now: start + 2.6)
        #expect(watch.progress(now: start + 2.7) == 0)
    }

    @Test func levelsRunFromQuietToLoud() {
        #expect(VoiceLevel.of(0) == 1)
        #expect(VoiceLevel.of(0.001) == 1)
        #expect(VoiceLevel.of(0.5) == 8)
        #expect((2...7).contains(VoiceLevel.of(0.02)))
    }
}
#endif
