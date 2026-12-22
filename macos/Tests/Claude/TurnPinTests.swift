#if os(macOS)
import Testing
@testable import Lostty

struct TurnPinTests {
    @Test func theRequestShowsWhileItsOwnRowIsOnTheScreen() {
        let ask = "fix the  phone contact\ndeletes not reaching the Mac"
        #expect(TurnPin.shows(ask, on: "  Read ContactsSync.swift\n❯ fix the phone contact deletes not reaching the Mac\n⏺ On it."))
        #expect(TurnPin.shows(ask, on: "› fix the phone contact deletes"))
        #expect(!TurnPin.shows(ask, on: "  Read ContactsSync.swift\n⏺ Deletes sync now.\n❯ "))
        // Claude quoting your words isn't your request.
        #expect(!TurnPin.shows(ask, on: "⏺ You asked to fix the phone contact deletes not reaching the Mac"))
    }
}
#endif
