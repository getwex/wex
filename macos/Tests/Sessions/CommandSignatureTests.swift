#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct CommandSignatureTests {
    private let key = Data(0..<32)
    private let value = #"["done"]"#
    /// What the CLI sends for `value` (src/cli/command_key.zig).
    private let signed = "LOSTTY_TICKET.50cc7cf41374a3e3d7fdc406b4478118"

    @Test func aCommandTheCLISignedCounts() {
        #expect(CommandSignature.handlerName(signed, value: value, key: key) == "LOSTTY_TICKET")
        let wex = "WEX_TICKET." + CommandSignature.signature(of: "WEX_TICKET", value: value, key: key)
        #expect(CommandSignature.handlerName(wex, value: value, key: key) == "LOSTTY_TICKET")
    }

    @Test(arguments: [
        "LOSTTY_CLAUDE", "LOSTTY_USAGE", "LOSTTY_AGENT_USAGE", "LOSTTY_AGENT", "LOSTTY_TICKET",
        "LOSTTY_CLOSE_CHECK", "LOSTTY_CARD", "LOSTTY_VISUAL", "WEX_AGENT", "WEX_CLOSE_CHECK",
    ])
    func printedTextThatLooksLikeACommandDoesNot(_ name: String) {
        #expect(CommandSignature.handlerName(name, value: value, key: key) == nil)
        #expect(CommandSignature.handlerName(name + ".", value: value, key: key) == nil)
        #expect(CommandSignature.handlerName(name + ".00000000000000000000000000000000", value: value, key: key) == nil)
    }

    @Test func aSignatureIsForOneCommandAndOneKey() {
        #expect(CommandSignature.handlerName(signed, value: #"["blocked"]"#, key: key) == nil)
        #expect(CommandSignature.handlerName(signed.replacingOccurrences(of: "TICKET", with: "AGENT"), value: value, key: key) == nil)
        #expect(CommandSignature.handlerName(signed, value: value, key: Data(1..<33)) == nil)
        #expect(CommandSignature.handlerName(signed, value: value, key: nil) == nil)
    }

    @Test func looksNeedNoSignature() {
        for name in ["LOSTTY_SKIN", "GHOSTTY_SKIN", "LOSTTY_PROJECT"] {
            #expect(CommandSignature.handlerName(name, value: "x", key: key) == name)
        }
        #expect(CommandSignature.handlerName("WEX_SKIN", value: "x", key: nil) == "LOSTTY_SKIN")
    }

    @Test func theKeyIsMadeOnceAndIsPrivate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("command-key-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = try #require(CommandSignature.loadKey(in: folder))
        #expect(made.count == 32)
        #expect(CommandSignature.loadKey(in: folder) == made)
        let file = folder.appendingPathComponent(CommandSignature.fileName)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [CommandSignature.fileName])
        // One that isn't a key is replaced.
        try Data("short".utf8).write(to: file)
        #expect(CommandSignature.loadKey(in: folder)?.count == 32)
    }
}
#endif
