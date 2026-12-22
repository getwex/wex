#if os(macOS)
import CryptoKit
import Foundation

/// Proof that a command in a terminal's output came from the `wex` CLI.
/// Anything a terminal prints can look like one (a log, a web page, a
/// file), so only those signed with a key that only this Mac's user can
/// read count. The CLI signs in src/cli/command_key.zig.
enum CommandSignature {
    static let fileName = "command.key"
    private static let keyLength = 32
    /// Looks only, and sent by shell code that can't sign.
    private static let unsigned: Set<String> = [
        SkinsConstants.userVarName, SkinsConstants.legacyUserVarName, "LOSTTY_PROJECT",
    ]

    /// This Mac's key, made the first time the app runs. nil in the test host.
    static let key: Data? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return nil }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wex")
        let key = loadKey(in: folder)
        if key == nil { Ghostty.logger.error("command key: couldn't read or make it; terminal commands are ignored") }
        return key
    }()

    /// The name handlers know (`LOSTTY_X`) for a command that counts; nil
    /// for one to ignore.
    static func handlerName(_ sent: String, value: String, key: Data?) -> String? {
        let parts = sent.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let name = PaneEnvironment.userVarName(parts[0])
        if parts.count == 1 { return unsigned.contains(name) ? name : nil }
        guard let key, parts[1] == signature(of: parts[0], value: value, key: key) else { return nil }
        return name
    }

    static func signature(of name: String, value: String, key: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: Data("\(name)\n\(value)".utf8), using: SymmetricKey(data: key))
            .prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The key in `folder`, made if there's none. Another copy of the app
    /// may be making it too: the first one in place wins.
    static func loadKey(in folder: URL) -> Data? {
        let file = folder.appendingPathComponent(fileName)
        if let key = read(file) { return key }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let draft = folder.appendingPathComponent("\(fileName).\(UUID().uuidString)")
        let made = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        guard fm.createFile(atPath: draft.path, contents: made, attributes: [.posixPermissions: 0o600]) else { return nil }
        defer { try? fm.removeItem(at: draft) }
        if link(draft.path, file.path) != 0, read(file) == nil {
            // Something that isn't a key is in its place.
            guard rename(draft.path, file.path) == 0 else { return nil }
        }
        return read(file)
    }

    private static func read(_ file: URL) -> Data? {
        guard let key = try? Data(contentsOf: file), key.count == keyLength else { return nil }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return key
    }
}
#endif
