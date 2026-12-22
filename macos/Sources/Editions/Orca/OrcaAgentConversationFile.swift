#if os(macOS)
import Foundation

/// The conversation file of a pane's Claude when no hook has named it: one that ran on through a Wex
/// restart, or that the hooks haven't reported yet. Claude Code names each running session's id and
/// folder in `<config>/sessions/<pid>.json`.
enum OrcaAgentConversationFile {
    private struct Session: Decodable {
        var sessionId: String
        var cwd: String?
    }

    /// The file of the Claude running in `pane`, else of conversation `saved` (the one it last finished a
    /// turn in). Blocking.
    nonisolated static func find(inPane pane: UUID, saved: String?, roots: [String]) -> String? {
        if let pid = AgentProcess.pid(of: .claude, inPane: pane),
           let found = running(pid, roots: roots) { return found }
        return saved.flatMap { path(of: $0, cwd: nil, roots: roots) }
    }

    /// Process `pid`'s session, under the config folder whose `sessions` names it.
    nonisolated static func running(_ pid: pid_t, roots: [String]) -> String? {
        for root in roots {
            let file = (root as NSString).deletingLastPathComponent + "/sessions/\(pid).json"
            guard let data = FileManager.default.contents(atPath: file),
                  let session = try? JSONDecoder().decode(Session.self, from: data) else { continue }
            return path(of: session.sessionId, cwd: session.cwd, roots: [root] + roots.filter { $0 != root })
        }
        return nil
    }

    /// `<root>/<project>/<id>.jsonl`: the project folder that has it, else, for a session that hasn't
    /// written yet, the folder Claude names after `cwd` in the first root.
    nonisolated static func path(of id: String, cwd: String?, roots: [String]) -> String? {
        guard UUID(uuidString: id) != nil else { return nil }
        let files = FileManager.default
        for root in roots {
            for project in (try? files.contentsOfDirectory(atPath: root)) ?? [] {
                let path = "\(root)/\(project)/\(id).jsonl"
                if files.fileExists(atPath: path) { return path }
            }
        }
        guard let cwd, let root = roots.first else { return nil }
        return "\(root)/\(project(cwd))/\(id).jsonl"
    }

    /// Claude's project folder for `cwd`: each character but a letter or digit becomes `-`.
    nonisolated static func project(_ cwd: String) -> String {
        String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }
}
#endif
