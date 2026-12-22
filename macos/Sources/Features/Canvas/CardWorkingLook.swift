#if os(macOS)
import AppKit
import QuartzCore
import SwiftUI

/// How a card shows that its agent is working, chosen in Settings.
enum WorkingAnimation: String, CaseIterable, Identifiable {
    case smoke
    /// Saved as "drift", its first name.
    case haze = "drift"
    case sweep, orbit, breathe, scan, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sweep: "Hairline sweep"
        case .orbit: "Edge orbit"
        case .breathe: "Breathe"
        case .scan: "Scan"
        case .smoke: "ASCII"
        case .haze: "Haze"
        case .off: "Off"
        }
    }

    /// Drawn in the card's header and the side menu row rather than on the card's edge.
    var isInHeader: Bool { self == .smoke || self == .haze }

    var detail: String {
        switch self {
        case .sweep: "A light runs along the working tab's and side menu row's bottom edge, or a lone terminal card's top edge."
        case .orbit: "A light circles the card's whole edge."
        case .breathe: "The card's edge glows in and out."
        case .scan: "A faint band moves down the card."
        case .smoke: "ASCII smoke drifts across the card's title bar and the side menu row."
        case .haze: "A soft haze of colour drifts across the card's title bar and the side menu row."
        case .off: "Only the turning dots beside the tab's title."
        }
    }
}

/// The colour of the active card's outline and the working animations.
enum AccentColor: String, CaseIterable, Identifiable {
    case coral, zone, blue, green, gold, violet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .coral: "Coral"
        case .zone: "Zone colour"
        case .blue: "Blue"
        case .green: "Green"
        case .gold: "Gold"
        case .violet: "Violet"
        }
    }

    /// Its colour; nil for the zone's, which each card looks up.
    /// The colour Settings previews it in: Zone colour as a sample zone's teal.
    var preview: NSColor {
        fixed ?? NSColor(srgbRed: 0x2E / 255, green: 0xB6 / 255, blue: 0xB0 / 255, alpha: 1)
    }

    var fixed: NSColor? {
        switch self {
        case .coral: CardAccent.coral
        case .zone: nil
        case .blue: NSColor(srgbRed: 0x7A / 255, green: 0xA2 / 255, blue: 0xF7 / 255, alpha: 1)
        case .green: NSColor(srgbRed: 0x69 / 255, green: 0xC0 / 255, blue: 0x82 / 255, alpha: 1)
        case .gold: NSColor(srgbRed: 0xE0 / 255, green: 0xAF / 255, blue: 0x68 / 255, alpha: 1)
        case .violet: NSColor(srgbRed: 0xB4 / 255, green: 0x8E / 255, blue: 0xF0 / 255, alpha: 1)
        }
    }
}

/// The active card's outline, the working animation, and their colour.
@MainActor
final class CardLookPreferences: ObservableObject {
    static let shared = CardLookPreferences()
    static let outlineKey = "WexCoralOutline"
    static let animationKey = "WexWorkingAnimation"
    static let colorKey = "WexAccentColor"

    private let defaults: UserDefaults

    @Published var coralOutline: Bool {
        didSet { defaults.set(coralOutline, forKey: Self.outlineKey) }
    }

    @Published var animation: WorkingAnimation {
        didSet { defaults.set(animation.rawValue, forKey: Self.animationKey) }
    }

    @Published var color: AccentColor {
        didSet { defaults.set(color.rawValue, forKey: Self.colorKey) }
    }

    init(defaults: UserDefaults = .ghostty) {
        self.defaults = defaults
        coralOutline = defaults.object(forKey: Self.outlineKey) as? Bool ?? true
        animation = defaults.string(forKey: Self.animationKey).flatMap(WorkingAnimation.init) ?? .smoke
        color = defaults.string(forKey: Self.colorKey).flatMap(AccentColor.init) ?? .coral
    }
}

enum CardAccent {
    static let coral = NSColor(srgbRed: 217 / 255, green: 119 / 255, blue: 87 / 255, alpha: 1)

    /// The colour Settings picks, for a card in a zone of `zone`'s colour
    /// (nil outside every zone, where Zone colour falls back to coral).
    @MainActor static func color(zone: NSColor?) -> NSColor {
        CardLookPreferences.shared.color.fixed ?? zone ?? coral
    }

    /// The bright head of a moving light in `color`.
    static func light(_ color: NSColor) -> NSColor {
        color.usingColorSpace(.sRGB)?.blended(withFraction: 0.35, of: .white) ?? color
    }
}

/// Over a card while its agent works: the edge animations (sweep, orbit,
/// breathe, scan) as Core Animation layers, so they cost the app nothing per
/// frame. Smoke and the turning dots live in the card's header. Takes no
/// clicks.
final class CardWorkingGlow: NSView {
    private var shown: WorkingAnimation = .off
    private var tint = CardAccent.coral
    private var drawnSize: CGSize = .zero
    private let clip = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        clip.masksToBounds = true
        clip.cornerCurve = .circular
        layer?.addSublayer(clip)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows `animation` in `color`, or nothing (`.off`).
    func show(_ animation: WorkingAnimation, color: NSColor) {
        let edge: WorkingAnimation = switch animation {
        case .sweep, .orbit, .breathe, .scan: animation
        case .smoke, .haze, .off: .off
        }
        guard edge != shown || color != tint else { return }
        shown = edge
        tint = color
        rebuild()
    }

    override func layout() {
        super.layout()
        guard bounds.size != drawnSize else { return }
        rebuild()
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func rebuild() {
        drawnSize = bounds.size
        clip.sublayers?.forEach { $0.removeFromSuperlayer() }
        layer?.sublayers?.filter { $0 !== clip }.forEach { $0.removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = bounds
        clip.cornerRadius = CardView.cornerRadius
        switch shown {
        case .sweep: addSweep()
        case .orbit: addOrbit()
        case .breathe: addBreathe()
        case .scan: addScan()
        case .smoke, .haze, .off: break
        }
        CATransaction.commit()
    }

    /// A 2pt coral track along the top, a light running along it every 1.3s.
    private func addSweep() {
        let track = CALayer()
        track.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 2)
        track.backgroundColor = tint.withAlphaComponent(reduceMotion ? 0.55 : 0.14).cgColor
        track.masksToBounds = true
        clip.addSublayer(track)
        guard !reduceMotion else { return }
        let bar = CAGradientLayer()
        let width = bounds.width * 0.4
        bar.frame = CGRect(x: 0, y: 0, width: width, height: 2)
        bar.startPoint = CGPoint(x: 0, y: 0.5)
        bar.endPoint = CGPoint(x: 1, y: 0.5)
        bar.colors = [NSColor.clear, tint, CardAccent.light(tint), NSColor.clear].map(\.cgColor)
        track.addSublayer(bar)
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = -1.1 * width + width / 2
        run.toValue = 2.6 * width + width / 2
        run.duration = 1.3
        run.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
        run.repeatCount = .infinity
        bar.add(run, forKey: "sweep")
    }

    /// The card's edge as a 1.5pt stroke, for orbit and breathe.
    private func edge() -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.frame = bounds
        let inset = bounds.insetBy(dx: 0.75, dy: 0.75)
        let radius = max(0, CardView.cornerRadius - 0.75)
        shape.path = CGPath(roundedRect: inset, cornerWidth: radius, cornerHeight: radius, transform: nil)
        shape.fillColor = nil
        shape.strokeColor = NSColor.black.cgColor
        shape.lineWidth = 1.5
        return shape
    }

    /// A coral light with a fading tail circling the edge every 2.4s.
    private func addOrbit() {
        guard !reduceMotion else {
            let still = edge()
            still.strokeColor = tint.withAlphaComponent(0.6).cgColor
            layer?.addSublayer(still)
            return
        }
        let holder = CALayer()
        holder.frame = bounds
        holder.mask = edge()
        let side = hypot(bounds.width, bounds.height)
        let light = CAGradientLayer()
        light.type = .conic
        light.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 0.5, y: 0)
        light.colors = [NSColor.clear, NSColor.clear, tint, CardAccent.light(tint), NSColor.clear].map(\.cgColor)
        light.locations = [0, 0.7, 0.85, 0.9, 0.96]
        holder.addSublayer(light)
        layer?.addSublayer(holder)
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = 2.4
        turn.repeatCount = .infinity
        light.add(turn, forKey: "orbit")
    }

    /// The edge glowing coral in and out, .95s each way.
    private func addBreathe() {
        let glow = edge()
        glow.strokeColor = tint.cgColor
        glow.lineWidth = 1
        glow.shadowColor = tint.cgColor
        glow.shadowRadius = 7
        glow.shadowOffset = .zero
        glow.shadowOpacity = 0.35
        layer?.addSublayer(glow)
        guard !reduceMotion else {
            glow.opacity = 0.6
            return
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.3
        fade.toValue = 1
        fade.duration = 0.95
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(fade, forKey: "breathe")
    }

    /// A faint coral band moving down the card every 2.6s.
    private func addScan() {
        guard !reduceMotion else { return }
        let band = CAGradientLayer()
        band.frame = CGRect(x: 0, y: -40, width: bounds.width, height: 38)
        band.colors = [NSColor.clear, tint.withAlphaComponent(0.10), NSColor.clear].map(\.cgColor)
        clip.addSublayer(band)
        let move = CABasicAnimation(keyPath: "position.y")
        move.fromValue = -20
        move.toValue = bounds.height + 20
        move.duration = 2.6
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        move.repeatCount = .infinity
        band.add(move, forKey: "scan")
    }
}

struct AccentSwatch: View {
    let color: AccentColor
    let chosen: Bool
    let pick: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            pick()
        } label: {
            swatch
                .frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().strokeBorder(chosen ? Color.primary.opacity(0.85) : hovering ? Color.primary.opacity(0.3) : .clear,
                                               lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(SwatchPress(reduceMotion: reduceMotion))
        .scaleEffect(reduceMotion ? 1 : hovering ? 1.08 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: chosen)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help(color.title)
        .accessibilityLabel("Colour, \(color.title)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var swatch: some View {
        if let fixed = color.fixed {
            Circle().fill(Color(nsColor: fixed))
        } else {
            Circle().fill(AngularGradient(
                colors: AccentColor.allCases.compactMap(\.fixed).map { Color(nsColor: $0) } + [Color(nsColor: CardAccent.coral)],
                center: .center))
        }
    }
}

private struct SwatchPress: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// One working animation's tile: a small card playing it, and its name.
struct WorkingTile: View {
    let animation: WorkingAnimation
    let color: AccentColor
    let chosen: Bool
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            pick()
        } label: {
            VStack(spacing: 5) {
                WorkingMiniCard(animation: animation, color: color.preview)
                    .frame(height: 40)
                Text(animation.title)
                    .font(.system(size: 11, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(chosen || hovering ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkingTileStyle(chosen: chosen, hovering: hovering, accent: color.preview))
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .accessibilityLabel("Working animation, \(animation.title)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct WorkingTileStyle: ButtonStyle {
    let chosen: Bool
    let hovering: Bool
    let accent: NSColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let coral = Color(nsColor: accent)
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0.03)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(chosen ? coral : Color.primary.opacity(hovering ? 0.25 : 0.12), lineWidth: chosen ? 1.5 : 1))
            .shadow(color: chosen ? coral.opacity(0.25) : .clear, radius: 4)
            .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.96 : chosen ? 1.02 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: chosen)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A tiny dark card playing `animation`, for its tile.
private struct WorkingMiniCard: View {
    let animation: WorkingAnimation
    let color: NSColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let coral = Color(nsColor: color)
        let light = Color(nsColor: CardAccent.light(color))
        let shape = RoundedRectangle(cornerRadius: 5)
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            GeometryReader { geometry in
                let size = geometry.size
                ZStack(alignment: .topLeading) {
                    shape.fill(WexTheme.terminalBackground)
                    switch animation {
                    case .sweep:
                        let phase = reduceMotion ? 0.4 : (t / 1.3).truncatingRemainder(dividingBy: 1)
                        let width = size.width * 0.4
                        Rectangle().fill(coral.opacity(reduceMotion ? 0.55 : 0.14)).frame(height: 2)
                        if !reduceMotion {
                            LinearGradient(colors: [.clear, coral, light, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: width, height: 2)
                                .offset(x: -1.1 * width + phase * 3.7 * width)
                        }
                    case .orbit:
                        let turn = reduceMotion ? 0 : (t / 2.4).truncatingRemainder(dividingBy: 1)
                        shape.strokeBorder(AngularGradient(
                            stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.7),
                                    .init(color: coral, location: 0.85), .init(color: light, location: 0.9),
                                    .init(color: .clear, location: 0.96)],
                            center: .center, angle: .degrees(-turn * 360)), lineWidth: 1.5)
                    case .breathe:
                        let glow = reduceMotion ? 0.6 : 0.65 + 0.35 * sin(t * .pi / 0.95)
                        shape.strokeBorder(coral.opacity(glow), lineWidth: 1)
                            .shadow(color: coral.opacity(glow * 0.4), radius: 3)
                    case .scan:
                        let phase = reduceMotion ? 0.5 : (t / 2.6).truncatingRemainder(dividingBy: 1)
                        LinearGradient(colors: [.clear, coral.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 16)
                            .offset(y: -16 + phase * (size.height + 16))
                    case .smoke:
                        let drift = reduceMotion ? 0 : sin(t / 1.6) * 0.08
                        EllipticalGradient(colors: [Color(red: 0.85, green: 0.31, blue: 0.47).opacity(0.35), .clear],
                                           center: UnitPoint(x: 0.3 + drift, y: 1.1))
                        EllipticalGradient(colors: [coral.opacity(0.32), .clear], center: UnitPoint(x: 0.7 - drift, y: 1.1))
                    case .haze:
                        WorkingHaze(color: color, time: t, still: reduceMotion)
                    case .off:
                        EmptyView()
                    }
                    // Every tab shows the turning dots beside its title.
                    HStack(spacing: 4) {
                        Capsule().fill(Color.white.opacity(0.28)).frame(width: 26, height: 4)
                        WexFidget().scaleEffect(0.8)
                    }
                    .padding(.leading, 7)
                    .frame(height: 14)
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }
}
/// Haze: a soft band of the accent colour, brightest at its middle, sliding
/// left to right across a title bar or row and wrapping round every 1.6s.
struct WorkingHaze: View {
    let color: NSColor
    /// Seconds, from a TimelineView.
    let time: TimeInterval
    var still = false

    static let period: TimeInterval = 1.6

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let phase = still ? 0.5 : (time / Self.period).truncatingRemainder(dividingBy: 1)
            let soft = Color(nsColor: color).opacity(0.22)
            let band = LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: soft, location: 0.35),
                        .init(color: .white.opacity(0.08), location: 0.5), .init(color: soft, location: 0.65),
                        .init(color: .clear, location: 1)],
                startPoint: .leading, endPoint: .trailing)
            // Two bands, each twice the row's width, end to end: as one moves off
            // the right the next comes in on the left.
            HStack(spacing: 0) {
                band.frame(width: 2 * width)
                band.frame(width: 2 * width)
            }
            .offset(x: -4 * width + phase * 2 * width + width)
            .frame(width: width, height: geometry.size.height, alignment: .leading)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Haze over a whole title bar or row, playing while it's shown.
struct WorkingHazeLayer: View {
    let color: NSColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            WorkingHaze(color: color, time: context.date.timeIntervalSinceReferenceDate, still: reduceMotion)
        }
    }
}

extension EnvironmentValues {
    /// A card's rows draw the working animation themselves: the card holds
    /// several terminals, so its edge can't say which one works.
    @Entry var workingRowMarks = false
}

/// The working animation on one row, tab or chip of a card: the sweep along
/// its bottom, as a progress bar under its own words (along the top it
/// would sit on the row above's line), a light circling it, its outline breathing, or a band crossing
/// it. Smoke and the dots are drawn elsewhere.
struct WorkingRowMark: View {
    let animation: WorkingAnimation
    let color: NSColor
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moving = false

    private var coral: Color { Color(nsColor: color) }
    private var light: Color { Color(nsColor: CardAccent.light(color)) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 6) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch animation {
            case .sweep: sweep
            case .orbit: orbit
            case .breathe: breathe
            case .scan: scan
            case .smoke, .haze, .off: EmptyView()
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            let duration: Double = switch animation {
            case .sweep: 1.3
            case .orbit: 2.4
            case .breathe: 0.95
            default: 2.6
            }
            let curve: Animation = switch animation {
            case .sweep: .timingCurve(0.4, 0, 0.2, 1, duration: duration)
            case .orbit: .linear(duration: duration)
            default: .easeInOut(duration: duration)
            }
            withAnimation(curve.repeatForever(autoreverses: animation == .breathe)) { moving = true }
        }
    }

    private var sweep: some View {
        let width = size.width * 0.4
        return ZStack(alignment: .leading) {
            Rectangle().fill(coral.opacity(reduceMotion ? 0.55 : 0.14))
            if !reduceMotion {
                LinearGradient(colors: [.clear, coral, light, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width)
                    .offset(x: moving ? 2.6 * width : -1.1 * width)
            }
        }
        .frame(width: size.width, height: 2)
        .clipped()
        .frame(width: size.width, height: size.height, alignment: .bottom)
    }

    private var orbit: some View {
        let side = hypot(size.width, size.height)
        let stroke = shape.inset(by: 0.75).stroke(lineWidth: 1.5)
        return Group {
            if reduceMotion {
                stroke.foregroundStyle(coral.opacity(0.6))
            } else {
                AngularGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.7),
                            .init(color: coral, location: 0.85), .init(color: light, location: 0.9),
                            .init(color: .clear, location: 0.96)],
                    center: .center)
                    .frame(width: side, height: side)
                    .rotationEffect(.degrees(moving ? 360 : 0))
                    .frame(width: size.width, height: size.height)
                    .mask(stroke)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var breathe: some View {
        let glow = reduceMotion ? 0.6 : moving ? 1 : 0.3
        return shape.inset(by: 1).stroke(coral, lineWidth: 1)
            .shadow(color: coral.opacity(glow * 0.35), radius: 4)
            .opacity(glow)
            .frame(width: size.width, height: size.height)
    }

    private var scan: some View {
        LinearGradient(colors: [.clear, coral.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing)
            .frame(width: 40, height: size.height)
            .offset(x: moving ? size.width : -40)
            .opacity(reduceMotion ? 0 : 1)
            .frame(width: size.width, height: size.height, alignment: .leading)
            .clipped()
    }
}
#endif
