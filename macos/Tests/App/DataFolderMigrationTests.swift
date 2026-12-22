#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct DataFolderMigrationTests {
    private func home() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("data-folder-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ url: URL) -> String? {
        (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func linkTarget(_ url: URL) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }

    @Test func movesEachFolderAndLeavesALink() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let moves = DataFolderMigration.moves(home: home)
        for move in moves { try write(move.old.lastPathComponent, to: move.old.appendingPathComponent("file")) }

        for move in moves { #expect(DataFolderMigration.migrate(move)) }

        for move in moves {
            #expect(read(move.new.appendingPathComponent("file")) == move.old.lastPathComponent)
            #expect(linkTarget(move.old) == move.new.lastPathComponent)
            #expect(read(move.old.appendingPathComponent("file")) == move.old.lastPathComponent)
        }
    }

    @Test func coversTheThreeFolders() throws {
        let home = URL(fileURLWithPath: "/Users/someone")
        #expect(DataFolderMigration.moves(home: home).map { [$0.old.path, $0.new.path] } == [
            ["/Users/someone/Library/Application Support/Lostty", "/Users/someone/Library/Application Support/Wex"],
            ["/Users/someone/.config/lostty", "/Users/someone/.config/wex"],
            ["/Users/someone/Library/Caches/Lostty", "/Users/someone/Library/Caches/Wex"],
        ])
    }

    @Test func runsOnce() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let move = DataFolderMigration.moves(home: home)[1]
        try write("a", to: move.old.appendingPathComponent("config"))

        #expect(DataFolderMigration.migrate(move))
        #expect(!DataFolderMigration.migrate(move))
        #expect(read(move.new.appendingPathComponent("config")) == "a")
        #expect(linkTarget(move.old) == "wex")
    }

    @Test func aNewFolderAlreadyThereMovesAsideAndTheOldDataMovesIn() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let move = DataFolderMigration.moves(home: home)[0]
        try write("old", to: move.old.appendingPathComponent("file"))
        try write("new", to: move.new.appendingPathComponent("file"))
        let aside = move.new.deletingLastPathComponent().appendingPathComponent("Wex (before move)")

        #expect(DataFolderMigration.migrate(move))
        #expect(read(move.new.appendingPathComponent("file")) == "old")
        #expect(read(aside.appendingPathComponent("file")) == "new")
        #expect(linkTarget(move.old) == "Wex")
        #expect(!DataFolderMigration.migrate(move))
    }

    @Test func aSecondFolderMovedAsideTakesTheNextName() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let move = DataFolderMigration.moves(home: home)[0]
        let parent = move.new.deletingLastPathComponent()
        try write("x", to: parent.appendingPathComponent("Wex (before move)/file"))

        #expect(DataFolderMigration.aside(move.new).lastPathComponent == "Wex (before move 2)")
    }

    @Test func nothingToMoveCreatesNothing() throws {
        let home = try home()
        defer { try? FileManager.default.removeItem(at: home) }
        let move = DataFolderMigration.moves(home: home)[2]

        #expect(!DataFolderMigration.migrate(move))
        #expect(!FileManager.default.fileExists(atPath: move.old.path))
        #expect(!FileManager.default.fileExists(atPath: move.new.path))
    }
}
#endif
