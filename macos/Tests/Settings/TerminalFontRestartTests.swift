#if os(macOS)
import Testing
@testable import Lostty

@MainActor
struct TerminalFontRestartTests {
    @Test func aFontWexHadAtLaunchShowsAtOnce() {
        #expect(TerminalFontRestart.verdict(family: "Menlo", atLaunch: ["Menlo"], now: ["Menlo"]) == .live)
        #expect(TerminalFontRestart.verdict(family: "JetBrains Mono", atLaunch: [], now: []) == .live)
    }

    @Test func aFontInstalledSinceLaunchAsksForARestart() {
        #expect(TerminalFontRestart.verdict(family: "SF Mono", atLaunch: ["Menlo"], now: ["Menlo", "SF Mono"]) == .restart)
    }

    @Test func aFontThatIsntInstalledSaysSo() {
        #expect(TerminalFontRestart.verdict(family: "SF Mono", atLaunch: ["Menlo"], now: ["Menlo"]) == .missing)
    }
}
#endif
