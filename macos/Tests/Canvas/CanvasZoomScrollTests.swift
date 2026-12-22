#if os(macOS)
import AppKit
import Testing
@testable import Lostty

@MainActor
struct CanvasZoomScrollTests {
    private func scroll(_ dy: Int32, phase: Int64, command: Bool = true) -> NSEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)!
        event.flags = command ? .maskCommand : []
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        return NSEvent(cgEvent: event)!
    }

    private func canvas() -> CanvasScrollView {
        let view = CanvasScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.magnification = 1
        return view
    }

    private func swipe(_ view: CanvasScrollView, by dy: Int32, command: Bool = true) {
        view.scrollWheel(with: scroll(0, phase: 1, command: command))
        for _ in 0..<10 { view.scrollWheel(with: scroll(dy, phase: 2, command: command)) }
        view.scrollWheel(with: scroll(0, phase: 4, command: command))
    }

    @Test func commandScrollZoomsOneWayAndBack() {
        let view = canvas()
        swipe(view, by: 3)
        let one = view.magnification
        #expect(one != 1)
        swipe(view, by: -3)
        #expect(abs(view.magnification - 1) < 0.001)
        // wex's rate: a 30pt swipe zooms by e^0.3.
        #expect(abs(abs(log(one)) - 0.3) < 0.001)
    }

    @Test func aClickNearActualSizeGoesThereWithoutMovingWhatsUnderIt() {
        for zoom in [1.017, 0.8, 1.25] {
            let view = canvas()
            view.contentView.scroll(to: CGPoint(x: 900, y: 700))
            view.magnification = zoom
            let point = NSPoint(x: 310, y: 420)
            let under = view.document.convert(point, from: nil)
            view.zoomToActual(around: point)
            let now = view.document.convert(point, from: nil)
            #expect(view.magnification == 1)
            #expect(abs(now.x - under.x) < 1 && abs(now.y - under.y) < 1)
        }
        #expect(CanvasZoom.nearActual.contains(1.017))
        #expect(!CanvasZoom.nearActual.contains(0.5))
    }

    @Test func zoomedBarUsesOnlyTheVisiblePartOfAButton() {
        let view = canvas()
        let lane = NSView(frame: NSRect(x: 30, y: 40, width: 80, height: 30))
        view.document.addSubview(lane)
        let button = OrcaBarClickView(frame: NSRect(x: 50, y: 0, width: 60, height: 30))
        lane.addSubview(button)
        for zoom in [0.5, 0.95, 1.5] {
            view.magnification = zoom
            lane.scrollToVisible(lane.bounds)
            let inside = button.convert(NSPoint(x: 10, y: 15), to: view)
            let clipped = button.convert(NSPoint(x: 45, y: 15), to: view)
            #expect(OrcaBarClickView.find(in: view, at: inside) === button)
            #expect(OrcaBarClickView.find(in: view, at: clipped) == nil)
        }
        button.isHidden = true
        #expect(OrcaBarClickView.find(in: lane, at: NSPoint(x: 60, y: 15)) == nil)
    }

    @Test func plainScrollPansInstead() {
        let view = canvas()
        swipe(view, by: 10, command: false)
        #expect(view.magnification == 1)
    }

    @Test func aScrollSoonAfterAPanPansOn() {
        let view = canvas()
        #expect(!view.panCarriesOn())
        swipe(view, by: 10, command: false)
        #expect(view.panCarriesOn())
        #expect(!view.panCarriesOn(now: Date().addingTimeInterval(CanvasScrollView.panCarry + 0.1)))
    }

    private func momentum(_ dy: Int32, phase: Int64) -> NSEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)!
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: phase)
        return NSEvent(cgEvent: event)!
    }

    @Test func aPanStillInMotionCarriesOn() {
        let view = canvas()
        swipe(view, by: 10, command: false)
        view.scrollWheel(with: momentum(10, phase: 2))
        #expect(view.drawn != nil)
        #expect(view.panCarriesOn())
    }

    @Test func fingersRestingOnTheTrackpadAreNoPan() {
        let view = canvas()
        view.scrollWheel(with: scroll(0, phase: 128, command: false))
        #expect(!view.panCarriesOn())
        view.scrollWheel(with: scroll(0, phase: 8, command: false))
        #expect(!view.panCarriesOn())
        #expect(view.drawn == nil)
    }

    @Test func aClickEndsThePan() {
        let view = canvas()
        swipe(view, by: 10, command: false)
        view.clickEndsPan()
        #expect(!view.panCarriesOn())
    }

    @Test func aClickDropsWhatIsLeftOfTheMomentum() {
        let view = canvas()
        swipe(view, by: 10, command: false)
        view.scrollWheel(with: momentum(10, phase: 2))
        view.clickEndsPan()
        view.scrollWheel(with: momentum(10, phase: 2))
        #expect(view.drawn == nil)
        #expect(!view.panCarriesOn())
    }

    @Test func aNewSwipeAfterAClickPansAgain() {
        let view = canvas()
        swipe(view, by: 10, command: false)
        view.clickEndsPan()
        swipe(view, by: 10, command: false)
        #expect(view.panCarriesOn())
    }

    /// One rule for panes, the tickets panel and card panels (C-07): over the focused view a swipe
    /// scrolls it, over any other it pans; ⌥ swaps them, ⌘ or ⌃ zooms.
    @Test func aScrollIsClaimedOnlyByTheFocusedViewWithoutModifiers() {
        let view = canvas()
        func start(_ flags: CGEventFlags) -> NSEvent {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 0, wheel2: 0, wheel3: 0)!
            event.flags = flags
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: 1)
            return NSEvent(cgEvent: event)!
        }
        #expect(view.claims(start([]), focused: true))
        #expect(!view.claims(start([]), focused: false))
        #expect(view.claims(start(.maskAlternate), focused: false))
        #expect(!view.claims(start(.maskAlternate), focused: true))
        #expect(!view.claims(start(.maskCommand), focused: true))
        #expect(!view.claims(start(.maskControl), focused: true))
    }
}
#endif
