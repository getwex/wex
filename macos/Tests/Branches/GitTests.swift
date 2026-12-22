#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct GitTests {
    @Test func runsGitInADirectory() throws {
        let repo = try TempRepo.make()
        let head = try #require(Git.run(["rev-parse", "--abbrev-ref", "HEAD"], in: repo.root))
        #expect(head == "main\n")
    }

    @Test func aFailingCommandIsNil() throws {
        let dir = try TempRepo.makeDirectory()
        #expect(Git.run(["rev-parse", "HEAD"], in: dir) == nil)
    }

    @Test func aReposOwnConfigCantRunAProgram() throws {
        let repo = try TempRepo.make()
        let ran = repo.root + "/ran"
        let program = repo.root + "/program.sh"
        try "#!/bin/sh\ntouch '\(ran)'\nexit 1\n".write(toFile: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program)
        try "*.txt filter=a=b diff=d\n".write(toFile: repo.root + "/.gitattributes", atomically: true, encoding: .utf8)
        try "one\n".write(toFile: repo.root + "/a.txt", atomically: true, encoding: .utf8)
        _ = try #require(Git.run(["add", "a.txt", ".gitattributes"], in: repo.root))
        let hooks = repo.root + "/.git/hooks"
        try FileManager.default.createDirectory(atPath: hooks, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: program, toPath: hooks + "/post-index-change")
        for key in ["core.fsmonitor", "filter.a=b.clean", "filter.a=b.process", "diff.d.textconv", "diff.d.command"] {
            _ = try #require(Git.run(["config", key, program], in: repo.root))
        }
        try "two\n".write(toFile: repo.root + "/a.txt", atomically: true, encoding: .utf8)
        #expect(Git.run(["status", "--porcelain"], in: repo.root)?.contains("a.txt") == true)
        #expect(Git.run(["-c", "core.quotePath=false", "diff"], in: repo.root)?.contains("+two") == true)
        #expect(!FileManager.default.fileExists(atPath: ran))
    }

    /// Decoding such a name can change it, so its filter would stay on.
    @Test(arguments: ["f\u{e9}", "fe\u{301}", "\u{301}f", "\u{200d}f"]) func aFilterNameThatIsNotPlainTextIsRefused(_ name: String) throws {
        let repo = try TempRepo.make()
        _ = try #require(Git.run(["config", "filter.\(name).clean", "/usr/bin/true"], in: repo.root))
        #expect(Git.run(["status", "--porcelain"], in: repo.root) == nil)
    }

    @Test func aMissingDirectoryIsNil() {
        #expect(Git.run(["status"], in: "/nonexistent/\(UUID().uuidString)") == nil)
    }
}
#endif
