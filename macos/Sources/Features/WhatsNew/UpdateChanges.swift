#if os(macOS)
import AppKit
import Foundation
import SwiftUI

/// The changes to one part of Wex, from titles such as "Canvas: the + button
/// opens one panel".
struct UpdateChangeGroup: Equatable {
    static let otherArea = "Other"
    /// A longer start than this is a sentence with a colon in it, not a part.
    static let longestArea = 40

    let area: String
    var changes: [String]

    /// A group for each part, in the order they first come up; what names
    /// none goes last.
    static func make(_ changes: [String]) -> [UpdateChangeGroup] {
        var groups: [UpdateChangeGroup] = []
        var other = UpdateChangeGroup(area: otherArea, changes: [])
        for change in changes {
            guard let colon = change.range(of: ": "),
                  change.distance(from: change.startIndex, to: colon.lowerBound) <= longestArea else {
                other.changes.append(change)
                continue
            }
            let area = String(change[..<colon.lowerBound])
            let rest = change[colon.upperBound...]
            let text = rest.prefix(1).uppercased() + rest.dropFirst()
            if let index = groups.firstIndex(where: { $0.area.caseInsensitiveCompare(area) == .orderedSame }) {
                groups[index].changes.append(text)
            } else {
                groups.append(UpdateChangeGroup(area: area, changes: [text]))
            }
        }
        return other.changes.isEmpty ? groups : groups + [other]
    }
}

/// Expands and collapses the update bubble's change list.
struct UpdateChangesButton: View {
    let count: Int
    let expanded: Bool
    let action: () -> Void

    @State private var hovering = false
    @State private var keyboardFocus = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var countLabel: String {
        count == 1 ? "1 change" : "\(count) changes"
    }

    var body: some View {
        Button(action: trigger) {
            HStack(spacing: 4) {
                Text(countLabel)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
        }
        .buttonStyle(UpdateChangesButtonStyle(
            expanded: expanded,
            hovering: hovering,
            focused: focused && keyboardFocus,
            reduceMotion: reduceMotion))
        .backport.pointerStyle(.link)
        .onHover { hovering = $0 }
        .focusable()
        .focused($focused)
        .onChange(of: focused) { _, now in
            keyboardFocus = now && NSApp.currentEvent?.type == .keyDown
        }
        .modifier(NoDefaultFocusRing())
        .backport.onKeyPress(.return) { _ in trigger(); return .handled }
        .backport.onKeyPress(.space) { _ in trigger(); return .handled }
        .help(expanded ? "Hide changes" : "Show changes")
        .accessibilityLabel(expanded ? "Hide \(countLabel)" : "Show \(countLabel)")
        .accessibilityAddTraits(expanded ? .isSelected : [])
    }

    private func trigger() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        action()
    }
}

private struct UpdateChangesButtonStyle: ButtonStyle {
    let expanded: Bool
    let hovering: Bool
    let focused: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let fillOpacity: Double = pressed ? 0.22 : hovering ? 0.14 : expanded ? 0.10 : 0.06
        let textColor = (hovering || pressed || expanded) ? LosttyTheme.textPrimary : LosttyTheme.textSecondary

        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(LosttyTheme.textPrimary.opacity(fillOpacity)))
            .overlay(Capsule().strokeBorder(LosttyTheme.hairline, lineWidth: 1))
            .overlay {
                if focused {
                    Capsule()
                        .strokeBorder(LosttyTheme.accent, lineWidth: 2)
                        .padding(-2)
                }
            }
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
    }
}

private struct NoDefaultFocusRing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}

/// The changes drawer below the update bubble's buttons. Keeps one mounted content
/// tree so its height is known before frame 1 and reveals through one animatable
/// progress value, moving the bubble's surface, border, shadow, and siblings below together.
struct UpdateChangesDrawer: View {
    /// Critically damped (~0.30s, zero visible bounce) so open, close, and mid-flight
    /// reversals share one continuous curve.
    static let motion: Animation = .spring(response: 0.30, dampingFraction: 1.0)

    let changes: [String]
    let maxHeight: CGFloat
    let expanded: Bool

    @State private var contentHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var groups: [UpdateChangeGroup] { UpdateChangeGroup.make(changes) }
    private var targetHeight: CGFloat {
        contentHeight > 0 ? min(contentHeight, maxHeight) : min(maxHeight, 120)
    }
    private var needsScroll: Bool { contentHeight > maxHeight + 1 }

    var body: some View {
        let groups = self.groups
        let showHeaders = groups.count > 1 || groups.first?.area != UpdateChangeGroup.otherArea

        Color.clear
            .modifier(DrawerReveal(
                progress: expanded ? 1 : 0,
                targetHeight: targetHeight,
                topGap: 10,
                needsScroll: needsScroll,
                expanded: expanded,
                rows: UpdateChangesRows(groups: groups, showHeaders: showHeaders),
                onMeasure: handleMeasure))
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
    }

    private func handleMeasure(_ measured: CGFloat) {
        guard abs(measured - contentHeight) > 0.5 else { return }
        if contentHeight == 0 || !expanded {
            contentHeight = measured
        } else {
            withAnimation(reduceMotion ? nil : Self.motion) {
                contentHeight = measured
            }
        }
    }
}

private struct DrawerReveal<Rows: View>: ViewModifier, Animatable {
    var progress: CGFloat
    var targetHeight: CGFloat
    let topGap: CGFloat
    let needsScroll: Bool
    let expanded: Bool
    let rows: Rows
    let onMeasure: (CGFloat) -> Void

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, targetHeight) }
        set {
            progress = newValue.first
            targetHeight = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let clamped = max(0, min(1, progress))
        let gap = topGap * clamped
        let trayHeight = max(0, targetHeight * clamped)
        let totalHeight = gap + trayHeight
        let trayShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let contentOpacity = min(1, clamped * 2.2)

        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                rows
                    .id("top")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onMeasure($0) }
            }
            .scrollDisabled(!needsScroll || clamped < 0.98)
            .scrollIndicators(needsScroll && clamped > 0.98 ? .automatic : .hidden)
            .onChange(of: expanded) { _, isExpanded in
                if isExpanded && clamped < 0.05 {
                    proxy.scrollTo("top", anchor: .top)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: targetHeight, alignment: .top)
        .opacity(contentOpacity)
        .frame(height: trayHeight, alignment: .top)
        .clipped()
        .background(trayShape.fill(LosttyTheme.surface))
        .clipShape(trayShape)
        .overlay(trayShape.strokeBorder(LosttyTheme.hairline, lineWidth: 1))
        .opacity(min(1, clamped * 4))
        .padding(.top, gap)
        .frame(maxWidth: .infinity, minHeight: totalHeight, maxHeight: totalHeight, alignment: .top)
        .clipped()
    }
}

private struct UpdateChangesRows: View {
    let groups: [UpdateChangeGroup]
    let showHeaders: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if index > 0 {
                    Rectangle()
                        .fill(LosttyTheme.hairline)
                        .frame(height: 1)
                        .padding(.vertical, 8)
                }
                VStack(alignment: .leading, spacing: 5) {
                    if showHeaders {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(group.area == UpdateChangeGroup.otherArea ? LosttyTheme.textSecondary : LosttyTheme.accent)
                                .frame(width: 5, height: 5)
                            Text(group.area)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(LosttyTheme.textPrimary)
                            Spacer(minLength: 0)
                            if groups.count > 1 {
                                Text("\(group.changes.count)")
                                    .font(LosttyFont.mono(size: 10.5, weight: .medium))
                                    .foregroundStyle(LosttyTheme.textSecondary)
                            }
                        }
                        .padding(.bottom, 1)
                    }
                    ForEach(Array(group.changes.enumerated()), id: \.offset) { _, change in
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text("•")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(LosttyTheme.textSecondary.opacity(0.6))
                            Text(change)
                                .font(.system(size: 12))
                                .foregroundStyle(LosttyTheme.textPrimary.opacity(0.92))
                                .lineSpacing(1.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
