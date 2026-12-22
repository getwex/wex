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
    @Binding var expanded: Bool

    @State private var hovering = false
    @State private var popped = false
    @State private var keyboardFocus = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var countLabel: String {
        count == 1 ? "1 change" : "\(count) changes"
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                Text(countLabel)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .scaleEffect(popped ? 1.2 : 1)
            }
        }
        .buttonStyle(UpdateChangesButtonStyle(expanded: expanded, hovering: hovering, focused: focused && keyboardFocus))
        .backport.pointerStyle(.link)
        .onHover { hovering = $0 }
        .focusable()
        .focused($focused)
        .onChange(of: focused) { _, now in
            keyboardFocus = now && NSApp.currentEvent?.type == .keyDown
        }
        .modifier(NoDefaultFocusRing())
        .backport.onKeyPress(.return) { _ in toggle(); return .handled }
        .backport.onKeyPress(.space) { _ in toggle(); return .handled }
        .help(expanded ? "Hide changes" : "Show changes")
        .accessibilityLabel(expanded ? "Hide \(countLabel)" : "Show \(countLabel)")
        .accessibilityAddTraits(expanded ? .isSelected : [])
    }

    private func toggle() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
            expanded.toggle()
        }
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.12)) { popped = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.6)) { popped = false }
        }
    }
}

private struct UpdateChangesButtonStyle: ButtonStyle {
    let expanded: Bool
    let hovering: Bool
    let focused: Bool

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
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.08), value: pressed)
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

/// The changes in a ready update, grouped by area so a long list stays easy to skim.
struct UpdateChangesList: View {
    let changes: [String]
    let maxHeight: CGFloat

    private var groups: [UpdateChangeGroup] { UpdateChangeGroup.make(changes) }

    var body: some View {
        let groups = self.groups
        let showHeaders = groups.count > 1 || groups.first?.area != UpdateChangeGroup.otherArea

        ViewThatFits(in: .vertical) {
            rows(groups, showHeaders: showHeaders)
            ScrollView(.vertical, showsIndicators: true) {
                rows(groups, showHeaders: showHeaders)
            }
        }
        .frame(maxHeight: maxHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LosttyTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LosttyTheme.hairline, lineWidth: 1)
        )
    }

    private func rows(_ groups: [UpdateChangeGroup], showHeaders: Bool) -> some View {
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
