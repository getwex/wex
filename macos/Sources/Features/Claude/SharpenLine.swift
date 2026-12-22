#if os(macOS)
import AppKit
import SwiftUI

/// Above the bottom bar after the prompt sharpener rewrote the focused
/// pane's latest prompt: a line, as tall as a task's row, saying so and
/// naming what it added. A click shows what you typed beside what Claude
/// got, over the bottom of the terminal, so the terminal keeps its size and
/// the line stays under the pointer.
struct SharpenLine: View {
    @ObservedObject var model: ExtensionSidebarModel
    @ObservedObject private var sharpens = PaneSharpens.shared

    private var chrome: NSColor { model.cardColor ?? model.chromeColor ?? .windowBackgroundColor }

    var body: some View {
        if model.sharpenLineHeight > 0, let pane = model.focusedSurfaceID, let entry = sharpens.entries[pane] {
            SharpenLineRow(
                tags: entry.tagsNote, note: entry.addedNote, open: model.showsSharpened, look: PaneTaskLook(light: chrome.isLight),
                toggle: { model.showsSharpened.toggle() }, dismiss: { sharpens.clear(pane) })
                .background(Color(nsColor: chrome))
        }
    }
}

/// The line, from plain values.
struct SharpenLineRow: View {
    var tags: String?
    let note: String?
    let open: Bool
    let look: PaneTaskLook
    var toggle: () -> Void = {}
    var dismiss: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        // In a narrow card the chevron stands alone, so what was added
        // keeps its room.
        ViewThatFits(in: .horizontal) {
            row { hint(words: true) }
            row { hint(words: false) }
        }
        .frame(height: PaneTaskRows.rowHeight)
        .background(open ? look.open : hovering ? look.hover : .clear)
        .overlay(alignment: .top) { look.line.frame(height: 1) }
        .onHover { hovering = $0 }
    }

    private func hint(words: Bool) -> some View {
        HStack(spacing: 4) {
            if words { Text(open ? "Hide" : "See what changed").font(.system(size: 11.5)) }
            Image(systemName: open ? "chevron.down" : "chevron.up").font(.system(size: 8, weight: .semibold))
        }
        .foregroundStyle(hovering ? look.text : look.meta)
        .fixedSize()
    }

    private func row(@ViewBuilder _ hint: () -> some View) -> some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    OrcaBarArt.stroked(OrcaBarArt.wand, width: 1.1)
                        .frame(width: 13, height: 13)
                        .frame(width: 16, height: 16)
                        .foregroundStyle(look.text)
                    Text("Sharpened your message")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(look.text)
                        .fixedSize()
                    if let tags {
                        Text(tags).font(.system(size: 12)).foregroundStyle(look.meta).lineLimit(1)
                    }
                    if let note {
                        Text(note).font(.system(size: 12)).foregroundStyle(look.done).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    hint()
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide what you typed and what Claude got" : "See what you typed beside what Claude got")
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(look.dim)
                    .frame(width: 18, height: PaneTaskRows.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
            .help("Dismiss")
        }
        .padding(.leading, 12)
        .padding(.trailing, 7)
    }
}

/// SharpenComparison over the bottom of the terminal while it's open.
struct SharpenedOverlay: View {
    @ObservedObject var model: ExtensionSidebarModel
    @ObservedObject private var sharpens = PaneSharpens.shared

    private var chrome: NSColor { model.cardColor ?? model.chromeColor ?? .windowBackgroundColor }

    var body: some View {
        if model.showsSharpened, let entry = model.focusedSurfaceID.flatMap({ sharpens.entries[$0] }) {
            SharpenComparison(entry: entry, look: PaneTaskLook(light: chrome.isLight))
                .background(Color(nsColor: chrome))
                .transition(.opacity)
        }
    }
}

/// What you typed, what was cut struck through, beside what Claude got,
/// what was added marked, and each field term it swapped in beside the
/// wording it stands for.
struct SharpenComparison: View {
    static let maxText: CGFloat = 170

    let entry: Sharpener.Entry
    let look: PaneTaskLook

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                column("You said", typed)
                column("Claude got", sent)
            }
            .fixedSize(horizontal: false, vertical: true)
            if let terms = entry.terms, !terms.isEmpty {
                Text(terms.map { "\($0.from) → \($0.to)" }.joined(separator: "\n"))
                    .font(.system(size: 12)).foregroundStyle(look.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Text(entry.summary)
                if let tags = entry.tagsNote { Text(tags).lineLimit(1) }
                Spacer(minLength: 0)
                if entry.cut?.isEmpty == false { Text("cut").strikethrough().foregroundStyle(look.dim) }
                if entry.addedNote != nil { Text("added").foregroundStyle(look.done) }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(look.meta)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(look.hover)
        .overlay(alignment: .top) { look.line.frame(height: 1) }
    }

    private var typed: AttributedString {
        Self.marked(entry.original, entry.cut ?? []) {
            $0.foregroundColor = look.dim
            $0.strikethroughStyle = .single
        }
    }

    private var sent: AttributedString {
        Self.marked(entry.sent, entry.added?.map(\.text) ?? []) {
            $0.foregroundColor = look.done
            $0.backgroundColor = look.done.opacity(0.12)
        }
    }

    private static func marked(
        _ text: String, _ phrases: [String], _ style: (inout AttributeContainer) -> Void
    ) -> AttributedString {
        var marks = AttributeContainer()
        style(&marks)
        var result = AttributedString(), end = text.startIndex
        for range in Sharpener.marks(phrases, in: text) {
            result += AttributedString(text[end..<range.lowerBound])
            result += AttributedString(text[range], attributes: marks)
            end = range.upperBound
        }
        return result + AttributedString(text[end...])
    }

    private func column(_ title: String, _ text: AttributedString) -> some View {
        let words = Text(text)
            .font(.system(size: 12.5))
            .lineSpacing(3)
            .foregroundStyle(look.text)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(look.meta)
            // A long prompt scrolls.
            ViewThatFits(in: .vertical) {
                words
                ScrollView { words }
            }
            .frame(maxHeight: Self.maxText, alignment: .top)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(look.track.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
#endif
