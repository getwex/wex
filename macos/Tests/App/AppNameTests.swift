#if os(macOS)
import Foundation
import Testing

/// The app is branded Wex everywhere a user can see it. These read the
/// sources directly so they hold regardless of how the test host is built.
struct AppNameTests {
    // macos/Tests/App/<this file> → repository root.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private static func read(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func menuBarNameIsWex() throws {
        // CFBundleName feeds the menu bar's bold app name. Xcode generates it
        // from PRODUCT_NAME; the Swift module keeps the name Lostty.
        let pbxproj = try Self.read("macos/Lostty.xcodeproj/project.pbxproj")
        #expect(pbxproj.contains("path = Wex.app;"))
        #expect(!pbxproj.contains("path = Lostty.app;"))
        #expect(!pbxproj.contains("Ghostty.app"))
    }

    @Test func oldExecutablePathKeepsWorking() throws {
        // tmux sessions and Claude Code hooks from before the renames run
        // Contents/MacOS/lostty or ghostty; a build phase links both to the
        // new binary.
        let pbxproj = try Self.read("macos/Lostty.xcodeproj/project.pbxproj")
        #expect(pbxproj.contains("EXECUTABLE_NAME = wex;"))
        #expect(!pbxproj.contains("EXECUTABLE_NAME = lostty;"))
        #expect(!pbxproj.contains("EXECUTABLE_NAME = ghostty;"))
        #expect(pbxproj.contains(#"ln -sfh \"${EXECUTABLE_NAME}\" \"${TARGET_BUILD_DIR}/${EXECUTABLE_FOLDER_PATH}/lostty\""#))
        #expect(pbxproj.contains(#"ln -sfh \"${EXECUTABLE_NAME}\" \"${TARGET_BUILD_DIR}/${EXECUTABLE_FOLDER_PATH}/ghostty\""#))
    }

    @Test func hostAppBundleIsNamedWex() {
        // The unit tests are hosted by the app, so this is the shipped plist.
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return }
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String == "Wex")
    }

    @Test func mainMenuTitlesNeverSayGhostty() throws {
        let xib = try Self.read("macos/Sources/App/macOS/MainMenu.xib")
        let offenders = xib.split(separator: "\n").filter {
            $0.range(of: #"title="[^"]*Ghostty[^"]*""#, options: .regularExpression) != nil
        }
        #expect(offenders.isEmpty, "MainMenu.xib still titles: \(offenders)")
    }
}
#endif
