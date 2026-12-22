#if os(macOS)
import Foundation

/// Runs `/usr/bin/git -C <dir> …` for the Branches panel. Blocking: call it
/// off the main thread.
///
/// A repo's own config can name programs for git to run. A folder someone
/// sent must not run one just because Wex looked at it, so the known ones
/// are off here. Not covered: a submodule's own filters, in the few calls that
/// ask for `--ignore-submodules=none` because they're about to delete.
enum Git {
    static let executable = "/usr/bin/git"

    private static let safe = [
        "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "log.showSignature=false",
        "-c", "diff.submodule=short",
    ]

    /// stdout when git exits 0; nil when it fails or takes longer than
    /// `timeout`. Reads never take `index.lock` (GIT_OPTIONAL_LOCKS=0), so
    /// they can't get in the way of git commands run in a pane.
    static func run(_ args: [String], in dir: String, timeout: TimeInterval = 5) -> String? {
        var command = 0
        while command + 2 < args.count, args[command] == "-c" { command += 2 }
        var args = args
        var filters: [String: String] = [:]
        if args.indices.contains(command), ["status", "diff", "worktree"].contains(args[command]) {
            guard let off = filtersOff(in: dir, timeout: timeout) else { return nil }
            filters = off
            var flags = args[command] == "diff" ? ["--no-ext-diff", "--no-textconv"] : []
            if args[command] != "worktree", !args.contains(where: { $0.hasPrefix("--ignore-submodules") }) {
                flags.append("--ignore-submodules=dirty")
            }
            args.insert(contentsOf: flags, at: command + 1)
        }
        guard let result = launch(args, in: dir, environment: filters, timeout: timeout), result.status == 0 else { return nil }
        return result.stdout
    }

    /// Settings that turn off each filter the repo's own config names; the
    /// user's own (git-lfs) stay on. nil when git can't read the config, or a
    /// name isn't plain ASCII: decoding could change it, and leave it on.
    private static func filtersOff(in dir: String, timeout: TimeInterval) -> [String: String]? {
        let list = ["config", "--show-scope", "--name-only", "-z", "--get-regexp", #"^filter\..*\.(clean|process)$"#]
        // git exits 1 when nothing matches.
        guard let result = launch(list, in: dir, environment: [:], timeout: timeout), result.status <= 1 else { return nil }
        let fields = result.stdout.split(separator: "\0").map(String.init)
        var names = Set<String>()
        for (scope, key) in zip(fields, fields.dropFirst()) where ["local", "worktree"].contains(scope) {
            guard key.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
            guard key.hasPrefix("filter."), let dot = key.lastIndex(of: ".") else { continue }
            names.insert(String(key[..<dot]))
        }
        // As variables, not `-c`: a name may hold "=".
        var environment: [String: String] = [:]
        let settings = names.flatMap { [($0 + ".clean", ""), ($0 + ".process", ""), ($0 + ".required", "false")] }
        for (index, setting) in settings.enumerated() {
            environment["GIT_CONFIG_KEY_\(index)"] = setting.0
            environment["GIT_CONFIG_VALUE_\(index)"] = setting.1
        }
        if !settings.isEmpty { environment["GIT_CONFIG_COUNT"] = String(settings.count) }
        return environment
    }

    private static func launch(
        _ args: [String], in dir: String, environment: [String: String], timeout: TimeInterval
    ) -> ProcessResult? {
        // A missing file can be fetched through a program the repo names.
        let quiet = ["GIT_OPTIONAL_LOCKS": "0", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1", "LC_ALL": "C"]
        return ProcessRunner.run(
            executable, ["-C", dir] + safe + args,
            environment: quiet.merging(environment) { _, new in new }, timeout: timeout)
    }
}
#endif
