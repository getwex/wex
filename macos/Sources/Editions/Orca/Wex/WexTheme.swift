import AppKit
import SwiftUI

/// wex's look, from the "wex side menu" artifact:
/// its CSS variables and WEX_TOKENS, in one place for the side menu, the canvas and the cards.
enum WexTheme {
    static let background = LosttyTheme.background
    static let surface = LosttyTheme.surface
    static let surfaceRaised = LosttyTheme.surfaceRaised
    static let hairline = LosttyTheme.hairline
    static let barHairline = Color(losttyHex: 0x26222C)
    static let textPrimary = LosttyTheme.textPrimary
    static let textSecondary = LosttyTheme.textSecondary
    static let accent = LosttyTheme.accent
    static let success = LosttyTheme.success
    static let warning = LosttyTheme.warning
    static let danger = LosttyTheme.danger

    static let rowHover = Color(losttyHex: 0x25212B)
    static let rowSelected = Color(losttyHex: 0x35303D)
    static let rowRule = Color(losttyHex: 0xF4F1F6).opacity(0.07)

    static let terminalBackground = Color(losttyHex: 0x121015)
    static let terminalForeground = Color(losttyHex: 0xCFC8D6)

    static let cardRadius: CGFloat = 12
    static let cardHeader: CGFloat = 54
    static let cardBar: CGFloat = 46

    static let sideMenuWidth: CGFloat = 304
    /// The width before, kept by every drag: a menu left at it widens to the new one.
    static let oldSideMenuWidth: CGFloat = 270
    static let sideMenuMinWidth: CGFloat = 200
    static let sideMenuMaxWidth: CGFloat = 440

    /// A pan to a card or zone: .45s, cubic-bezier(.25,.8,.3,1), zoom unchanged.
    static let glide: TimeInterval = 0.45
    /// The active card's border fades in and out over .22s.
    static let focusFade: TimeInterval = 0.22

    static func zoneHex(_ color: CanvasZone.Color) -> UInt32 {
        switch color {
        case .blue: 0x4C8DF6
        case .green: 0x3FB27F
        case .orange: 0xF08A3C
        case .purple: 0x9B6BF2
        case .pink: 0xE5199C
        case .teal: 0x2EB6B0
        case .yellow: 0xE0C23A
        case .red: 0xE5484D
        }
    }

    static func zone(_ color: CanvasZone.Color) -> Color { Color(losttyHex: zoneHex(color)) }

    static func nsZone(_ color: CanvasZone.Color) -> NSColor { NSColor(losttyHex: zoneHex(color)) }

    /// A sub-zone's square: its parent's color mixed 45% with white.
    static func subZoneSquare(_ color: CanvasZone.Color) -> Color {
        Color(nsColor: WexCanvas.mix(nsZone(color), 0.45, .white))
    }

    /// A terminal's status, as the side menu and the pin draw it.
    enum Status: String, CaseIterable {
        case waiting, working, idle, asleep

        var title: String {
            switch self {
            case .working: "Working"
            case .waiting: "Waiting on you"
            case .idle: "Idle"
            case .asleep: "Asleep"
            }
        }

        /// The mark's color (the artifact's `tone`).
        var tone: Color {
            switch self {
            case .working: WexTheme.success
            case .waiting: WexTheme.warning
            case .idle: Color(losttyHex: 0x7D7585)
            case .asleep: Color(losttyHex: 0x5A5360)
            }
        }
    }
}

extension NSColor {
    convenience init(losttyHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
    }
}
