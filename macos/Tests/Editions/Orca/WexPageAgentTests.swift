import Foundation
import Testing
@testable import Lostty

struct WexPageAgentTests {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func itsStateSitsBesideThePageAndIsKept() throws {
        let page = try folder().appendingPathComponent("index.html")
        #expect(WexPageAgent.state(for: page) == nil)
        let made = try #require(WexPageAgent.state(for: page, create: true))
        #expect(WexPageAgent.stateFile(for: page).lastPathComponent == "index.agent.json")
        #expect(WexPageAgent.state(for: page, create: true) == made)
    }

    @Test func aStateFileWithoutARealSessionIsIgnored() throws {
        let page = try folder().appendingPathComponent("index.html")
        try Data(#"{"session":"nope; rm"}"#.utf8).write(to: WexPageAgent.stateFile(for: page))
        #expect(WexPageAgent.state(for: page) == nil)
    }

    /// Runs the script with a stand-in for claude: how it was asked, and how it says it ended.
    @Test(arguments: [true, false]) func itResumesOnlyAConversationThisMacHas(known: Bool) throws {
        let folder = try folder()
        let claude = folder.appendingPathComponent("it's claude")
        let log = folder.appendingPathComponent("log")
        let arguments = folder.appendingPathComponent("arguments")
        try "#!/bin/sh\necho \"$2 $3\" >> '\(log.path)'\necho \"$*\" > '\(arguments.path)'\ncat > /dev/null\nexit 4\n"
            .write(to: claude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let project = folder.appendingPathComponent("config/projects/-a-page")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        if known { try Data().write(to: project.appendingPathComponent("abc.jsonl")) }
        // A page from someone else can bring files along: one named as a Python module must not run.
        let planted = folder.appendingPathComponent("planted")
        try "open('\(planted.path)', 'w')\n".write(to: folder.appendingPathComponent("json.py"), atomically: true, encoding: .utf8)
        let prompt = folder.appendingPathComponent("prompt")
        try "hello".write(to: prompt, atomically: true, encoding: .utf8)
        let exit = folder.appendingPathComponent("exit")
        let script = folder.appendingPathComponent("run.zsh")
        try WexPageAgent.script(claude: claude.path, folder: folder.path, session: "abc",
                                prompt: prompt.path, exit: exit.path)
            .write(to: script, atomically: true, encoding: .utf8)
        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/bin/zsh")
        run.arguments = ["-f", script.path]
        run.environment = ["CLAUDE_CONFIG_DIR": folder.appendingPathComponent("config").path]
        try run.run()
        run.waitUntilExit()
        #expect(try String(contentsOf: log, encoding: .utf8) == (known ? "--resume" : "--session-id") + " abc\n")
        #expect(try String(contentsOf: exit, encoding: .utf8) == "4\n")
        #expect(!FileManager.default.fileExists(atPath: planted.path))
        // Nor may the page's own .claude/settings.json hooks, or the servers in its .mcp.json.
        #expect(try String(contentsOf: arguments, encoding: .utf8).contains("--setting-sources user --strict-mcp-config"))
    }
}
