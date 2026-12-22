import Foundation
import Testing
@testable import Lostty

struct PaneEnvironmentTests {
    @Test func everyVariableGoesOutUnderBothNames() {
        let both = PaneEnvironment.withBothNames(["LOSTTY_SURFACE": "A", "WEX_BIN": "/b", "PATH": "/usr/bin"])
        #expect(both == [
            "LOSTTY_SURFACE": "A", "WEX_SURFACE": "A",
            "WEX_BIN": "/b", "LOSTTY_BIN": "/b",
            "PATH": "/usr/bin",
        ])
    }

    @Test func aNameAlreadySetKeepsItsValue() {
        let both = PaneEnvironment.withBothNames(["LOSTTY_START": "old", "WEX_START": "new"])
        #expect(both == ["LOSTTY_START": "old", "WEX_START": "new"])
    }

    @Test func readsWexFirst() {
        #expect(PaneEnvironment.value("LOSTTY_DEBUG_CANVAS", in: ["WEX_DEBUG_CANVAS": "2", "LOSTTY_DEBUG_CANVAS": "1"]) == "2")
        #expect(PaneEnvironment.value("LOSTTY_DEBUG_CANVAS", in: ["LOSTTY_DEBUG_CANVAS": "1"]) == "1")
        #expect(PaneEnvironment.value("WEX_DEBUG_CANVAS", in: ["LOSTTY_DEBUG_CANVAS": "1"]) == "1")
        #expect(PaneEnvironment.value("LOSTTY_DEBUG_CANVAS", in: [:]) == nil)
    }

    @Test func userVarsArriveUnderEitherName() {
        #expect(PaneEnvironment.userVarName("WEX_CLAUDE") == "LOSTTY_CLAUDE")
        #expect(PaneEnvironment.userVarName("LOSTTY_CLAUDE") == "LOSTTY_CLAUDE")
        #expect(PaneEnvironment.userVarName("GHOSTTY_SKIN") == "GHOSTTY_SKIN")
    }

    @Test func bothPrefixesAreOurs() {
        #expect(PaneEnvironment.isOurs("WEX_SURFACE"))
        #expect(PaneEnvironment.isOurs("LOSTTY_SURFACE"))
        #expect(!PaneEnvironment.isOurs("PATH"))
    }
}
