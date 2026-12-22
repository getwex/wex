#if os(macOS)
import AppKit

extension AgentAttention {
    /// Orca's colors (Tailwind's 500s): orange asks permission, red
    /// failed, amber needs you, yellow works, emerald done.
    var color: NSColor {
        switch self {
        case .needsPermission: Self.rgb(0xF9, 0x73, 0x16)
        case .failed: Self.rgb(0xEF, 0x44, 0x44)
        case .needsYou: Self.rgb(0xF5, 0x9E, 0x0B)
        case .working, .quiet: Self.rgb(0xEA, 0xB3, 0x08)
        case .done: Self.rgb(0x10, 0xB9, 0x81)
        }
    }

    /// The dot in `rect`: filled when it's an outcome; a ring while it
    /// works, dashed and faint when nothing was heard lately; a white
    /// center on a permission ask, to tell it from amber at a glance.
    func drawDot(in rect: CGRect) {
        let line = max(1.2, rect.width * 0.2)
        switch self {
        case .working, .quiet:
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: line / 2, dy: line / 2))
            ring.lineWidth = line
            if case .quiet = self {
                ring.setLineDash([line, line], count: 2, phase: 0)
                color.withAlphaComponent(0.6).setStroke()
            } else {
                color.setStroke()
            }
            ring.stroke()
        default:
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            if self == .needsPermission {
                NSColor.white.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: rect.width * 0.34, dy: rect.height * 0.34)).fill()
            }
        }
    }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }
}
#endif
