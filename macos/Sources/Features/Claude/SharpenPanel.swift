#if os(macOS)
import SwiftUI

/// What the bottom bar's Sharpen button opens: this terminal's switch, and
/// its latest messages. A click on a rewritten one shows what changed.
struct SharpenPanel: View {
    let pane: UUID
    /// Shows a rewrite beside what was typed.
    let show: (Sharpener.Entry) -> Void
    @ObservedObject private var sharpens = PaneSharpens.shared
    @State private var recent: [Sharpener.Entry] = []

    var body: some View {
        SharpenPanelContent(
            isOn: Binding { sharpens.isOn(pane) } set: { sharpens.setOn($0, for: pane) }, recent: recent, show: show)
            .task(id: sharpens.entries[pane]?.id) {
                let pane = pane
                recent = await Task.detached(priority: .userInitiated) { Sharpener.readRecent(pane: pane) }.value
            }
    }
}

/// The panel, from plain values.
struct SharpenPanelContent: View {
    @Binding var isOn: Bool
    let recent: [Sharpener.Entry]
    var show: (Sharpener.Entry) -> Void = { _ in }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let look = PaneTaskLook(light: scheme == .light)
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: $isOn) {
                Text("Sharpen in this terminal").font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(look.done)
            Text("Tidies rambly messages and tags each one.")
                .font(.system(size: 12)).foregroundStyle(look.meta)
                .padding(.top, 3).padding(.bottom, 10)
            ForEach(recent) { entry in
                look.line.frame(height: 1)
                SharpenPanelRow(entry: entry, look: look) { show(entry) }
            }
        }
        .padding(14)
        .frame(width: 330)
    }
}

private struct SharpenPanelRow: View {
    let entry: Sharpener.Entry
    let look: PaneTaskLook
    let show: () -> Void
    @State private var hovering = false

    private var result: String {
        guard entry.isRewrite else { return "sent as is" }
        let added = entry.added?.count ?? 0
        if added > 0 { return "+ \(added) added" }
        return entry.terms?.isEmpty == false ? "field terms" : "sharpened"
    }

    var body: some View {
        Button(action: show) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text(entry.sent.split(whereSeparator: \.isNewline).joined(separator: " "))
                        .foregroundStyle(look.text).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(result)
                        .foregroundStyle(entry.addedNote != nil ? look.done : look.meta)
                        .fixedSize()
                }
                .font(.system(size: 12.5))
                if let tags = entry.tagsNote {
                    Text(tags).font(.system(size: 11.5)).foregroundStyle(look.meta)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 7)
            .background(hovering && entry.isRewrite ? look.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .allowsHitTesting(entry.isRewrite)
        .help(entry.isRewrite ? "See what changed" : "")
    }
}
#endif
