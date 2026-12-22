#if os(macOS)
import AppKit
import CoreImage
import SwiftUI

/// Over a pane while it sleeps (`PaneSleep`): the terminal as it was just
/// before, blurred and dimmed, with a ring and "Asleep" in the middle.
/// Claude's `/exit` and its resume run underneath, out of sight; while it
/// wakes the ring spins, and the cover stays until Claude has drawn its
/// input box, so it lifts onto Claude, not the resume command. Clicks pass
/// through to the pane, and a click there wakes it (`wakeClicked`); the
/// pointer over it lights the ring.
struct SleepVeil: View {
    /// The longest the cover waits for Claude's input box once Claude is back.
    static let linger: Duration = .seconds(8)

    let surfaceID: UUID
    let background: Color
    @ObservedObject private var sleep = PaneSleep.shared
    @State private var lingering = false
    @State private var hovering = false

    var body: some View {
        let phase = sleep.phase(surfaceID)
        ZStack {
            if phase != nil || lingering {
                SleepCover(picture: SleepSnapshots.shots[surfaceID], background: background, state: state(phase))
                    .overlay(SleepHoverProbe(hovering: $hovering))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: phase != nil || lingering)
        .onChange(of: phase) { old, new in
            guard case .waking(let agent) = old, new == nil else { return }
            lingering = true
            Task {
                let clock = ContinuousClock(), end = clock.now + Self.linger
                while clock.now < end, !Self.drawn(surfaceID, after: agent.resumeCommand) { try? await Task.sleep(for: .milliseconds(150)) }
                try? await Task.sleep(for: .milliseconds(250))
                lingering = false
                if sleep.phase(surfaceID) == nil { SleepSnapshots.shots[surfaceID] = nil }
            }
        }
    }

    /// Whether the new Claude has drawn its input box: a long rule of "─"
    /// below the resume command, as the old Claude's box can still be on
    /// screen above it.
    static func drawn(_ pane: UUID, after command: String) -> Bool {
        guard let view = PaneTyping.surface(pane) else { return true }
        return hasInputBox(TicketDelivery.screen(of: view), after: command)
    }

    static func hasInputBox(_ screen: String, after command: String) -> Bool {
        let lines = screen.split(separator: "\n", omittingEmptySubsequences: false)
        let key = command.prefix(24)
        let typed = lines.lastIndex { $0.contains(key) } ?? -1
        let rule = lines.lastIndex { $0.contains(String(repeating: "─", count: 20)) } ?? -1
        return rule > typed
    }

    private func state(_ phase: SleepPhase?) -> SleepCover.State {
        switch phase {
        case .fallingAsleep, .asleep: hovering ? .hover : .asleep
        case .waking, nil: .waking
        }
    }
}

/// The picture of the terminal, blurred and dimmed under a soft dark
/// vignette, with a ring in the middle and two lines under it (Gemini's
/// Open Ring Emblem). Under the pointer the ring turns coral round a dot;
/// waking, it spins. With no picture (the app restarted meanwhile), the
/// terminal's own background.
struct SleepCover: View {
    enum State { case asleep, hover, waking }

    let picture: CGImage?
    let background: Color
    let state: State
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let ink = Color(losttyHex: 0xF4F1F6)
    static let quiet = Color(losttyHex: 0x8C8496)
    static let coral = Color(losttyHex: 0xD97757)
    private static let veil = Color(losttyHex: 0x0C0B0E)

    var title: String {
        switch state {
        case .asleep: "Asleep"
        case .hover: "Wake terminal"
        case .waking: "Waking up…"
        }
    }

    var hint: String {
        switch state {
        case .asleep: "Click anywhere to wake"
        case .hover: "Click to resume"
        case .waking: "Restoring the conversation"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let small = geometry.size.width < 360
            ZStack {
                background
                if let picture {
                    let scale = NSScreen.main?.backingScaleFactor ?? 2
                    Image(decorative: picture, scale: scale)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                        .clipped()
                        .blur(radius: blur)
                        .saturation(saturation)
                        .colorMultiply(Color(white: brightness))
                }
                EllipticalGradient(
                    stops: [.init(color: Self.veil.opacity(0.78), location: 0),
                            .init(color: Self.veil.opacity(0.56), location: 0.58),
                            .init(color: Self.veil.opacity(0.44), location: 1)],
                    center: UnitPoint(x: 0.5, y: 0.48), startRadiusFraction: 0, endRadiusFraction: 0.78)
                VStack(spacing: 8) {
                    emblem(small: small)
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Self.ink)
                    Text(hint)
                        .font(.system(size: 11))
                        .foregroundStyle(state == .hover ? Self.ink : Self.quiet)
                        .padding(.top, -3)
                }
                .lineLimit(1)
                .fixedSize()
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state == .waking ? "Waking up" : "Asleep, click to wake")
    }

    private var blur: CGFloat {
        switch state {
        case .asleep: 1.4
        case .hover: 0.8
        case .waking: 0.6
        }
    }

    private var saturation: Double {
        switch state {
        case .asleep: 0.45
        case .hover: 0.65
        case .waking: 0.75
        }
    }

    private var brightness: Double {
        switch state {
        case .asleep: 0.75
        case .hover: 0.85
        case .waking: 0.88
        }
    }

    /// A round halo holding the hollow ring, the coral dot in it under the
    /// pointer, or the spinner while it wakes.
    private func emblem(small: Bool) -> some View {
        let halo: CGFloat = small ? 36 : 44
        let ring: CGFloat = small ? 15 : 18
        let lit = state != .asleep
        return ZStack {
            Circle().fill(lit ? Self.coral.opacity(state == .hover ? 0.14 : 0.10) : Color(losttyHex: 0x211E26).opacity(0.55))
            Circle().strokeBorder(lit ? Self.coral.opacity(state == .hover ? 0.45 : 0.28) : Self.quiet.opacity(0.24), lineWidth: 1)
            if state == .waking {
                SleepSpinner(size: ring + 2, still: reduceMotion)
            } else {
                Circle()
                    .strokeBorder(state == .hover ? Self.coral : Self.quiet, lineWidth: 2)
                    .frame(width: ring, height: ring)
                Circle()
                    .fill(Self.coral)
                    .frame(width: 6, height: 6)
                    .scaleEffect(state == .hover ? 1 : 0.3)
                    .opacity(state == .hover ? 1 : 0)
            }
        }
        .frame(width: halo, height: halo)
        .scaleEffect(state == .hover ? 1.05 : 1)
    }
}

/// Waking: a coral arc round a faint ring, turning every .85 s, a dot
/// pulsing in it. Still, a full coral ring round a steady dot.
private struct SleepSpinner: View {
    let size: CGFloat
    let still: Bool
    @State private var turned = false
    @State private var bright = false

    var body: some View {
        ZStack {
            Circle().strokeBorder(SleepCover.coral.opacity(still ? 1 : 0.22), lineWidth: 2)
            if !still {
                Circle()
                    .trim(from: 0, to: 0.25)
                    .stroke(SleepCover.coral, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .padding(1)
                    .rotationEffect(.degrees(turned ? 360 : 0))
            }
            Circle()
                .fill(SleepCover.coral)
                .frame(width: 5, height: 5)
                .opacity(still ? 1 : bright ? 1 : 0.45)
                .scaleEffect(still ? 1 : bright ? 1.1 : 0.85)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !still else { return }
            withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) { turned = true }
            withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) { bright = true }
        }
    }
}

/// Whether the pointer is over the cover, without taking its clicks: a
/// tracking area answers by where the pointer is, and the view hit-tests to
/// nothing, so the click reaches the pane beneath. Shows the pointing hand.
private struct SleepHoverProbe: NSViewRepresentable {
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.changed = { hovering = $0 }
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.changed = { hovering = $0 }
    }

    final class Probe: NSView {
        var changed: ((Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) {
            changed?(true)
            NSCursor.pointingHand.set()
        }

        override func mouseMoved(with event: NSEvent) { NSCursor.pointingHand.set() }

        override func mouseExited(with event: NSEvent) {
            changed?(false)
            NSCursor.arrow.set()
        }
    }
}

/// Each sleeping pane's terminal, copied just before its `/exit`.
@MainActor
enum SleepSnapshots {
    static var shots: [UUID: CGImage] = [:]

    /// A copy of the frame `view` shows now: Ghostty draws it into an
    /// IOSurface it sets as its layer's contents, and reuses that surface.
    static func take(_ view: NSView) -> CGImage? {
        let layers = [view.layer] + (view.layer?.sublayers ?? [])
        guard let surface = layers.lazy.compactMap({ $0?.contents as? IOSurface }).first else { return nil }
        let image = CIImage(ioSurface: surface)
        return CIContext().createCGImage(image, from: image.extent)
    }
}
#endif
