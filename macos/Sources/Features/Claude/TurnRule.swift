#if os(macOS)
import Foundation

/// Tells a real ask from a "yes", an answer, a question and an addition, by
/// its words alone. On 195 of the owner's messages it had never seen, it
/// kept the right ask up for 84%; so the pin always shows the newest words
/// too, and keeps the ask before.
enum TurnRule {
    enum Reading: Equatable, Sendable {
        /// Takes the pin.
        case ask
        /// "yes", "go ahead", "continue, with recommend".
        case goAhead
        /// "B", "phone is connected", a command: the ask stays.
        case news
        case question
        /// "yes, and…", words sent while it works, or anything unsure.
        case more
    }

    /// `reply` is how the agent last ended; `isUnfinished`, that it hasn't
    /// answered the message before this one.
    static func reads(_ said: String, after reply: String, isUnfinished: Bool) -> Reading {
        var raw = plain(said)
        if let command = command(raw) {
            guard !command.words.isEmpty else { return .news }
            raw = command.words
        }
        let text = withoutPastes(raw)
        let start = String(text.prefix(400))
        if Pattern.fromAgent.finds(start), text.first.map({ !("a"..."z").contains($0) }) == true { return .news }
        guard !text.isEmpty else { return .news }

        let words = words(text), count = words.count
        let body = Pattern.lead.removed(from: text).trimmed.nonEmpty ?? text
        let asked = question(endingIn: reply) != nil
        if Pattern.trial.matches(text), Pattern.hello.finds(text) { return .news }
        if count <= 9, words.allSatisfy(Words.ack.contains) { return .goAhead }
        if asked, count <= 7, words.contains(where: Words.doIt.contains),
           words.allSatisfy({ Words.doIt.contains($0) || Words.small.contains($0) || Words.ack.contains($0) }) { return .goAhead }
        if Pattern.letter.matches(text) { return .news }
        let isQuestion = Pattern.asksWhat.matches(body) && !Pattern.notAQuestion.matches(body)
        if isQuestion || text.contains("?") {
            let rest = text.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
            if isQuestion, rest.trimmed.isEmpty || !hasAsk(rest) { return .question }
            if !hasAsk(text) { return .question }
        }
        let startsWithVerb = Pattern.verb.matches(body)
        if !startsWithVerb, count <= 14, Pattern.news.matches(body) { return .news }
        if asked, count <= 8, Pattern.choice.matches(body) { return .news }
        if asked, count <= 6, !startsWithVerb, !Pattern.askWord.finds(body), !isUnfinished { return .news }
        let saysYes = Pattern.yes.matches(text), rest = Pattern.leadingYes.removed(from: text)
        if Pattern.yesAnd.matches(text) || (asked && saysYes && Self.words(rest).count >= 4),
           hasAsk(rest), !Pattern.goAhead.matches(rest) { return .more }
        if asked, saysYes, count <= 6, !isUnfinished { return .goAhead }
        if isUnfinished { return .more }
        if hasAsk(text) { return count >= 3 ? .ask : .more }
        guard Pattern.problem.finds(text) else { return count <= 16 ? .news : .more }
        return count >= 6 ? .ask : .more
    }

    /// The question a reply ends on.
    static func question(endingIn reply: String) -> String? {
        let end = Pattern.codeBlock.replaced(in: reply, with: " ").suffix(700)
        // A mark inside a link, a file's name or `code` ends nothing.
        let ends = { (mark: Substring.Index) in
            let next = end.index(after: mark)
            return next == end.endIndex || end[next].isWhitespace || "\"'”’)]*_".contains(end[next])
        }
        for mark in end.indices.reversed() where end[mark] == "?" && ends(mark) {
            let line = end[..<mark].lastIndex(where: \.isNewline) ?? end.startIndex
            guard end[line..<mark].filter({ $0 == "`" }).count.isMultiple(of: 2) else { continue }
            let start = end[..<mark].indices.last { end[$0].isNewline || ".!?".contains(end[$0]) && ends($0) }
                .map { end.index(after: $0) } ?? end.startIndex
            let sentence = end[start...mark]
            guard sentence.dropLast().contains(where: { !$0.isWhitespace }) else { continue }
            return Pattern.bullet.removed(from: String(sentence)).replacingOccurrences(of: "**", with: "").trimmed.nonEmpty
        }
        return nil
    }

    /// `new` is `old`, edited and sent again: it takes the old one's place.
    static func isSameAsk(_ old: String, _ new: String, seconds: TimeInterval) -> Bool {
        let a = Array(old.lowercased().oneLine), b = Array(new.lowercased().oneLine)
        guard seconds < 300, min(a.count, b.count) >= 12 else { return false }
        let shared = zip(a, b).prefix { $0 == $1 }.count
        if Double(shared) >= 0.6 * Double(min(a.count, b.count)) { return true }
        let one = Set(String(a).split(separator: " ")), two = Set(String(b).split(separator: " "))
        let both = Double(one.intersection(two).count)
        return both >= 0.7 * Double(min(one.count, two.count)) && both >= 0.5 * Double(max(one.count, two.count))
    }

    /// Where a long ask says what it wants: its first sentence with a
    /// request in it, else its first question. Nil when that's the opening.
    static func request(in text: String) -> String? {
        let sentences = text.split(whereSeparator: \.isNewline).flatMap { Pattern.sentence.all(in: String($0)) }.map(\.trimmed)
            .filter { !$0.isEmpty }
        let index = sentences.firstIndex { sentence in
            let body = Pattern.lead.removed(from: sentence).trimmed
            guard words(body).count >= 3 else { return false }
            if Pattern.setup.matches(body), !Pattern.plainWant.finds(body) { return false }
            return Pattern.verb.matches(body) || Pattern.want.finds(body)
        } ?? sentences.firstIndex { $0.contains("?") }
        guard let index, index > 0 else { return nil }
        return Pattern.joiner.removed(from: sentences[index...].joined(separator: " "))
    }

    /// A reply's first sentence, without its Markdown.
    static func opening(of reply: String) -> String {
        let plain = reply.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        let line = plain.split(whereSeparator: \.isNewline).map { Pattern.bullet.removed(from: String($0)).trimmed }.first { !$0.isEmpty } ?? ""
        return Pattern.sentence.all(in: line).first ?? line
    }

    /// A message as the pin shows it: one line, pastes and pictures named,
    /// a command as you typed it.
    static func shown(_ said: String) -> String {
        let raw = plain(said)
        let text = command(raw).map { [$0.name, $0.words].filter { !$0.isEmpty }.joined(separator: " ") } ?? raw
        return Pattern.paste.replaced(in: Pattern.image.replaced(in: text, with: " [picture] "), with: " [pasted text] ").oneLine
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'").trimmed
    }

    /// "/ship now", as typed or as Claude Code stores it.
    private static func command(_ raw: String) -> (name: String, words: String)? {
        if let name = Pattern.commandName.group(1, in: raw), raw.hasPrefix("<command-") {
            return (name.trimmed, (Pattern.commandWords.group(1, in: raw) ?? "").trimmed)
        }
        return Pattern.bareCommand.matches(raw) ? (raw, "") : nil
    }

    private static func withoutPastes(_ text: String) -> String {
        Pattern.paste.replaced(in: Pattern.image.replaced(in: text, with: " "), with: " ").trimmed
    }

    private static func words(_ text: String) -> [String] { Pattern.word.all(in: text.lowercased()) }

    private static func hasAsk(_ text: String) -> Bool {
        if Pattern.want.finds(text) { return true }
        return Pattern.clauseEnd.split(text).contains { clause in
            guard clause.split(whereSeparator: \.isWhitespace).count > 1 else { return false }
            let body = Pattern.lead.removed(from: clause.trimmed)
            return Pattern.verb.matches(body) && !Pattern.notAnOrder.matches(body)
        }
    }

    private enum Words {
        static let ack = Set("""
            accident aehad agreed ahead all alright amazing and approve approved awesome begin bet both bro by closed
            continue cool correct do ehad everything exactly fine for go goa goahead going good got gotcha great i is it
            it's its job just k keep kk let's lets lgtm like look looks love made make man me nevermind nice now nvm of oh
            ok okay on oops perfect please pls proceed ready recommend recommendation recommendations recommended
            recommends right so sounds start sure thank thanks that that's thats the them then these this those update
            well whoops with work works wow ya yea yeah yep yes yess yessir you your yup
            """.split(whereSeparator: \.isWhitespace).map(String.init))
        static let doIt = Set("apply build commit deploy fix implement install merge publish pull push release restart run send ship test".split(separator: " ").map(String.init))
        static let small = Set("""
            again ahead all and build changes everything first for go iphone it live main me my now ok okay on phone
            please prod sure testflight that the them then this to up update yeah yes
            """.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    // Long by nature: each lists the words that mark its kind.
    // swiftlint:disable line_length
    private enum Pattern {
        static let lead = TurnPattern(#"^(?:(?:ok(?:ay)?|alright|all right|btw|by the way|wait|so|also|and|but|oh|hmm+|um+|uh+|just curious|curious|actually|yes|yeah|no|hey|bro|dude|well|great|cool|nice|perfect|then|now|like)\b[\s,.!\-]*)+"#)
        static let asksWhat = TurnPattern(#"^(since .* what|my question is|as is|what|what's|whats|why|how|how's|hows|how're|who|where|which|is|are|was|were|am|did|do|does|has|have (?:we|you|i|they)|had|isn't|aren't|don't you|didn't|wdym|huh|will|would|should|could it|can it|can they|can i|can this|may i|any|anything|still|you sure|eli5|explain|clarify|elaborate|catch me up|remind me|tell me (?:what|why|how|more|about|the)|walk me through|(?:idk,? )?i(?:'m| am|m) (?:\w+ ){0,3}(?:confused|following|understanding|sure)\b|i (?:still |really )*(?:don'?t|do not) (?:\w+ )?(?:get|understand|know))\b"#)
        static let askWord = TurnPattern(#"\b(can (?:you|we|u)|could (?:you|we)|would you|will you|i(?:'?d)? (?:\w+ )?(?:want|wnat|need|like)|i(?:'d| would) like|let'?s|lets|we should|we need|you should|please|make (?:it|sure|the|a|this|that|them|my|all)|go ahead and|instead|remove|add|update|change|fix|create|build|install|show me|give me|move|replace|use|put|try|check|look at|take a look|find|stop|don'?t|do a|run|write|open|set|reduce|increase|keep|delete|push|merge|bring|apply|have (?:it|the)|turn|spin up|start|revert|reverse|undo|should (?:be|have|say|not|show))\b"#)
        static let verb = TurnPattern(#"^(make|remove|add|update|change|fix|create|build|install|show|give|move|replace|use|put|try|check|look|take|find|stop|don'?t|do|run|write|open|set|reduce|increase|keep|delete|push|merge|bring|apply|have|turn|spin|start|revert|reverse|undo|let'?s|implement|review|read|research|test|commit|deploy|send|pull|reset|redo|rename|center|align|swap|drop|get|save|close|clear|go|grill|summarize|compare|investigate|debug|analyze|design|draft|generate|enable|disable|combine|copy|continue|increase|lower|bump|shrink|restart|wrap|tell|verify|scrap|forget|ask|switch)\b"#)
        static let news = TurnPattern(#"^(?:i(?:'m| am|'ve| have|m|ve)?|it(?:'s| is|s)?|its|my|the|phone|we(?:'re| are)?|you(?:'re)?)\b.{0,60}\b(done|connected|installed|signed in|logged in|added|enabled|restarted|updated|back|home|plugged(?: in)?|unlocked|ready|deleted|created|sent|set up|approved|allowed|on|off|open|running|works?|working|tested|pasted|ran|tapped|pressed|restart(?:ed)?|accepted|fixed)\b[.! ]*$"#)
        static let fromAgent = TurnPattern(#"^(?:You(?:'re| are) (?:a|an|the|now|in|working|reviewing|taking|opened|running|on|designing|building)\b|# |## |Goal:|(?:Wex|Lostty): |\[Cross-session|\[SYSTEM|Message from |From the \w+|Owner'?s? (?:request|changed|said)|The owner\b|Read (?:/|docs|the handoff|your brief)|Continue from the handoff|TB-\d|Reply with\b|Run the shell command)"#, [.anchorsMatchLines])
        static let want = TurnPattern(#"\b(can (?:you|we|oyu|u)\b(?! (?:see|tell|hear) (?:that|this|it|if|what|why|how)\b)|could (?:you|we)\b|i(?:'?d)? (?:\w+ )?(?:want|wnat|need)\b|i(?:'d| would) like|let'?s\b|please\b|we (?:should|need to)\b|you should\b|should (?:be|have|say|not)\b|go ahead and|what if (?:we|you|it|i)\b)"#)
        static let clauseEnd = TurnPattern(#"[.!?;:\n,]+|\b(?:and|then|so|but|because)\b"#)
        static let problem = TurnPattern(#"\b(not|n't|doesn'?t|isn'?t|didn'?t|can'?t|won'?t|still|too|bug(?:s|gy)?|broken|crash\w*|wrong|error\w*|fail\w*|weird|slow|stuck|lag\w*|missing|off|noticing|noticed?|notice|should|instead|issue\w*|problem\w*|keeps?|never|lost|only)\b|n't\b"#)
        static let trial = TurnPattern(#"^(?:\W*(?:hello|hi|hey|testing|test|just|testing|this|to|see|if|it|works?|working|is|out|one|two|okay|ok|so|yeah|um|uh|uhyeah|the|feature|well|or|not)\b)+\W*$"#)
        static let hello = TurnPattern(#"hello|test"#)
        static let notAQuestion = TurnPattern(#"(do|did|does|should|would|can|is|are)\s+not\b|what if (?:we|you|it|i)\b|is there (?:a|any) way\b"#)
        static let letter = TurnPattern(#"\W*(?:option |go with |do |yes,? |i like |let'?s do |choose |pick )*(?:[a-h]|\d{1,2})\W*$"#)
        static let choice = TurnPattern(#"^(?:let'?s (?:do|go with|use)|go with|use|do|i(?: like| prefer| choose| pick)|the)\b.*\b(?:one|option|first|second|third|last|version|number|both|neither|recommend\w*|[a-h]|\d)\W*$"#)
        static let yes = TurnPattern(#"^\W*(?:yes|yeah|yep|yea|ya|sure|ok|okay)\b"#)
        static let leadingYes = TurnPattern(#"^\W*(?:(?:yes|yeah|yep|yea|ya|sure|ok|okay)\b[\s,.]*(?:and\b|also\b)?\s*)+"#)
        static let yesAnd = TurnPattern(#"^\W*(?:yes|yeah|yep|yea|ya)\b[\s,.]*(?:and|also|but|plus)\b"#)
        static let goAhead = TurnPattern(#"go a?head\W*$"#)
        static let notAnOrder = TurnPattern(#"(do (?:we|you|i|they|not|the)|have (?:we|you|i|they)|test|look[s ]|work)"#)
        static let codeBlock = TurnPattern(#"```[\s\S]*?```"#)
        static let bullet = TurnPattern(#"^[\s*\-–>#:]+"#)
        static let sentence = TurnPattern(#"\S.*?(?:[.!?](?=\s+\S)|$)"#)
        static let setup = TurnPattern(#"^(?:before (?:we|you|i)|i(?:'m| am)? (?:noticed?|noticing|was|am about)|so what happened|(?:all right|okay|so),? (?:fable|here's)|right now|currently|we(?:'ve| have) |my (?:goal|thinking|assumption)|there(?:'s| are| is)|if i|you(?:'re| see)|no,? )"#)
        static let plainWant = TurnPattern(#"\b(?:i want|can (?:you|we)|let'?s|make (?:it|sure))\b"#)
        static let joiner = TurnPattern(#"^(?:also|so|and|then|okay|ok|actually|uh|um|btw)\b[,\s]*"#)
        static let image = TurnPattern(#"\[Image[^\]]*\]"#)
        static let paste = TurnPattern(#"<pasted_content[\s\S]*?(?:</pasted_content[^>]*>|$)"#)
        static let commandName = TurnPattern(#"<command-name>([\s\S]*?)</command-name>"#)
        static let commandWords = TurnPattern(#"<command-args>([\s\S]*?)(?:</command-args>|$)"#)
        static let bareCommand = TurnPattern(#"/[a-z][\w:\-]*\s*$"#)
        static let word = TurnPattern(#"[a-z0-9']+"#)
    }
    // swiftlint:enable line_length
}

/// A regular expression compiled once, ignoring case.
struct TurnPattern: Sendable {
    private let regex: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) {
        do { regex = try NSRegularExpression(pattern: pattern, options: options) } catch { preconditionFailure("\(error)") }
    }

    private func range(_ text: String) -> NSRange { NSRange(text.startIndex..., in: text) }

    /// From the start of `text`.
    func matches(_ text: String) -> Bool { regex.firstMatch(in: text, options: .anchored, range: range(text)) != nil }

    func finds(_ text: String) -> Bool { regex.firstMatch(in: text, range: range(text)) != nil }

    func all(in text: String) -> [String] {
        regex.matches(in: text, range: range(text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    /// The parts a key hides in: the group "v", or the whole match.
    func spans(in text: String) -> [Range<String.Index>] {
        let isNamed = regex.pattern.contains("(?<v>")
        return regex.matches(in: text, range: range(text)).compactMap {
            Range(isNamed ? $0.range(withName: "v") : $0.range, in: text)
        }
    }

    func group(_ index: Int, in text: String) -> String? {
        regex.firstMatch(in: text, range: range(text)).flatMap { Range($0.range(at: index), in: text) }.map { String(text[$0]) }
    }

    func replaced(in text: String, with other: String) -> String {
        regex.stringByReplacingMatches(in: text, range: range(text), withTemplate: NSRegularExpression.escapedTemplate(for: other))
    }

    func removed(from text: String) -> String { replaced(in: text, with: "") }

    func split(_ text: String) -> [String] { replaced(in: text, with: "\u{1}").components(separatedBy: "\u{1}") }
}

extension String {
    /// Runs of blanks and line breaks as one space.
    nonisolated var oneLine: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    nonisolated var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    nonisolated var nonEmpty: String? { isEmpty ? nil : self }
}
#endif
