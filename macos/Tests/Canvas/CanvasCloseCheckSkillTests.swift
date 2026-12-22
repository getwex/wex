#if os(macOS)
import Foundation
import Testing
@testable import Lostty

@MainActor
struct CanvasCloseCheckSkillTests {
    private func home(with skills: [String]) throws -> String {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("close-check-\(UUID().uuidString)")
        for skill in skills {
            let folder = home.appendingPathComponent(".claude/skills/\(skill)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("---\n".utf8).write(to: folder.appendingPathComponent("SKILL.md"))
        }
        return home.path
    }

    @Test func asksWithTheWexSkill() throws {
        let home = try home(with: ["wex-close-check", "lostty-close-check"])
        defer { try? FileManager.default.removeItem(atPath: home) }
        #expect(CanvasCloseCheck.installedSkill(for: .claude, home: home) == "wex-close-check")
        #expect(CanvasCloseCheck.prompt(for: .claude, home: home) == "/wex-close-check")
        #expect(CanvasCloseCheck.prompt(for: .codex, home: home) == "Use the wex-close-check skill.")
    }

    @Test func fallsBackToTheSkillFromBeforeTheRename() throws {
        let home = try home(with: ["lostty-close-check"])
        defer { try? FileManager.default.removeItem(atPath: home) }
        #expect(CanvasCloseCheck.installedSkill(for: .claude, home: home) == "lostty-close-check")
        #expect(CanvasCloseCheck.prompt(for: .claude, home: home) == "/lostty-close-check")
    }

    @Test func neitherInstalled() throws {
        let home = try home(with: [])
        #expect(CanvasCloseCheck.installedSkill(for: .claude, home: home) == nil)
        #expect(CanvasCloseCheck.prompt(for: .claude, home: home) == "/wex-close-check")
    }
}
#endif
