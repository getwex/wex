#if os(macOS)
import Testing
@testable import Lostty

struct WexNowLineTests {
    private func short(_ mood: TurnNow.Mood, _ text: String) -> [String?] {
        let line = WexNowLine.short(TurnNow(mood: mood, text: text, since: nil))
        return [line.tag, line.words]
    }

    @Test func theLineIsOneToThreeWords() {
        #expect(short(.waiting, "Asks you: Merge it into main now, or wait for the other terminal?") == ["Has a question", nil])
        #expect(short(.waiting, "Needs your OK: Run rm") == ["Needs OK", nil])
        #expect(short(.failed, "Stopped by an error") == ["Error", nil])
        #expect(short(.done, "Replied: The minimap redraws on every scroll, so I moved it") == [nil, "Replied"])
        #expect(short(.done, "Turn ended. Still running: tests") == [nil, "Turn ended"])
    }

    @Test func aStepIsSaidByItsKind() {
        #expect(WexNowLine.doing("Edit WexPages.swift") == "Editing WexPages")
        #expect(WexNowLine.doing("Reading index.html") == "Reading index")
        #expect(WexNowLine.doing("Search for \"smoke\"") == "Searching")
        #expect(WexNowLine.doing("Thinking") == "Thinking")
        #expect(WexNowLine.doing("Waiting for its helpers") == "Helpers working")
        #expect(WexNowLine.doing("Run the page tests, to see if the fix holds") == "Testing")
        #expect(WexNowLine.doing("Rebuild with the redraw nudge") == "Building")
        #expect(WexNowLine.doing("Commit both fixes and merge main in") == "Committing")
        #expect(WexNowLine.doing("Copy the kit to the scratchpad") == "Running a command")
    }
}
#endif
