#if os(macOS)
import AppKit
import GhosttyKit

/// Lostty's two window styles. Mockup, the terminal reskin's and the
/// default: a terminal with no skin is near-black purple with near-white
/// text, the bars are a gray-purple a step lighter, and a card has a short
/// soft shadow and no edge. Classic: the title and bottom bars take the
/// panes' color. View → Classic Window Style switches to it.
enum LosttyWindowStyle {
    static let key = "LosttyClassicWindowStyle"

    /// Read from any thread (a config reload).
    static var isMockup: Bool { !UserDefaults.ghostty.bool(forKey: key) }

    /// The mockup's cursor and bright text, the terminal's background, and
    /// its bars (wex: WEX_TOKENS' terminal and surface).
    static let mockupText = RGB(r: 0xE8, g: 0xE2, b: 0xEE)
    static let mockupBackground = RGB(r: 0x12, g: 0x10, b: 0x15)
    static let mockupBar = RGB(r: 0x17, g: 0x15, b: 0x1B)
    /// A card's edge, the hairline (wex).
    static let mockupEdge = RGB(r: 0x2C, g: 0x28, b: 0x33)
    static let mockupEdgeWidth: CGFloat = 1

    /// A card's title bar and bottom bar: the mockup's 34pt, or a standard
    /// title bar's.
    static var barHeight: CGFloat {
        isMockup ? 34 : NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height
    }

    /// The title and bottom bars' color over panes of `background`: the
    /// mockup's gray-purple over its own terminal, else a step brighter
    /// (dimmer over a light pane) at the same hue and saturation, so each
    /// skin's bars stay its color. Mixing in white grayed them.
    static func bar(over background: NSColor) -> NSColor {
        guard isMockup else { return background }
        return isMockupBackground(background) ? nsColor(mockupBar) : stepped(background)
    }

    /// Whether `color` is the mockup's terminal background, to the byte:
    /// a pane's color comes back through Ghostty's config, not as the same
    /// NSColor.
    private static func isMockupBackground(_ color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB) else { return false }
        let bytes = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Int(($0 * 255).rounded()) }
        return bytes == [Int(mockupBackground.r), Int(mockupBackground.g), Int(mockupBackground.b)]
    }

    private static func stepped(_ color: NSColor) -> NSColor {
        guard let hsb = color.usingColorSpace(.sRGB) else { return color }
        let step: CGFloat = color.isLightColor ? -0.09 : 0.09
        return NSColor(
            colorSpace: .sRGB, hue: hsb.hueComponent, saturation: hsb.saturationComponent,
            brightness: min(1, max(0, hsb.brightnessComponent + step)), alpha: hsb.alphaComponent)
    }

    /// A title over panes showing `skin`: the terminal's text color, a
    /// little faded, as the mockup's is.
    static func titleColor(skin: Skin?, bar: NSColor) -> NSColor {
        if let foreground = skin?.foreground { return nsColor(foreground).withAlphaComponent(0.8) }
        return bar.isLightColor ? NSColor(white: 0.2, alpha: 1) : nsColor(mockupText).withAlphaComponent(0.8)
    }

    static func nsColor(_ rgb: RGB) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.r) / 255, green: CGFloat(rgb.g) / 255, blue: CGFloat(rgb.b) / 255, alpha: 1)
    }

    /// Loads the mockup's colors before the user's config, so the config
    /// and skins still win over them.
    static func loadBaseConfig(_ cfg: ghostty_config_t) {
        guard isMockup else { return }
        load(mockupColors, named: "mockup.ghostty", into: cfg)
    }

    /// wex's row height, loaded after the user's config so it wins in an
    /// edition's wex windows: the artifact's 20pt line, whatever the user's
    /// own `adjust-cell-height` (Classic and Core keep theirs).
    static func loadOverrideConfig(_ cfg: ghostty_config_t) {
        guard isMockup, !LosttyEdition.current.isCore else { return }
        load(mockupRows, named: "mockup-rows.ghostty", into: cfg)
    }

    private static let mockupRows = "adjust-cell-height = 17%\n"

    private static func load(_ text: String, named name: String, into cfg: ghostty_config_t) {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wex/window-style/\(name)")
        if (try? String(contentsOf: url, encoding: .utf8)) != text {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        ghostty_config_load_file(cfg, url.path)
    }

    /// wex's terminal (WEX_TOKENS' terminal): 13pt JetBrains Mono (Ghostty's
    /// own) on a 20pt line, its strokes thickened to the browser's weight,
    /// inset 14 points at the sides, 10 at the top and 8 at the bottom, its
    /// colors and dim text, a 7 by 14pt cursor at its cell's right (18%
    /// under the font's 17pt line, which is its base, not the 20pt cell),
    /// outlined in grey at 1pt while its terminal isn't focused, and the
    /// ANSI colors in the same tone.
    /// The terminal's inset at its left, in points.
    static let mockupPaddingX: CGFloat = 14

    private static let mockupColors = """
        font-size = 13
        font-thicken = true
        adjust-cell-height = 17%
        window-padding-x = \(Int(mockupPaddingX))
        window-padding-y = 10,8
        background = #121015
        foreground = #CFC8D6
        bold-color = #F4F1F6
        faint-opacity = 0.5
        cursor-color = #E8E2EE
        cursor-color-unfocused = #8C8496
        adjust-cursor-thickness = 1
        adjust-cursor-height = -18%
        adjust-cursor-width = -12.5%
        selection-background = #3A3442
        split-divider-color = #26222C
        palette = 0=#2C2832
        palette = 1=#E8737E
        palette = 2=#5FCB8A
        palette = 3=#E0B55A
        palette = 4=#6FA8FF
        palette = 5=#D58AD0
        palette = 6=#5CC6C9
        palette = 7=#E8E2EE
        palette = 8=#8C8496
        palette = 9=#F29AA2
        palette = 10=#8ADBA9
        palette = 11=#ECCB85
        palette = 12=#9DC3FF
        palette = 13=#E3ADDF
        palette = 14=#8AD8DA
        palette = 15=#F1EEF5

        """
}

/// View → Classic Window Style.
@MainActor
final class WindowStylePreferences: ObservableObject {
    static let shared = WindowStylePreferences()

    @Published var isMockup = LosttyWindowStyle.isMockup {
        didSet {
            guard isMockup != oldValue else { return }
            UserDefaults.ghostty.set(!isMockup, forKey: LosttyWindowStyle.key)
            (NSApp.delegate as? AppDelegate)?.ghostty.reloadConfig()
        }
    }

    static func installMenuItem(before anchor: NSMenuItem?) {
        guard let anchor, let menu = anchor.menu else { return }
        let item = NSMenuItem(title: "Classic Window Style", action: #selector(MenuTarget.toggle(_:)), keyEquivalent: "")
        item.target = MenuTarget.shared
        let index = menu.index(of: anchor)
        menu.insertItem(item, at: index)
        menu.insertItem(.separator(), at: index + 1)
    }

    @MainActor
    final class MenuTarget: NSObject, NSMenuItemValidation {
        static let shared = MenuTarget()

        @objc func toggle(_ sender: Any?) { WindowStylePreferences.shared.isMockup.toggle() }

        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            item.state = WindowStylePreferences.shared.isMockup ? .off : .on
            return true
        }
    }
}
#endif
