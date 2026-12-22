#if os(macOS)
import AppKit
import Testing
@testable import Lostty

@MainActor
struct ShownViewTests {
    /// A stack card's other tabs are out of the view tree but not hidden, so
    /// they took the clicks meant for the bottom bar.
    @Test func aPaneOutOfTheViewTreeIsNotShown() {
        let host = NSView(), pane = NSView(), tab = NSView()
        host.addSubview(pane)
        host.addSubview(tab)
        #expect(pane.isShown(in: host) && tab.isShown(in: host))
        tab.removeFromSuperview()
        #expect(!tab.isHiddenOrHasHiddenAncestor)
        #expect(!tab.isShown(in: host))
        #expect(pane.isShown(in: host))
    }

    @Test func aHiddenPaneIsNotShown() {
        let host = NSView(), wrapper = NSView(), pane = NSView()
        host.addSubview(wrapper)
        wrapper.addSubview(pane)
        wrapper.isHidden = true
        #expect(!pane.isShown(in: host))
    }
}
#endif
