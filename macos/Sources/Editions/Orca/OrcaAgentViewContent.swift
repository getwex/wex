#if os(macOS)
import Foundation

/// Terminal colors in text Claude Code printed for its own slash commands.
enum OrcaAgentANSI {
    static func strip(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
    }
}

/// Simple syntax colors for a code card: keywords, types, calls, strings, numbers and comments.
enum OrcaAgentSyntax {
    enum Kind: Equatable { case keyword, type, call, string, number, comment }

    /// Past this, a code card is one color.
    static let most = 20_000

    static let keywords: Set<String> = [
        "let", "var", "func", "if", "else", "for", "while", "return", "import", "struct", "class", "enum", "case",
        "switch", "default", "break", "continue", "guard", "in", "true", "false", "nil", "self", "Self", "static",
        "private", "public", "fileprivate", "internal", "final", "override", "init", "deinit", "extension", "protocol",
        "where", "throws", "throw", "try", "catch", "do", "async", "await", "defer", "inout", "some", "any", "def",
        "from", "as", "with", "lambda", "pass", "yield", "None", "True", "False", "and", "or", "not", "is", "elif",
        "const", "function", "new", "this", "typeof", "undefined", "null", "export", "package", "interface", "type",
        "fn", "mut", "impl", "use", "pub", "match", "loop", "then", "fi", "esac", "done", "echo", "local",
    ]

    /// `code` in runs: each run's text and its kind, nil for plain.
    static func runs(_ code: String, language: String) -> [(text: String, kind: Kind?)] {
        guard code.count <= most else { return [(code, nil)] }
        let hashComments = ["python", "py", "sh", "bash", "zsh", "shell", "ruby", "rb", "yaml", "yml", "toml", "nu"].contains(language.lowercased())
        let chars = Array(code)
        var runs: [(text: String, kind: Kind?)] = []
        var plain = ""
        func flush() {
            if !plain.isEmpty { runs.append((plain, nil)) }
            plain = ""
        }
        func add(_ text: String, _ kind: Kind?) {
            if kind == nil { plain += text } else {
                flush()
                runs.append((text, kind))
            }
        }
        var index = 0
        while index < chars.count {
            let char = chars[index]
            let next = index + 1 < chars.count ? chars[index + 1] : nil
            if (char == "/" && next == "/") || (char == "#" && hashComments) {
                var end = index
                while end < chars.count, chars[end] != "\n" { end += 1 }
                add(String(chars[index..<end]), .comment)
                index = end
            } else if char == "\"" || char == "'" || char == "`" {
                var end = index + 1
                while end < chars.count, chars[end] != char, chars[end] != "\n" { end += chars[end] == "\\" ? 2 : 1 }
                end = min(end + 1, chars.count)
                add(String(chars[index..<end]), .string)
                index = end
            } else if char.isNumber {
                var end = index
                while end < chars.count, chars[end].isNumber || chars[end] == "." || chars[end] == "_" || chars[end].isHexDigit && chars[index] == "0" { end += 1 }
                add(String(chars[index..<end]), .number)
                index = end
            } else if char.isLetter || char == "_" {
                var end = index
                while end < chars.count, chars[end].isLetter || chars[end].isNumber || chars[end] == "_" { end += 1 }
                let word = String(chars[index..<end])
                let kind: Kind? = if keywords.contains(word) { .keyword } else if word.first?.isUppercase == true { .type } else if end < chars.count, chars[end] == "(" { .call } else { nil }
                add(word, kind)
                index = end
            } else {
                add(String(char), nil)
                index += 1
            }
        }
        flush()
        return runs
    }
}

/// A helper (a Task or Agent call): its own steps, read from the file Claude Code keeps beside the
/// conversation (`<conversation>/subagents/agent-*.jsonl`, with a `.meta.json` naming the call).
struct OrcaAgentHelper: Equatable {
    struct Read {
        var call: String
        var batch: OrcaAgentTranscript.Batch
        var offset: UInt64
        var restarted: Bool
        var model: String?
        var background: Bool
        var finished: Bool?
    }

    /// The most steps kept, the latest; `total` counts them all.
    static let kept = 200

    var steps: [OrcaAgentItem] = []
    var total = 0
    var results: [String: OrcaAgentResult] = [:]
    var model: String?
    var background = false
    /// From its meta file; nil when the file doesn't say.
    var finished: Bool?
    var offset: UInt64 = 0

    mutating func take(_ read: Read) {
        if read.restarted {
            steps = []
            results = [:]
            total = 0
        }
        offset = read.offset
        for item in read.batch.items {
            guard case .step = item.kind else { continue }
            var next = item
            next.id = total
            total += 1
            steps.append(next)
        }
        results.merge(read.batch.toolResults) { _, new in new }
        if steps.count > Self.kept {
            steps.removeFirst(steps.count - Self.kept)
            let calls = Set(steps.compactMap(\.toolID))
            results = results.filter { calls.contains($0.key) }
        }
        model = read.model ?? model
        background = read.background || background
        finished = read.finished ?? finished
    }

    /// What's new in the helpers that `calls` started, past what `known` holds.
    nonisolated static func read(beside conversation: String, calls: Set<String>, from known: [String: OrcaAgentHelper]) -> [Read] {
        let folder = ((conversation as NSString).deletingPathExtension as NSString).appendingPathComponent("subagents")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        var reads: [Read] = []
        for name in names where name.hasSuffix(".meta.json") {
            guard let data = FileManager.default.contents(atPath: (folder as NSString).appendingPathComponent(name)),
                  let meta = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let call = meta["toolUseId"] as? String, calls.contains(call) else { continue }
            let log = (folder as NSString).appendingPathComponent(String(name.dropLast(".meta.json".count)) + ".jsonl")
            let before = known[call]
            guard let read = OrcaAgentFeed.read(log, from: before?.offset ?? 0, first: 0, sidechain: true) else { continue }
            let model = OrcaAgentTranscript.modelWord(meta["model"] as? String)
            let background = meta["requestShape"] as? String == "background"
            let finished = meta["finished"] as? Bool
            // A batch of only hidden records still moves the offset, so its bytes aren't read again.
            let changed = before == nil || read.restarted || read.offset != before?.offset
                || !read.batch.items.isEmpty || !read.batch.toolResults.isEmpty
                || before?.model != (model ?? before?.model) || before?.finished != (finished ?? before?.finished)
                || (background && before?.background == false)
            guard changed else { continue }
            reads.append(Read(call: call, batch: read.batch, offset: read.offset, restarted: read.restarted,
                              model: model, background: background, finished: finished))
        }
        return reads
    }
}

/// What an AskUserQuestion call asks: its questions, each with a short header, its options and their hints.
struct OrcaAgentAsk: Equatable {
    struct Question: Equatable {
        var header: String
        var text: String
        var options: [Option]
        var multi: Bool
    }

    struct Option: Equatable {
        var label: String
        var hint: String?
    }

    var questions: [Question]

    static func of(_ input: [String: Any]) -> OrcaAgentAsk? {
        let questions = (input["questions"] as? [[String: Any]] ?? []).compactMap { question -> Question? in
            guard let text = question["question"] as? String else { return nil }
            let options = (question["options"] as? [[String: Any]] ?? []).compactMap { option -> Option? in
                guard let label = option["label"] as? String else { return nil }
                let hint = (option["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                return Option(label: label, hint: hint)
            }
            let header = (question["header"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Question"
            return Question(header: header, text: text, options: options, multi: question["multiSelect"] as? Bool == true)
        }
        return questions.isEmpty ? nil : OrcaAgentAsk(questions: questions)
    }

    /// The answers in a result's `toolUseResult`, in the order of its questions.
    static func answers(_ used: Any?) -> [String]? {
        guard let used = used as? [String: Any], let answers = used["answers"] as? [String: Any] else { return nil }
        let order = (used["questions"] as? [[String: Any]] ?? []).compactMap { $0["question"] as? String }
        let given = order.isEmpty ? Array(answers.keys).sorted() : order
        let words = given.compactMap { answers[$0].map { "\($0)" } }
        return words.isEmpty ? nil : words
    }
}

/// Your answer to one question: one of its options (numbered from 1), your own words, or several options.
enum OrcaAgentAnswer: Equatable {
    case option(Int)
    case other(String)
    case many(Set<Int>)
}

/// What /context printed: tokens used of the window, and each part's share.
struct OrcaAgentContext: Equatable {
    struct Part: Equatable {
        var name: String
        var tokens: String
        var percent: Double
        var color: UInt32?
    }

    var used: String
    var limit: String
    var percent: Int
    var parts: [Part]

    static func parse(_ printed: String) -> OrcaAgentContext? {
        let plain = OrcaAgentANSI.strip(printed)
        guard plain.lowercased().contains("context usage"),
              let total = plain.firstMatch(of: /([\d.]+[kKmM]?)\s*\/\s*([\d.]+[kKmM]?)\s+tokens\s+\((\d+)%\)/) else { return nil }
        var parts: [Part] = []
        let part = /\x1B\[38;2;(\d+);(\d+);(\d+)m[⛁⛶⛝](?:\x1B\[39m)? ([A-Za-z][^:\x1B]*): (?:\x1B\[[0-9;]*m)?([\d.]+[kKmM]?)(?: tokens)? \(([\d.]+)%\)/
        for line in printed.split(separator: "\n") {
            guard let found = line.matches(of: part).last else { continue }
            let rgb = [found.1, found.2, found.3].compactMap { UInt32($0) }
            let color = rgb.count == 3 ? rgb[0] << 16 | rgb[1] << 8 | rgb[2] : nil
            parts.append(Part(name: String(found.4), tokens: String(found.5), percent: Double(found.6) ?? 0, color: color))
        }
        // Printed without colors: the same rows, plain.
        if parts.isEmpty {
            let row = /^[\s⛀⛁⛶⛝]*([A-Za-z][^:]*): ([\d.]+[kKmM]?)(?: tokens)? \(([\d.]+)%\)\s*$/
            for line in plain.split(separator: "\n") {
                guard let found = line.wholeMatch(of: row) else { continue }
                parts.append(Part(name: String(found.1), tokens: String(found.2), percent: Double(found.3) ?? 0, color: nil))
            }
        }
        return OrcaAgentContext(used: String(total.1), limit: String(total.2), percent: Int(total.3) ?? 0, parts: parts)
    }
}
#endif
