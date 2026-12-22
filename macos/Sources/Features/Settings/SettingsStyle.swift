#if os(macOS)
import AppKit
import SwiftUI

/// The Settings window's look: Wex's dark surfaces, setting groups with inset
/// dividers, and its own switches, segmented pickers, steppers and buttons.
enum SettingsLook {
    static let window = Color(losttyHex: 0x141218)
    static let sidebar = Color(losttyHex: 0x110F14)
    static let sidebarEdge = Color(losttyHex: 0x26222C)
    static let group = Color(losttyHex: 0x1C1921)
    static let line = Color(losttyHex: 0x2C2833)
    static let ink = Color(losttyHex: 0xF4F1F6)
    static let secondary = Color(losttyHex: 0xA39CAA)
    static let tertiary = Color(losttyHex: 0x766F7F)
    static let muted = Color(losttyHex: 0x554F5D)
    static let amber = Color(losttyHex: 0xE0A93B)
    static let amberBright = Color(losttyHex: 0xEBC064)
    static let rowHover = Color(losttyHex: 0x25212B)
    static let rowSelected = Color(losttyHex: 0x35303D)
    static let raised = Color(losttyHex: 0x211E26)
    static let rule = Color(losttyHex: 0xF4F1F6).opacity(0.07)
    static let ruleStrong = Color(losttyHex: 0xF4F1F6).opacity(0.14)
    static let well = Color(losttyHex: 0x100F14)
    static let control = Color(losttyHex: 0x29262F)
    static let chosen = Color(losttyHex: 0x393440)
    static let field = Color(losttyHex: 0x121015)
    static let terminalText = Color(losttyHex: 0xD6CFDE)
    static let terminalDim = Color(losttyHex: 0xABA3B5)
    static let terminalGreen = Color(losttyHex: 0x80C995)

    static let width: CGFloat = 720
    static let height: CGFloat = 520
    static let sidebarWidth: CGFloat = 196
}

/// A setting group: rows on a raised panel; put a `SettingsDivider` between rows.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 10).fill(SettingsLook.group))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SettingsLook.line))
    }
}

/// The line between two rows of a group, inset from its sides.
struct SettingsDivider: View {
    var body: some View {
        SettingsLook.line.frame(height: 1).padding(.horizontal, 14)
    }
}

/// One setting: its name, a caption under it, and its control at the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var caption: String?
    var disabled = false
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SettingsLook.ink)
                if let caption {
                    SettingsCaption(caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.disabled(disabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(disabled ? 0.45 : 1)
        .animation(.easeOut(duration: 0.15), value: disabled)
        .accessibilityElement(children: .contain)
    }
}

struct SettingsCaption: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(SettingsLook.secondary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The pointer becomes a hand over a control.
private struct PointerOnHover: ViewModifier {
    @Binding var hovering: Bool

    func body(content: Content) -> some View {
        content.onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

extension View {
    func settingsPointer(_ hovering: Binding<Bool>) -> some View {
        modifier(PointerOnHover(hovering: hovering))
    }
}

/// A light tap on the trackpad, as a control changes.
@MainActor func settingsHaptic() {
    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
}

/// Wex's switch: amber when on, a white dial either way.
struct SettingsSwitch: View {
    let label: String
    @Binding var isOn: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            settingsHaptic()
            isOn.toggle()
        } label: {
            let track = Capsule()
            ZStack(alignment: isOn ? .trailing : .leading) {
                track.fill(isOn ? (hovering ? SettingsLook.amberBright : SettingsLook.amber)
                               : (hovering ? Color(losttyHex: 0x2A2631) : SettingsLook.raised))
                track.strokeBorder(isOn ? Color.white.opacity(0.14)
                                   : (hovering ? SettingsLook.ruleStrong : SettingsLook.line))
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.45), radius: 1, y: 1)
                    .frame(width: 14, height: 14)
                    .padding(2)
            }
            .frame(width: 36, height: 20)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: isOn)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .contentShape(track)
        }
        .buttonStyle(SettingsPress())
        .settingsPointer($hovering)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// A row of choices in a dark well, the chosen one raised.
struct SettingsSegmented<Value: Hashable>: View {
    let label: String
    let choices: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                SettingsWellButton(title: choice.title, chosen: selection == choice.value, kind: .segment) {
                    selection = choice.value
                }
                .accessibilityLabel("\(label), \(choice.title)")
                .accessibilityAddTraits(selection == choice.value ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(SettingsLook.well))
        .fixedSize()
    }
}

/// − value +, in the same dark well.
struct SettingsStepper: View {
    let label: String
    let value: String
    let decrease: (() -> Void)?
    let increase: (() -> Void)?

    var body: some View {
        HStack(spacing: 2) {
            SettingsWellButton(title: "−", chosen: false, kind: .step, action: decrease ?? {})
                .disabled(decrease == nil)
                .accessibilityLabel("Decrease \(label)")
            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(SettingsLook.ink)
                .monospacedDigit()
                .frame(width: 48)
                .contentTransition(.numericText())
                .accessibilityLabel("\(label), \(value)")
            SettingsWellButton(title: "+", chosen: false, kind: .step, action: increase ?? {})
                .disabled(increase == nil)
                .accessibilityLabel("Increase \(label)")
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(SettingsLook.well))
        .fixedSize()
    }
}

struct SettingsWellButton: View {
    enum Kind { case segment, step }

    let title: String
    let chosen: Bool
    let kind: Kind
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button {
            settingsHaptic()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: chosen ? .medium : .regular))
                .foregroundStyle(chosen ? Color.white : kind == .step ? SettingsLook.ink : Color(losttyHex: 0xBEB7C7))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(fill))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(SettingsPress())
        .opacity(enabled ? 1 : 0.35)
        .animation(.easeOut(duration: 0.15), value: chosen)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .settingsPointer($hovering)
    }

    private var fill: Color {
        switch kind {
        case .segment: chosen ? SettingsLook.chosen : hovering ? Color.white.opacity(0.045) : .clear
        case .step: hovering ? Color(losttyHex: 0x34303B) : SettingsLook.control
        }
    }
}

/// Pressed, a control shrinks a little and darkens.
struct SettingsPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

/// A small raised button: Check now, Open file.
struct SettingsPillButton: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button {
            settingsHaptic()
            action()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SettingsLook.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? SettingsLook.rowHover : SettingsLook.raised))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(hovering ? SettingsLook.ruleStrong : SettingsLook.line))
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(SettingsPress())
        .animation(.easeOut(duration: 0.12), value: hovering)
        .settingsPointer($hovering)
    }
}

/// A pop-up of choices, drawn as Wex's raised picker: the chosen one's name and a chevron.
struct SettingsMenu<Value: Hashable>: View {
    let label: String
    /// Sections of choices, with a divider between sections.
    let sections: [[(value: Value, title: String)]]
    @Binding var selection: Value
    var minWidth: CGFloat = 184
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                if index > 0 { Divider() }
                ForEach(section, id: \.value) { choice in
                    Button {
                        settingsHaptic()
                        selection = choice.value
                    } label: {
                        if choice.value == selection {
                            Label(choice.title, systemImage: "checkmark")
                        } else {
                            Text(choice.title)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(SettingsLook.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(SettingsLook.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: minWidth, minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? SettingsLook.rowHover : SettingsLook.raised))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(hovering ? SettingsLook.ruleStrong : SettingsLook.line))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.button)
        .buttonStyle(SettingsPress())
        .menuIndicator(.hidden)
        .fixedSize()
        .animation(.easeOut(duration: 0.12), value: hovering)
        .settingsPointer($hovering)
        .accessibilityLabel(label)
        .accessibilityValue(title)
    }

    private var title: String {
        sections.joined().first { $0.value == selection }?.title ?? ""
    }
}

/// A dotted dark stage for a live preview.
struct SettingsStage<Content: View>: View {
    var height: CGFloat?
    var dot = Color(losttyHex: 0x322E38)
    var spacing: CGFloat = 13
    var fill = Color(losttyHex: 0x100E13)
    var radius: CGFloat = 11
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                Canvas { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(fill))
                    var x = (size.width.truncatingRemainder(dividingBy: spacing)) / 2
                    while x < size.width {
                        var y = (size.height.truncatingRemainder(dividingBy: spacing)) / 2
                        while y < size.height {
                            context.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)), with: .color(dot))
                            y += spacing
                        }
                        x += spacing
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(SettingsLook.line))
            .accessibilityElement(children: .combine)
    }
}
#endif
