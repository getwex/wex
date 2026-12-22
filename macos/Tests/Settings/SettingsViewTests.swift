#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import Lostty

@MainActor
struct SettingsViewTests {
    @Test func theSidebarListsTheSixPanesInOrder() {
        #expect(SettingsPane.allCases.map(\.title)
            == ["Appearance", "Terminal", "Quick Messages", "Agents", "Notifications", "Updates"])
    }

    @Test func zoneColourPreviewsInItsOwnColourNotCoral() {
        #expect(AccentColor.zone.preview != CardAccent.coral)
        #expect(AccentColor.blue.preview == AccentColor.blue.fixed)
    }

    @Test func hazeJoinsTheRosterBesideASCIIAndKeepsIt() {
        #expect(WorkingAnimation.allCases.map(\.title)
            == ["ASCII", "Haze", "Hairline sweep", "Edge orbit", "Breathe", "Scan", "Off"])
        #expect(WorkingAnimation.haze.isInHeader && WorkingAnimation.smoke.isInHeader)
        #expect(!WorkingAnimation.sweep.isInHeader && !WorkingAnimation.off.isInHeader)
    }

    @Test func hazeIsSavedAndReadBack() throws {
        let defaults = try #require(UserDefaults(suiteName: "settings-drift-\(UUID())"))
        CardLookPreferences(defaults: defaults).animation = .haze
        #expect(CardLookPreferences(defaults: defaults).animation == .haze)
        // A pick saved under its first name, Drift, still reads as Haze.
        #expect(WorkingAnimation(rawValue: "drift") == .haze)
    }

    @Test func theEdgeGlowDrawsNothingForHaze() {
        let glow = CardWorkingGlow(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        let drawn = { glow.layer?.sublayers?.first?.sublayers?.count ?? 0 }
        glow.show(.sweep, color: CardAccent.coral)
        glow.layoutSubtreeIfNeeded()
        #expect(drawn() == 1)
        glow.show(.haze, color: CardAccent.coral)
        #expect(drawn() == 0)
    }

    /// The band wraps round seamlessly: the frame at the end of a period is
    /// the frame at its start.
    @Test func theHazeBandLoops() throws {
        func frame(_ time: TimeInterval, still: Bool = false) throws -> NSBitmapImageRep {
            let renderer = ImageRenderer(content: WorkingHaze(color: CardAccent.coral, time: time, still: still)
                .frame(width: 120, height: 20).background(Color.black))
            return try #require(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init))
        }
        let start = try frame(0), end = try frame(WorkingHaze.period), middle = try frame(WorkingHaze.period / 3)
        #expect(start.tiffRepresentation == end.tiffRepresentation)
        #expect(start.tiffRepresentation != middle.tiffRepresentation)
        let paused = try frame(0, still: true)
        let later = try frame(WorkingHaze.period / 3, still: true)
        #expect(paused.tiffRepresentation == later.tiffRepresentation)
        #expect(paused.tiffRepresentation != start.tiffRepresentation)
    }

    @Test func lineSpacingMovesTheSampleRowsApart() {
        let heights = [nil, "10%", "20%", "30%"].map { spacing in
            let sample = TerminalFontSample(settings: TerminalFontSettings(cellHeight: spacing))
            return NSHostingView(rootView: sample).fittingSize.height
        }
        for (normal, larger) in zip(heights, heights.dropFirst()) {
            #expect(larger > normal)
        }
    }

    @Test(arguments: SettingsPane.allCases)
    func paneContentFitsOrScrollsToTheEnd(_ pane: SettingsPane) throws {
        let defaults = try #require(UserDefaults(suiteName: "settings-panes"))
        let view = SettingsView(
            observer: ObserverPreferences(defaults: defaults),
            font: TerminalFontPreferences(configURL: { nil }, reloadConfig: {}),
            updates: UpdatePreferences(defaults: defaults),
            sleep: SleepPreferences(defaults: defaults),
            notifications: NotificationPreferences(defaults: defaults, marker: nil),
            hasUpdateFeed: true, observesTurns: true, isCore: false, pane: pane)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        #expect(host.fittingSize == NSSize(width: 720, height: 520))
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(scrollView(in: host))
        let document = try #require(scroll.documentView)
        let viewport = scroll.contentSize
        let paneHeight: CGFloat = 520 - 48
        #expect(abs(viewport.height - paneHeight) < 0.5)
        let content = NSHostingView(rootView: view.paneContent(for: pane).frame(width: viewport.width))
        let height = content.fittingSize.height
        #expect(height > 0)
        #expect(document.bounds.height + 1 >= height)
        if height > paneHeight {
            document.scrollToVisible(NSRect(x: 0, y: height - 1, width: 1, height: 1))
            #expect(scroll.documentVisibleRect.maxY + 1 >= height)
        }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }

    @Test func switchChangesTheUpdatePreference() throws {
        let defaults = try #require(UserDefaults(suiteName: "settings-switch-\(UUID())"))
        let updates = UpdatePreferences(defaults: defaults)
        let control = SettingsSwitch(label: "Install updates automatically",
                                     isOn: Binding(get: { updates.installsAutomatically },
                                                   set: { updates.installsAutomatically = $0 }))
        try click(control.disabled(true))
        #expect(UpdatePreferences.installsAutomatically(in: defaults))
        try click(control)
        #expect(!UpdatePreferences.installsAutomatically(in: defaults))
        try click(control)
        #expect(UpdatePreferences.installsAutomatically(in: defaults))
    }

    @Test func segmentsAndStepperDispatchTheirOwnActions() throws {
        var selected = 0
        let segments = SettingsSegmented(label: "Detail", choices: [(0, "Full"), (1, "Lean")],
                                         selection: Binding(get: { selected }, set: { selected = $0 }))
        try click(segments, fraction: 0.75)
        #expect(selected == 1)
        try click(segments, fraction: 0.25)
        #expect(selected == 0)
        var size = 13
        let stepper = SettingsStepper(label: "Size", value: "13 pt", decrease: { size -= 1 }, increase: { size += 1 })
        try click(stepper, fraction: 0.9)
        #expect(size == 14)
        try click(stepper, fraction: 0.1)
        #expect(size == 13)
    }

    /// Send events only to this transparent window. SwiftUI tracks button releases in an ordered window.
    private func click(_ control: some View, fraction: CGFloat = 0.5) throws {
        let host = NSHostingView(rootView: control)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        window.displayIfNeeded()
        let point = NSPoint(x: host.bounds.width * fraction, y: host.bounds.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }
    }
}
#endif
