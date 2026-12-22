#if os(macOS)
import Foundation

/// Hides keys in what you typed before the pin shows it: named key shapes,
/// passwords in links, the value after "password is", and long random runs.
/// A key in a picture, or of an odd shape, can't be caught. The turn-view
/// mod hides the same in a command (mods/lostty-sharpener/hooks/turn-view/mask.ts).
enum TurnMask {
    static func masked(_ text: String) -> String {
        let spans = (Self.shapes.flatMap { $0.spans(in: text) } + randomRuns(text)).sorted { $0.lowerBound < $1.lowerBound }
        var out = "", from = text.startIndex
        for span in spans where span.upperBound > from {
            // One key can match two shapes: it hides once.
            if span.lowerBound >= from { out += text[from..<span.lowerBound] + "••••" }
            from = span.upperBound
        }
        return out + text[from...]
    }

    private static func randomRuns(_ text: String) -> [Range<String.Index>] {
        long.spans(in: text).filter { span in
            let run = String(text[span])
            if commit.matches(run) || run.contains("--") || run.filter({ $0 == "/" }).count > 1 || words.all(in: run).count >= 3 { return false }
            return run.contains(where: \.isNumber) && run.contains(where: \.isUppercase) && run.contains(where: \.isLowercase)
                && entropy(run) >= 4
        }
    }

    private static func entropy(_ text: String) -> Double {
        let count = Double(text.count)
        return -Dictionary(grouping: text, by: \.self).values.reduce(0) { $0 + Double($1.count) / count * log2(Double($1.count) / count) }
    }

    private static let long = TurnPattern(#"(?<![\w/\-.=])[A-Za-z0-9_\-+/]{32,}={0,2}(?![\w/\-.])"#)
    private static let commit = TurnPattern(#"(?:[0-9a-f]{40}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$"#)
    private static let words = TurnPattern("[a-z]{4,}", [])

    // swiftlint:disable line_length
    private static let shapes = [
        TurnPattern(#"\bsk-(?:ant-|proj-|svcacct-)?[A-Za-z0-9_\-]{20,}"#, []),
        TurnPattern(#"\b(?:sk|rk|pk|whsec)_(?:live_|test_)?[A-Za-z0-9]{16,}"#, []),
        TurnPattern(#"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_\w{30,})"#, []),
        TurnPattern(#"\b(?:AIza[\w\-]{30,}|AQ\.[\w\-]{30,}|ya29\.[\w\-]{20,}|GOCSPX-[\w\-]{20,})"#, []),
        TurnPattern(#"\bxox[abprs]-[\w\-]{10,}"#, []),
        TurnPattern(#"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#, []),
        TurnPattern(#"\bsb(?:p|_secret|_publishable)_[\w\-]{20,}"#, []),
        TurnPattern(#"\beyJ[\w\-]{10,}\.[\w\-]{10,}\.[\w\-]{5,}"#, []),
        TurnPattern(#"\b(?:figd|glpat|npm|hf|r8|xai|gsk|pplx|bb_live|fo1|FlyV1|phc|phx|re|tvly|fc|dop_v1)[_\-][\w\-]{20,}"#, []),
        TurnPattern(#"-----BEGIN [A-Z ]*PRIVATE KEY-----(?:[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----|[\s\S]*)"#, []),
        TurnPattern(#"\b\w+://[^/\s:@]+:(?<v>[^@\s/]{6,})@"#, []),
        TurnPattern(#"(?:(?:api|access|private)[ _-]?key|secret|token|password|passcode|passwd|pwd|auth)(?:_(?:access_)?key)?\b["']?\s*(?:is|=|:)\s*["']?(?<v>(?=\S*\d)(?!\$)[A-Za-z0-9_\-+/=.!@#$%^&*~?]{8,})"#),
        TurnPattern(#"\b(?:authorization: *\w+ |(?:bearer|basic) (?=\S*\d))(?<v>(?!\$)[\w\-.~+/=]{12,})"#),
    ]
    // swiftlint:enable line_length
}
#endif
