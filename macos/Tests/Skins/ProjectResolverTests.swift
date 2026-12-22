#if os(macOS)
import Foundation
import Testing
@testable import Lostty

struct ProjectResolverTests {
    /// Builds a throwaway tree and returns its canonical root.
    private func makeTree(rootIsGitRepo: Bool = false) throws -> String {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("skins-resolver-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        let root = ProjectResolver.canonical(base)
        for dir in ["projectrepos/cedar/app", "projectrepos/cedar-labs/site", "projectrepos/Birch/src", "plain/dir"] {
            try FileManager.default.createDirectory(atPath: "\(root)/\(dir)", withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(atPath: "\(root)/projectrepos/cedar/.git", withIntermediateDirectories: true)
        // A `.git` *file* (worktrees, submodules) also marks a repo root.
        FileManager.default.createFile(atPath: "\(root)/projectrepos/Birch/.git", contents: Data())
        try FileManager.default.createSymbolicLink(
            atPath: "\(root)/link-to-cedar", withDestinationPath: "\(root)/projectrepos/cedar")
        if rootIsGitRepo {
            try FileManager.default.createDirectory(atPath: "\(root)/.git", withIntermediateDirectories: true)
        }
        return root
    }

    @Test func configuredMatchWinsAndRespectsComponentBoundaries() throws {
        let root = try makeTree()
        let resolver = ProjectResolver(matches: [
            SkinMatch(path: "\(root)/projectrepos/cedar", skin: "cedar"),
            SkinMatch(path: "\(root)/projectrepos/cedar-labs", skin: "labs"),
        ], auto: true, home: "/nonexistent-home")
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/cedar") == .configured("cedar"))
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/cedar/app") == .configured("cedar"))
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/cedar-labs/site") == .configured("labs"))
    }

    @Test func longestMatchWins() throws {
        let root = try makeTree()
        let resolver = ProjectResolver(matches: [
            SkinMatch(path: "\(root)/projectrepos", skin: "generic"),
            SkinMatch(path: "\(root)/projectrepos/cedar", skin: "cedar"),
        ], auto: true, home: "/nonexistent-home")
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/cedar/app") == .configured("cedar"))
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/Birch") == .configured("generic"))
    }

    @Test func symlinksDotsAndTrailingSlashes() throws {
        let root = try makeTree()
        let resolver = ProjectResolver(matches: [
            SkinMatch(path: "\(root)/projectrepos/cedar", skin: "cedar"),
        ], auto: false, home: "/nonexistent-home")
        #expect(resolver.resolve(pwd: "\(root)/link-to-cedar/app") == .configured("cedar"))
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/cedar/app/../app/") == .configured("cedar"))
    }

    @Test func autoSkinsUseTheGitRootName() throws {
        let root = try makeTree()
        let resolver = ProjectResolver(matches: [], auto: true, home: "/nonexistent-home")
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/Birch/src") == .auto(repoName: "Birch"))
        #expect(resolver.resolve(pwd: "\(root)/plain/dir") == .none)
        let noAuto = ProjectResolver(matches: [], auto: false, home: "/nonexistent-home")
        #expect(noAuto.resolve(pwd: "\(root)/projectrepos/Birch/src") == .none)
    }

    /// APFS is (usually) case-insensitive: a pwd whose case doesn't match the
    /// configured match path, or the on-disk casing, must still resolve —
    /// this can happen e.g. when a shell's $PWD was set before a directory
    /// was renamed to different casing.
    @Test func matchingIsCaseInsensitive() throws {
        let root = try makeTree()
        let resolver = ProjectResolver(matches: [
            SkinMatch(path: "\(root)/projectrepos/Cedar", skin: "cedar"),
        ], auto: true, home: "/nonexistent-home")
        #expect(resolver.resolve(pwd: "\(root)/PROJECTREPOS/cedar/APP") == .configured("cedar"))
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/cedar") == .configured("cedar"))
    }

    @Test func homeGitRootIsIgnored() throws {
        let root = try makeTree(rootIsGitRepo: true)
        let resolver = ProjectResolver(matches: [], auto: true, home: root)
        #expect(resolver.resolve(pwd: "\(root)/plain/dir") == .none)
        #expect(resolver.resolve(pwd: root) == .none)
        #expect(resolver.resolve(pwd: "\(root)/projectrepos/cedar/app") == .auto(repoName: "cedar"))
    }
}
#endif
