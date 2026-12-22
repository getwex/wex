#if os(macOS)
import AppKit
import CoreText
import SwiftUI

/// Marks the words a working row's smoke keeps clear of.
struct OrcaSmokeText: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value += nextValue()
    }
}

extension View {
    /// The words `orcaSmoke` keeps clear of.
    func orcaSmokeText() -> some View {
        anchorPreference(key: OrcaSmokeText.self, value: .bounds) { [$0] }
    }

    /// Smoke across the whole header or tab while its agent works, behind
    /// its words too, in the colour Settings picks (`tint` is the zone's,
    /// for Zone colour; nil outside every zone). `full`: a card's header,
    /// whose glyphs keep their size on screen at any zoom, and which hides
    /// below 45% zoom.
    /// `still`: no smoke, not even wisps drifting out (the Wex view shows over the card).
    func orcaSmoke(working: Bool, tint: NSColor?, full: Bool = false, still: Bool = false) -> some View {
        modifier(OrcaSmokeMount(working: working, ink: tint, full: full, corner: nil, still: still))
    }

    /// A side menu row's smoke: over the whole row, clipped to its corners.
    func orcaRowSmoke(working: Bool, ink: NSColor?, corner: CGFloat) -> some View {
        modifier(OrcaSmokeMount(working: working, ink: ink, full: false, corner: corner, still: false))
    }
}

/// The whole row less the words in it.
private struct OrcaSmokeCutout: Shape {
    let words: [CGRect]

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        for word in words { path.addRect(word) }
        return path
    }
}

/// The smoke is there only while its row works or its last wisps drift
/// out: an idle row holds no smoke view at all. Smoke that starts after the
/// row appears drifts in; a row already working when it appears starts full.
private struct OrcaSmokeMount: ViewModifier {
    let working: Bool
    let ink: NSColor?
    let full: Bool
    /// A side menu row: the whole row, clipped to these corners. Otherwise a
    /// side-menu-row-high band at the bottom.
    let corner: CGFloat?
    let still: Bool
    @State private var drifting: Bool
    @State private var warm: Bool
    @ObservedObject private var look = CardLookPreferences.shared

    init(working: Bool, ink: NSColor?, full: Bool, corner: CGFloat?, still: Bool) {
        self.working = working
        self.still = still
        self.ink = ink
        self.full = full
        self.corner = corner
        let smoking = working && CardLookPreferences.shared.animation == .smoke
        _drifting = State(initialValue: smoking)
        _warm = State(initialValue: smoking)
    }

    @Environment(\.workingRowMarks) private var rowMarks
    private var smoking: Bool { working && look.animation == .smoke }

    func body(content: Content) -> some View {
        content
            .background {
                if working, !still, look.animation == .haze {
                    let haze = WorkingHazeLayer(color: CardAccent.color(zone: ink))
                    if let corner {
                        haze.clipShape(RoundedRectangle(cornerRadius: corner, style: .circular))
                    } else {
                        haze
                    }
                }
            }
            .backgroundPreferenceValue(OrcaSmokeText.self) { text in
                if (smoking || drifting) && !still {
                    GeometryReader { geometry in
                        let smoke = OrcaSmoke(
                            working: smoking,
                            size: geometry.size,
                            // A card's tab, as Settings previews it: wisps across the whole bar,
                            // behind the words too. A side menu row keeps them past its words.
                            textRight: corner == nil ? nil : text.map { geometry[$0].maxX }.max(),
                            // In the colour Settings picks, as the other working animations.
                            ink: CardAccent.color(zone: ink), full: full, virtualHeight: 46,
                            warm: warm, onIdle: { drifting = false })
                        if let corner {
                            // A side menu row's words stay clear of the smoke.
                            smoke.clipShape(RoundedRectangle(cornerRadius: corner, style: .circular))
                                .mask(OrcaSmokeCutout(words: text.map { geometry[$0].insetBy(dx: -3, dy: -1) })
                                    .fill(style: FillStyle(eoFill: true)))
                        } else {
                            smoke.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
            }
            // A card's tab always shows the turning dots after its words, so
            // it reads as working whatever the animation. The edge animations
            // also draw on the row itself in the side menu, and in a card of
            // several terminals so you see which one works.
            .overlayPreferenceValue(OrcaSmokeText.self) { text in
                if working {
                    GeometryReader { geometry in
                        if corner == nil, let words = text.map({ geometry[$0] }).max(by: { $0.maxX < $1.maxX }) {
                            WexFidget().position(x: words.maxX + 10, y: words.maxY - 9)
                        }
                        if corner != nil || rowMarks, !look.animation.isInHeader, look.animation != .off {
                            // A new view per animation: each starts its motion when it
                            // appears, so a switch mid-task would otherwise stand still.
                            WorkingRowMark(animation: look.animation, color: CardAccent.color(zone: ink), size: geometry.size)
                                .id(look.animation)
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .onChange(of: still) { _, now in
                if now { drifting = false }
            }
            .onChange(of: smoking) { _, now in
                guard now else { return }
                if !drifting { warm = false }
                drifting = true
            }
    }
}

/// A working row's background (Advected Smoke, Gemini's version 4):
/// wisps of ASCII drift in from the left across the whole row. Under the
/// words they stay in a band along the bottom; past the words they open to
/// full height, then fade out on the same slant a little further on. A
/// hairline along the bottom follows them, all in one colour. When the work ends no new wisp
/// starts, and the ones in the air drift out.
struct OrcaSmoke: View {
    let working: Bool
    let size: CGSize
    let textRight: CGFloat?
    let ink: NSColor
    var full = false
    var virtualHeight: CGFloat?
    var fine = false
    /// Starts with its smoke already across the row, not drifting in.
    var warm = true
    /// Its work is over and its last wisps are gone.
    var onIdle: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // With Reduce Motion on, no smoke at all: rows, card headers and the
        // working pills alike (wex still animates its pills; the owner chose none).
        if !reduceMotion {
            OrcaSmokeRepresentable(
                working: working,
                shape: OrcaSmokeSim.Shape(size: size, textRight: textRight, virtualHeight: virtualHeight, fine: fine, full: full),
                ink: ink, warm: warm, onIdle: onIdle)
                .frame(width: size.width, height: size.height)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// One shared clock for every working smoke row, instead of a SwiftUI
/// `TimelineView` per row. It ticks 15 times a second while any smoke is on
/// screen or within a screen of it, and twice a second, only to look again,
/// while every one is further off, covered or hidden. Stops when no row works.
@MainActor
final class OrcaSmokeClock {
    static let shared = OrcaSmokeClock()
    /// The side menu is scrolling: the smoke holds still until it stops, so the scroll has the
    /// main thread to itself.
    static var held = false
    static let fast = 1.0 / 15.0
    static let slow = 0.5
    /// Every this many fast ticks, the far rows are looked at again.
    static let sweepEvery: UInt64 = 8

    private let views = NSHashTable<OrcaSmokeNSView>.weakObjects()
    /// This tick's rows, kept between ticks so a tick makes no new list.
    private var ticking: [OrcaSmokeNSView] = []
    private var timer: Timer?
    private var interval = fast
    private var tickCount: UInt64 = 0

    fileprivate func add(_ view: OrcaSmokeNSView) {
        views.add(view)
        // A new row is looked at on the next tick, at the fast rate.
        run(every: Self.fast)
    }

    fileprivate func remove(_ view: OrcaSmokeNSView) {
        views.remove(view)
        stopIfEmpty()
    }

    private func run(every seconds: Double) {
        guard views.count > 0 else { return }
        if timer != nil, interval == seconds { return }
        timer?.invalidate()
        interval = seconds
        let timer = Timer(timeInterval: seconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        timer.tolerance = seconds * 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopIfEmpty() {
        if views.count == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        guard !NSApp.isHidden else { return run(every: Self.slow) }
        guard !Self.held else { return }
        ticking.removeAll(keepingCapacity: true)
        for case let view as OrcaSmokeNSView in views.objectEnumerator() { ticking.append(view) }
        defer { ticking.removeAll(keepingCapacity: true) }
        if ticking.isEmpty {
            stopIfEmpty()
            return
        }
        tickCount &+= 1
        // At the slow rate every tick looks at every row.
        let sweep = interval == Self.slow || tickCount % Self.sweepEvery == 0
        let now = CACurrentMediaTime()
        var near = false
        for view in ticking where view.clockTick(now: now, tickCount: tickCount, sweep: sweep) {
            near = true
        }
        stopIfEmpty()
        if sweep || near { run(every: near ? Self.fast : Self.slow) }
    }
}

/// Pre-rendered 2x glyph bitmaps per ink color, shared across all rows so
/// drawing a glyph is a bitmap blit instead of CoreText shaping per cell.
@MainActor
private final class OrcaSmokeGlyphCache {
    static let shared = OrcaSmokeGlyphCache()

    struct Palette {
        /// Index 0 is unused (space); indices 1..<ramp.count hold the glyphs.
        let images: [CGImage?]
        let glyphSize: CGSize
        let color: CGColor
    }

    private static let ramp = Array(" ·.:;-=+#").map(String.init)
    private static let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .regular)
    private static let glyphBox = CGSize(width: 8, height: 12)
    /// A working pill's glyphs: wex's 6px Menlo, drawn with font smoothing
    /// as a browser's canvas draws them, heavier than plain 6pt.
    private static let fineFont = NSFont(name: "Menlo", size: 6) ?? .monospacedSystemFont(ofSize: 6, weight: .regular)
    private static let fineBox = CGSize(width: 6, height: 8)
    private static let maxPalettes = 32

    private var palettes: [UInt64: Palette] = [:]

    func palette(for ink: NSColor, backingScale: CGFloat, fine: Bool = false) -> Palette {
        let scale: CGFloat = backingScale > 1.5 ? 2.0 : 1.0
        let srgb = ink.usingColorSpace(.sRGB) ?? OrcaSmokeSim.defaultNSInk
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        let rq = UInt64((max(0, min(1, r)) * 255).rounded())
        let gq = UInt64((max(0, min(1, g)) * 255).rounded())
        let bq = UInt64((max(0, min(1, b)) * 255).rounded())
        let aq = UInt64((max(0, min(1, a)) * 255).rounded())
        let sq: UInt64 = scale > 1.5 ? 2 : 1
        let key = (fine ? 1 << 40 : 0) | (sq << 32) | (rq << 24) | (gq << 16) | (bq << 8) | aq

        if let cached = palettes[key] { return cached }
        if palettes.count >= Self.maxPalettes { palettes.removeAll(keepingCapacity: true) }

        let cgColor = CGColor(
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            components: [r, g, b, a]) ?? srgb.cgColor
        let images = Self.ramp.enumerated().map { index, glyph -> CGImage? in
            guard index > 0 else { return nil }
            return Self.renderGlyph(
                glyph, color: cgColor, scale: scale, font: fine ? Self.fineFont : Self.font,
                box: fine ? Self.fineBox : Self.glyphBox, smooth: fine)
        }
        let palette = Palette(images: images, glyphSize: fine ? Self.fineBox : Self.glyphBox, color: cgColor)
        palettes[key] = palette
        return palette
    }

    /// Renders `glyph` vertically flipped so `CGContext.draw(_:in:)` in a
    /// flipped `NSView` blits it right-side-up with zero per-glyph transforms.
    private static func renderGlyph(
        _ glyph: String, color: CGColor, scale: CGFloat, font: NSFont, box glyphBox: CGSize, smooth: Bool
    ) -> CGImage? {
        let pxW = Int(glyphBox.width * scale)
        let pxH = Int(glyphBox.height * scale)
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(smooth)
        ctx.setShouldSmoothFonts(smooth)
        ctx.translateBy(x: 0, y: CGFloat(pxH))
        ctx.scaleBy(x: scale, y: -scale)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: glyph, attributes: attrs))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let drawX = (glyphBox.width - width) * 0.5
        let drawY = (glyphBox.height - (ascent + descent)) * 0.5 + descent
        ctx.textPosition = CGPoint(x: drawX, y: drawY)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }
}

private struct OrcaSmokeRepresentable: NSViewRepresentable {
    let working: Bool
    let shape: OrcaSmokeSim.Shape
    let ink: NSColor
    let warm: Bool
    let onIdle: (() -> Void)?

    func makeNSView(context: Context) -> OrcaSmokeNSView {
        let view = OrcaSmokeNSView()
        view.onIdle = onIdle
        view.configure(working: working, shape: shape, ink: ink, warm: warm)
        return view
    }

    func updateNSView(_ view: OrcaSmokeNSView, context: Context) {
        view.onIdle = onIdle
        view.configure(working: working, shape: shape, ink: ink, warm: warm)
    }
}

@MainActor
private final class OrcaSmokeNSView: NSView {
    private let sim = OrcaSmokeSim()
    private var shape = OrcaSmokeSim.Shape(size: .zero, textRight: nil, full: false)
    private var ink: NSColor = OrcaSmokeSim.defaultNSInk
    private var working = false
    /// Fills in on its first tick near the screen, so rows far off cost
    /// nothing when hundreds of terminals open at once.
    private var pendingWarm = false
    private var hasConfigured = false
    /// The glyphs in its color, until the color, shape or screen changes.
    private var palette: (scale: CGFloat, value: OrcaSmokeGlyphCache.Palette)?
    var onIdle: (() -> Void)?
    private var registered = false
    private var clearedForTinyZoom = false
    /// Where it was last seen against the screen; far rows pause.
    private var reach = Reach.near
    private var parked = false
    private lazy var phaseOffset: UInt64 = UInt64(bitPattern: Int64(ObjectIdentifier(self).hashValue)) % 3

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Idle rows are hidden, so they hold no backing store.
        isHidden = true
    }

    /// Shown while it works or has wisps in the air; hidden and emptied
    /// otherwise, so hundreds of idle rows cost no memory.
    private func updateShown() {
        let shown = working || !sim.isEmpty
        guard shown == isHidden else { return }
        isHidden = !shown
        if !shown { layer?.contents = nil }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopClock()
        } else {
            syncClock()
        }
    }

    /// Never with Reduce Motion on: OrcaSmoke draws no smoke then, as wex.
    func configure(working: Bool, shape nextShape: OrcaSmokeSim.Shape, ink: NSColor, warm: Bool = true) {
        let shapeChanged = nextShape != shape
        let inkChanged = ink != self.ink
        let wasWorking = self.working

        if shapeChanged || inkChanged { palette = nil }
        shape = nextShape
        self.ink = ink
        self.working = working
        defer { updateShown() }

        if !hasConfigured {
            hasConfigured = true
            pendingWarm = working && warm
            if working {
                syncClock()
                needsDisplay = true
            }
            return
        }

        if working && !wasWorking {
            syncClock()
        } else if !working && wasWorking {
            if !isVisibleOnScreen {
                sim.clear()
                stopClock()
                needsDisplay = true
            } else {
                // Keep ticking until remaining wisps drift out.
                syncClock()
            }
        } else if (shapeChanged || inkChanged) && !sim.isEmpty {
            needsDisplay = true
        }
    }

    /// A card's header draws its smoke at screen size, as wex's does: its
    /// glyphs stay 6 points apart at any zoom.
    private var screenZoom: CGFloat {
        guard shape.full, enclosingScrollView != nil else { return 1 }
        return CanvasSelectionRing.shownZoom(of: self)
    }

    /// The shape the smoke is laid out in: the row's own, or on screen.
    private var drawn: OrcaSmokeSim.Shape {
        let zoom = screenZoom
        return zoom == 1 ? shape : shape.onScreen(zoom: zoom)
    }

    private var isVisibleOnScreen: Bool { currentReach() == .shown }

    enum Reach { case shown, near, far }

    /// On screen; within a screen of it (the canvas's view, or the side
    /// menu's height, all round); or further, covered or hidden. A canvas
    /// mid-pan counts by where it's drawn.
    private func currentReach() -> Reach {
        guard let window, TestDoor.showing(window),
              bounds.width > 1, bounds.height > 1, !isHiddenOrHasHiddenAncestor else { return .far }
        let shown: CGRect, mine: CGRect
        if let scroll = enclosingScrollView, let document = scroll.documentView {
            shown = (scroll as? CanvasScrollView)?.shownRect ?? scroll.documentVisibleRect
            mine = convert(bounds, to: document)
        } else {
            shown = window.contentView?.bounds ?? .zero
            mine = convert(bounds, to: nil)
        }
        if mine.intersects(shown) { return .shown }
        return mine.intersects(shown.insetBy(dx: -shown.width, dy: -shown.height)) ? .near : .far
    }

    private func syncClock() {
        guard window != nil, working || !sim.isEmpty else {
            stopClock()
            return
        }
        if !registered {
            registered = true
            OrcaSmokeClock.shared.add(self)
        }
    }

    private func stopClock() {
        if registered {
            registered = false
            OrcaSmokeClock.shared.remove(self)
        }
        updateShown()
        if !working && sim.isEmpty, let onIdle {
            // After this view update: it unmounts the smoke.
            DispatchQueue.main.async { onIdle() }
        }
    }

    /// One tick: a far row only looks again on a sweep; a near one steps its
    /// wisps; one on screen draws them too. Whether it's near, for the clock.
    func clockTick(now: Double, tickCount: UInt64, sweep: Bool) -> Bool {
        if reach == .far && !sweep { return false }
        reach = currentReach()
        // The zoom as drawn, mid-pinch too. Below 0.22 a 46 pt row is under
        // 10 px tall; a card's header hides below 0.45, as wex's does.
        let zoom = reach == .far ? 1 : CanvasSelectionRing.shownZoom(of: self)
        if reach == .far || zoom < (shape.full ? 0.45 : 0.22) {
            park()
            return false
        }
        if parked {
            parked = false
            clearedForTinyZoom = false
            needsDisplay = true
        }
        if pendingWarm {
            pendingWarm = false
            sim.warm(drawn)
        }
        // Zoomed-out overview: tick at 5 Hz (every 3rd shared tick, staggered per view).
        if zoom < 0.55 && (tickCount &+ phaseOffset) % 3 != 0 { return true }
        sim.step(to: now, emitting: working, drawn)
        if reach == .shown { needsDisplay = true }
        if !working && sim.isEmpty { stopClock() }
        return true
    }

    /// Off screen and beyond the buffer, too small to see, covered or hidden:
    /// no stepping, no drawing, and no bitmap kept. Done wisps are dropped.
    private func park() {
        if !working {
            sim.clear()
            stopClock()
        }
        guard !parked else { return }
        parked = true
        clearedForTinyZoom = true
        layer?.contents = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !clearedForTinyZoom, !sim.isEmpty else { return }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let scale = window?.backingScaleFactor ?? 2.0
        if palette?.scale != scale {
            palette = (scale, OrcaSmokeGlyphCache.shared.palette(for: ink, backingScale: scale, fine: shape.fine))
        }
        guard let palette = palette?.value else { return }
        let zoom = screenZoom
        ctx.saveGState()
        ctx.scaleBy(x: 1 / zoom, y: 1 / zoom)
        sim.draw(in: ctx, drawn, palette: palette)
        ctx.restoreGState()
    }
}

/// The smoke's wisps and how they draw, ported from the design's
/// `step`, `draw`, `wakeMask` and `noise`.
final class OrcaSmokeSim {

    /// The row it fills: wider rows get faster, longer-lived, more frequent
    /// wisps, so they cross it as they cross a 140 point patch.
    struct Shape: Equatable {
        let width: Double
        let height: Double
        let textRight: Double?
        let scale: Double
        let root: Double
        let maxActiveX: Double
        /// A card's header: keeps its glyphs' size on screen (`screenZoom`).
        let full: Bool
        /// The height the smoke's vertical math is laid out in: the row's own, or the tab's 46pt for a
        /// shorter row that samples it scaled to fit (wex's side menu rows).
        let virtualHeight: Double
        /// Smaller, denser glyphs and no hairline, for a count pill.
        let fine: Bool

        var k: Double { height / virtualHeight }

        init(size: CGSize, textRight: CGFloat?, virtualHeight: CGFloat? = nil, fine: Bool = false, full: Bool = false) {
            self.full = full
            width = max(1, Double(size.width))
            height = max(1, Double(size.height))
            self.virtualHeight = virtualHeight.map { max(1, Double($0)) } ?? height
            self.fine = fine
            // The design pads the words' box by 4 points.
            let paddedRight = textRight.map { Double($0) + 4 }
            self.textRight = paddedRight
            scale = width / 140
            root = scale.squareRoot()
            if let right = paddedRight {
                maxActiveX = min(width, right + OrcaSmokeSim.reach + (self.virtualHeight * 0.5) * OrcaSmokeSim.lean)
            } else {
                maxActiveX = width
            }
        }

        var longestLife: Double { 5.5 * root }

        /// The same row as drawn on screen at `zoom`, its vertical math still in the design's height.
        func onScreen(zoom: CGFloat) -> Shape {
            let z = Double(zoom)
            return Shape(size: CGSize(width: width * z, height: height * z), textRight: textRight.map { CGFloat(($0 - 4) * z) },
                         virtualHeight: CGFloat(virtualHeight), fine: fine, full: full)
        }
    }

    private struct Wisp {
        var x: Double
        let y: Double
        let speed: Double
        let phase: Double
        var age = 0.0
        let life: Double
        let amplitude: Double
        let seed: UInt32
        var centerY = 0.0
    }

    private struct PreparedWisp {
        let x: Double
        let centerY: Double
        let phase: Double
        let invQx: Double
        let invQy: Double
        let maxDx: Double
        let amp: Double
        let noiseYOffset: Double
        let seed: UInt32
    }

    private struct ColumnWisp {
        let centerY: Double
        let wobble: Double
        let invQy: Double
        let qx2: Double
        let amp: Double
        let noiseYOffset: Double
        let nxi: Int
        let nu: Double
        let seed: UInt32
    }

    /// Outside every zone: the title's off-white.
    static let defaultNSInk = NSColor(srgbRed: 232.0 / 255, green: 226.0 / 255, blue: 242.0 / 255, alpha: 1)

    private static let rampCount = 9
    private static let columnStep = 6.0, rowStep = 6.5
    /// How far the smoke takes to open past the words, and to fade at its end.
    private static let opening = 28.0
    private static let invOpening = 1.0 / 28.0
    /// Where the fade ends past the words, at mid height; it leans with the
    /// opening, further right near the top.
    private static let reach = 150.0, lean = 0.82
    private static let maxWisps = 48
    /// Beyond qx^2 + qy^2 >= 4.2, exp(-0.7 * q2) * 1.25 * 1.2 < 0.08 (below draw threshold).
    private static let q2Cutoff = 4.2

    private var wisps: [Wisp] = []
    private var prepared: [PreparedWisp] = []
    private var columnWisps: [ColumnWisp] = []
    private var rowY: [Double] = []
    /// Each row's height in the virtual row (`Shape.virtualHeight`).
    private var rowV: [Double] = []
    private var rowWake: [Double] = []
    private var cachedRows: [Double] = []
    private var untilNext = 0.0
    private var lastTime: Double?

    var isEmpty: Bool { wisps.isEmpty }

    func clear() {
        wisps.removeAll(keepingCapacity: false)
        prepared.removeAll(keepingCapacity: false)
        columnWisps.removeAll(keepingCapacity: false)
        lastTime = nil
    }

    /// Runs it ahead, as if it had been working a while.
    func warm(_ shape: Shape) {
        let steps = min(140, Int(55 * shape.root))
        for _ in 0..<steps { advance(1.0 / 15, emitting: true, shape) }
    }

    func step(to now: Double, emitting: Bool, _ shape: Shape) {
        let elapsed = lastTime.map { now - $0 } ?? (1.0 / 15.0)
        lastTime = now
        advance(min(0.15, max(0, elapsed)), emitting: emitting, shape)
    }

    private func advance(_ dt: Double, emitting: Bool, _ shape: Shape) {
        if emitting {
            untilNext -= dt
            if untilNext <= 0 {
                if wisps.count < Self.maxWisps {
                    // Most wisps start low, in the band under the words.
                    let y: Double = .random(in: 0..<1) < 0.6 ? 34 + .random(in: 0..<10) : 12 + .random(in: 0..<24)
                    wisps.append(Wisp(
                        x: -10 - Double.random(in: 0..<12), y: y, speed: (24 + Double.random(in: 0..<29)) * shape.root,
                        phase: Double.random(in: 0..<6.28), life: (3.5 + Double.random(in: 0..<2)) * shape.root,
                        amplitude: (4 + Double.random(in: 0..<9)) * 0.85, seed: UInt32.random(in: 1...UInt32.max)))
                }
                untilNext = (0.18 + Double.random(in: 0..<0.28)) / shape.root
            }
        }
        let invScale180 = 1.0 / (180.0 * shape.scale)
        let cullX = shape.maxActiveX + 75.0
        var write = 0
        for read in 0..<wisps.count {
            var w = wisps[read]
            w.age += dt
            w.x += w.speed * dt
            if w.x >= cullX || w.age >= w.life { continue }
            w.centerY = w.y + sin(w.phase + w.age * 1.5) * w.amplitude * (0.5 + w.x * invScale180)
            wisps[write] = w
            write += 1
        }
        if write < wisps.count {
            wisps.removeSubrange(write..<wisps.count)
        }
    }

    private func ensureRows(_ shape: Shape) {
        let key = [shape.height, shape.virtualHeight, shape.fine ? 1 : 0]
        guard key != cachedRows else { return }
        cachedRows = key
        rowY.removeAll(keepingCapacity: true)
        rowV.removeAll(keepingCapacity: true)
        rowWake.removeAll(keepingCapacity: true)
        let k = shape.k
        var y = (shape.fine ? 2.0 : 4.0) * k
        while y < shape.height {
            rowY.append(y)
            rowV.append(y / k)
            rowWake.append(Self.wake(y / k))
            y += shape.fine ? 3.2 : Self.rowStep
        }
    }

    @MainActor
    fileprivate func draw(in context: CGContext, _ shape: Shape, palette: OrcaSmokeGlyphCache.Palette) {
        guard !wisps.isEmpty else { return }
        let width = shape.width, height = shape.height
        ensureRows(shape)

        prepared.removeAll(keepingCapacity: true)
        let invScale110 = 1.0 / (110.0 * shape.scale)
        for w in wisps {
            let env = Self.clamp(w.age * 4.0) * Self.clamp((w.life - w.age) * 2.0)
            guard env > 0.01 else { continue }
            let growth = (1.0 + Self.clamp(w.x * invScale110) * 0.7) * 1.1
            let qxScale = 19.0 * growth
            let qyScale = 7.0 * growth
            prepared.append(PreparedWisp(
                x: w.x,
                centerY: w.centerY,
                phase: w.phase,
                invQx: 1.0 / qxScale,
                invQy: 1.0 / qyScale,
                maxDx: 2.05 * qxScale,
                amp: env * 1.2,
                noiseYOffset: w.age * 0.35,
                seed: w.seed))
        }
        guard !prepared.isEmpty else { return }

        let invColFade = 1.0 / (58.0 * shape.root)
        let halfH = shape.virtualHeight * 0.5
        let fine = shape.fine
        let step = fine ? 3.0 : Self.columnStep
        let boost = fine ? 1.9 : 1.0
        let textRight = shape.textRight
        let maxX = shape.maxActiveX
        let rowCount = rowY.count
        let glyphW = palette.glyphSize.width
        let glyphH = palette.glyphSize.height
        let halfGlyphW = glyphW * 0.5
        let halfGlyphH = glyphH * 0.5
        let images = palette.images
        let rampMax = Double(Self.rampCount - 1)

        context.saveGState()
        context.setFillColor(palette.color)

        var x = fine ? 1.5 : 3.0
        while x < maxX {
            let column = Self.clamp((width - x) * invColFade)
            let open: Double
            if let right = textRight {
                open = Self.smooth(Self.clamp((x - right) * Self.invOpening))
            } else {
                open = 1.0
            }

            columnWisps.removeAll(keepingCapacity: true)
            for w in prepared {
                let dx = x - w.x
                if abs(dx) >= w.maxDx { continue }
                let qx = dx * w.invQx
                let qx2 = qx * qx
                if qx2 >= Self.q2Cutoff { continue }
                let nx = dx * (1.0 / 17.0)
                let nxiD = nx.rounded(.down)
                let nu = Self.smooth(nx - nxiD)
                columnWisps.append(ColumnWisp(
                    centerY: w.centerY,
                    wobble: sin(dx * 0.10 + w.phase) * 5.0,
                    invQy: w.invQy,
                    qx2: qx2,
                    amp: w.amp,
                    noiseYOffset: w.noiseYOffset,
                    nxi: Int(nxiD),
                    nu: nu,
                    seed: w.seed))
            }

            var rail = 0.0
            if !columnWisps.isEmpty {
                for ri in 0..<rowCount {
                    let y = rowV[ri]
                    let spatial = Self.mix(rowWake[ri], 1.0, open)
                    if spatial <= 0.01 { continue }
                    let edge: Double
                    if let right = textRight {
                        let end = right + Self.reach + (halfH - y) * Self.lean
                        edge = min(column, Self.smooth(Self.clamp((end - x) * Self.invOpening)))
                    } else {
                        edge = column
                    }
                    if edge <= 0.01 { continue }

                    var value = 0.0
                    for cw in columnWisps {
                        let qy = (y - cw.centerY + cw.wobble) * cw.invQy
                        let q2 = cw.qx2 + qy * qy
                        if q2 >= Self.q2Cutoff { continue }
                        let upper = exp(-0.7 * q2) * cw.amp
                        if upper * 1.25 <= value { continue }
                        let ny = y * (1.0 / 13.0) + cw.noiseYOffset
                        let grain = Self.noise(nxi: cw.nxi, nu: cw.nu, ny: ny, seed: cw.seed)
                        let v = upper * (0.45 + 0.8 * grain)
                        if v > value { value = v }
                    }
                    value = Self.clamp(value) * edge
                    if y >= 34.0 && value > rail { rail = value }
                    let shown = value * spatial
                    if shown < 0.08 { continue }
                    let index = max(1, min(Self.rampCount - 1, Int(shown * rampMax)))
                    if let image = images[index] {
                        context.setAlpha(min(1, (0.24 + 0.38 * shown) * edge * spatial * boost))
                        context.draw(image, in: CGRect(
                            x: x - halfGlyphW, y: rowY[ri] - halfGlyphH, width: glyphW, height: glyphH))
                    }
                }
            }

            // The hairline along the bottom, as bright as the smoke above it.
            let railFade: Double
            if let right = textRight {
                let end = right + Self.reach + (halfH - (shape.virtualHeight - 1.0)) * Self.lean
                railFade = min(column, Self.smooth(Self.clamp((end - x) * Self.invOpening)))
            } else {
                railFade = column
            }
            if railFade > 0.01 && !fine {
                context.setAlpha((0.08 + 0.62 * rail) * railFade)
                context.fill(CGRect(x: x - Self.columnStep * 0.5, y: height - 1.5, width: Self.columnStep + 0.5, height: 1.5))
            }
            x += step
        }

        context.restoreGState()
    }

    /// Under the words: nothing above 18 points, all of it below 34.
    private static func wake(_ y: Double) -> Double {
        if y <= 18 { return 0 }
        if y >= 34 { return 1 }
        return pow(smooth((y - 18) / 16), 1.8)
    }

    @inline(__always) private static func clamp(_ value: Double) -> Double { max(0, min(1, value)) }
    @inline(__always) private static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }
    @inline(__always) private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    @inline(__always)
    private static func hash(_ xi: Int, _ yi: Int, _ seed: UInt32) -> Double {
        var h = UInt32(truncatingIfNeeded: xi) &* 374761393
        h &+= UInt32(truncatingIfNeeded: yi) &* 668265263
        h ^= seed &* 2246822519
        h = (h ^ (h >> 13)) &* 1274126177
        h ^= h >> 16
        return Double(h) * (1.0 / 4294967296.0)
    }

    /// Smooth value noise, 0...1.
    @inline(__always)
    private static func noise(nxi: Int, nu: Double, ny: Double, seed: UInt32) -> Double {
        let nyiD = ny.rounded(.down)
        let nyi = Int(nyiD)
        let v = smooth(ny - nyiD)
        let top = mix(hash(nxi, nyi, seed), hash(nxi + 1, nyi, seed), nu)
        let bottom = mix(hash(nxi, nyi + 1, seed), hash(nxi + 1, nyi + 1, seed), nu)
        return mix(top, bottom, v)
    }
}
#endif
