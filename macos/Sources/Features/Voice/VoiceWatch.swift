#if os(macOS)
import Foundation

/// What a dictation has so far: the words heard, and the sound level
/// (1, quiet, to 8, loud).
struct VoiceFrame: Equatable {
    var words: String
    var level: Int?

    static let bars: [Character] = ["▁", "▂", "▃", "▄", "▅", "▆", "▇", "█"]
}

/// When a dictation sends itself: once words have come in and none has for
/// `quiet` seconds, an unseen `countdown` starts, and when it runs out the
/// message goes. New words call it off. A sound level `maybeSpeech` over
/// the quietest so far (the room's) is you talking again before the
/// words land: it empties the send bar and starts the pause over.
struct VoiceWatch: Equatable {
    /// The pause after your last word before the countdown starts.
    static let quiet: TimeInterval = 1
    static let countdown: TimeInterval = 3
    /// How far over the room's level counts as maybe speech.
    static let maybeSpeech = 2

    enum Step: Equatable { case wait, send }

    var words = ""
    var heard: Date?
    var sendsAt: Date?
    /// When the countdown started.
    var countdownFrom: Date?
    /// The quietest level so far: the room.
    var room: Int?

    /// Typing in the pane: the send waits for you.
    mutating func typed(now: Date) {
        heard = now
        sendsAt = nil
        countdownFrom = nil
    }

    /// How far the countdown to the send has gone, 0 to 1: the send bar.
    func progress(now: Date) -> Double {
        guard let sendsAt, let countdownFrom, sendsAt > countdownFrom else { return 0 }
        return min(1, max(0, now.timeIntervalSince(countdownFrom) / sendsAt.timeIntervalSince(countdownFrom)))
    }

    mutating func update(_ frame: VoiceFrame, now: Date) -> Step {
        var loud = false
        if let level = frame.level {
            let room = min(self.room ?? level, level)
            self.room = room
            loud = level >= room + Self.maybeSpeech
        }
        if frame.words != words {
            words = frame.words
            typed(now: now)
            return .wait
        }
        // Your voice holds the send as soon as it's heard, before its words land.
        if loud, !words.isEmpty {
            typed(now: now)
            return .wait
        }
        if let sendsAt {
            return now >= sendsAt ? .send : .wait
        }
        if let heard, now.timeIntervalSince(heard) >= Self.quiet {
            sendsAt = now.addingTimeInterval(Self.countdown)
            countdownFrom = now
        }
        return .wait
    }
}

/// The words as the captions show them. Each pass hears the whole
/// recording again, and its last words are often a guess at half a word
/// that the next pass takes back. So a word shows only once two passes in a
/// row agree on it and it's settled: it ends far enough behind the end of the
/// recording that the model has heard past it (`VoiceEngine.behind`). Words
/// that show never change while you talk; the final pass, at the end, puts
/// in its own. Words come in one by one, `pace` apart.
struct VoiceWords: Equatable {
    struct Word: Equatable, Identifiable {
        let id: Int
        var text: String
        /// When it comes in.
        var shows: Date
    }

    static let pace: TimeInterval = 0.07
    private(set) var words: [Word] = []
    /// The last pass heard more than shows yet.
    private(set) var pending = false
    private var made = 0
    /// What the last pass heard.
    private var last: [String] = []

    /// The words that show.
    var text: String { words.map(\.text).joined(separator: " ") }

    /// A pass heard `text`, of which the first `settled` words are settled.
    /// The `final` one is the message: its words replace the ones showing,
    /// each word they share keeping its place.
    mutating func heard(_ text: String, settled: Int = .max, now: Date, final: Bool = false) {
        let heard = text.split(whereSeparator: \.isWhitespace).map(String.init)
        defer { last = heard }
        if final {
            let kept = Dictionary(Self.matches(words.map(\.text), heard).map { ($1, words[$0]) }) { first, _ in first }
            words = heard.enumerated().map { index, text in
                guard var word = kept[index] else { return make(text, now: now) }
                word.text = text
                return word
            }
            pending = false
            space(now: now)
            return
        }
        let shown = words.map(\.text)
        let from = Self.place(after: shown, in: heard), was = Self.place(after: shown, in: last)
        var agreed = 0
        while from + agreed < min(heard.count, settled), was + agreed < last.count,
              Self.bare(heard[from + agreed]) == Self.bare(last[was + agreed]) {
            agreed += 1
        }
        words += heard[from..<from + agreed].map { make($0, now: now) }
        pending = heard.count > from + agreed
        space(now: now)
    }

    private mutating func make(_ text: String, now: Date) -> Word {
        made += 1
        return Word(id: made - 1, text: text, shows: now)
    }

    /// Where in `heard` the words after `shown` start.
    private static func place(after shown: [String], in heard: [String]) -> Int {
        let end = matches(shown, heard).last ?? (-1, -1)
        return max(0, min(heard.count, end.1 + shown.count - end.0))
    }

    /// Words that came in together show one after another.
    private mutating func space(now: Date) {
        var at = now
        for index in words.indices where words[index].shows >= now {
            words[index].shows = max(at, index > 0 ? words[index - 1].shows + Self.pace : at)
            at = words[index].shows
        }
    }

    /// The words `old` and `new` share, in order, by their places in each.
    /// Capitals and punctuation don't make another word.
    private static func matches(_ old: [String], _ new: [String]) -> [(Int, Int)] {
        let old = old.map(bare), new = new.map(bare)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return Array(zip(old.indices.filter { !removed.contains($0) }, new.indices.filter { !inserted.contains($0) }))
    }

    private static func bare(_ word: String) -> String {
        let bare = word.lowercased().filter { $0.isLetter || $0.isNumber }
        return bare.isEmpty ? word : bare
    }
}

/// The mic's loudness (RMS of 16 kHz samples) as a level from 1 to 8:
/// -60 dB and under is 1, -15 dB and over is 8.
enum VoiceLevel {
    static func of(_ rms: Float) -> Int {
        let db = 20 * log10(max(rms, 1e-6))
        let step = (db + 60) / 45 * 7
        return min(8, max(1, Int(step.rounded()) + 1))
    }
}
#endif
