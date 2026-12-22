import Foundation

/// Since the Wex rename, a pane's variables go out as both `WEX_X` and
/// `LOSTTY_X`, so older CLI builds, hooks and scripts keep working. Readers
/// take `WEX_X` first. Shell user vars arrive under either name.
enum PaneEnvironment {
    static let prefix = "WEX_"
    static let legacyPrefix = "LOSTTY_"

    /// `environment` with a `WEX_X` twin for each `LOSTTY_X` (and the other
    /// way round), same value. A name already set is left as it is.
    static func withBothNames(_ environment: [String: String]) -> [String: String] {
        var both = environment
        for (key, value) in environment {
            guard let twin = twin(of: key), both[twin] == nil else { continue }
            both[twin] = value
        }
        return both
    }

    /// `LOSTTY_X` → `WEX_X`, `WEX_X` → `LOSTTY_X`, anything else nil.
    static func twin(of key: String) -> String? {
        if key.hasPrefix(legacyPrefix) { return prefix + key.dropFirst(legacyPrefix.count) }
        if key.hasPrefix(prefix) { return legacyPrefix + key.dropFirst(prefix.count) }
        return nil
    }

    /// `WEX_X`, else `LOSTTY_X`, for a `LOSTTY_X` or `WEX_X` name.
    static func value(_ key: String, in environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let legacy = key.hasPrefix(prefix) ? twin(of: key) ?? key : key
        return twin(of: legacy).flatMap { environment[$0] } ?? environment[legacy]
    }

    /// Whether `key` is one of ours, under either name.
    static func isOurs(_ key: String) -> Bool {
        key.hasPrefix(prefix) || key.hasPrefix(legacyPrefix)
    }

    /// A user var's name as the app's handlers know it: `WEX_X` → `LOSTTY_X`.
    static func userVarName(_ name: String) -> String {
        name.hasPrefix(prefix) ? twin(of: name) ?? name : name
    }
}
