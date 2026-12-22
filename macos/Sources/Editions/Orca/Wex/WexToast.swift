import AppKit
import SwiftUI

/// The canvas's toast (the artifact's `.toast`): 14pt from the canvas's top, centered, at most half
/// the canvas wide (CSS's left 50% leaves it that much), fading in and out over .2s, gone after 2.2s.
@MainActor
final class WexToast: ObservableObject {
    @Published private(set) var text = ""
    @Published private(set) var shown = false
    private var hide: DispatchWorkItem?

    func show(_ message: String) {
        text = message
        withAnimation(WexAskStyle.ease(0.2)) { shown = true }
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in withAnimation(WexAskStyle.ease(0.2)) { self?.shown = false } }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }
}

struct WexToastView: View {
    @ObservedObject var toast: WexToast

    var body: some View {
        GeometryReader { geo in
            // CSS's line-height 1.35: a 16.875pt line, 15 as SwiftUI sets 12.5pt; it wraps. Chrome
            // draws the glyphs at the line's top (the shots line up), so the 1.875 goes below.
            Text(toast.text)
                .font(.system(size: 12.5))
                .foregroundStyle(WexTheme.textPrimary)
                .lineSpacing(1.875)
                .padding(.bottom, 1.875)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 15)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 18, style: .circular).fill(WexTheme.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
                .frame(maxWidth: geo.size.width / 2)
                .opacity(toast.shown ? 1 : 0)
                .padding(.top, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea()
        .accessibilityHidden(!toast.shown)
    }
}

/// Over the canvas, taking no clicks.
final class WexToastHost: NSHostingView<WexToastView> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
