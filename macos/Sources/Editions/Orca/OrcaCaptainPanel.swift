#if os(macOS)
import AppKit
import SwiftUI

/// Orca: Captain card helpers and the pinned side-menu row.
/// Captain uses `OrcaAgentViewPanel` over its terminal (no second chat log); this file keeps the
/// CardView hook and side-menu presentation cleanly separated from `OrcaCaptain.swift`.
enum OrcaCaptainPanel {
    @MainActor
    static func isCaptain(_ card: CardController) -> Bool {
        guard let pane = OrcaInstallQueuePanel.main(of: card) else { return false }
        return OrcaCaptain.shared.isCaptain(pane.id)
    }

    @MainActor
    /// A Captain's chat covers the card's own header too, as the mockup has one header: its own. Clicks on
    /// that header's empty part fall through to the card's, which moves, selects and renames the card.
    static func layOut(_ panel: inout OrcaAgentViewPanel?, card: CardController, in content: NSView, area: NSRect) {
        var area = area
        let header = OrcaStack.headerHeight(of: card)
        let captain = isCaptain(card) && !OrcaAgentViews.shared.terminal.contains(card.id)
        if captain { area = NSRect(x: area.minX, y: area.minY - header, width: area.width, height: area.height + header) }
        OrcaAgentViewPanel.layOut(&panel, card: card, in: content, area: area)
        if isCaptain(card) { panel?.passThroughTop = captain ? min(header, OrcaCaptainMetrics.header) : 0 }
    }
}

/// Pinned Captain row at the top of a zone in the side menu: compass mark, "Captain", and one quiet
/// amber dot while a decision waits. Never raises a window or steals focus.
struct OrcaCaptainMenuRow: View {
    @ObservedObject var list: WexListModel
    let pane: WexSnapshot.Pane
    let needsYou: Bool

    private var key: String { WexPaneRow.key(pane) }

    var body: some View {
        let selected = list.isOn(key)
        let hovered = list.hovered == key

        Button {
            list.click(pane: pane.id)
        } label: {
            EmptyView()
        }
        .buttonStyle(RowStyle(selected: selected, hovered: hovered, needsYou: needsYou))
        .onHover { list.hover(key, $0) }
        .modifier(WexKeyFocus(radius: 7, action: activate))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(needsYou ? "Captain, decision waiting" : "Captain")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, activate)
        .help(needsYou ? "Captain — a decision is waiting" : "Captain")
        .id(key)
    }

    private func activate() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        list.activate(pane: pane.id)
    }

    private struct RowStyle: ButtonStyle {
        let selected: Bool
        let hovered: Bool
        let needsYou: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 8) {
                OrcaCaptainCompass(size: 14, color: selected || hovered ? OrcaCaptainPalette.amberBright : OrcaCaptainPalette.amber)
                Text("Captain")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selected ? OrcaCaptainPalette.amberBright : WexTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if needsYou {
                    Circle()
                        .fill(OrcaCaptainPalette.amber)
                        .frame(width: 7, height: 7)
                        .overlay(
                            Circle()
                                .stroke(OrcaCaptainPalette.amber.opacity(0.24), lineWidth: 3)
                        )
                        .transition(reduceMotion ? .identity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        selected ? OrcaCaptainPalette.amberSoft
                        : configuration.isPressed ? WexTheme.rowSelected
                        : hovered ? WexTheme.rowHover
                        : OrcaCaptainPalette.amberSoft.opacity(0.45)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(selected ? OrcaCaptainPalette.amberBorder : WexTheme.rowRule, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .backport.pointerStyle(.link)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: needsYou)
        }
    }
}
#endif
