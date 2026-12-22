#if os(macOS)
import SwiftUI

/// Puts the bottom bar (Claude's usage, or the apps) below the terminal
/// content, and between the two the line for a sharpened prompt and, while
/// the focused pane's Claude has background tasks, their strip (the window
/// grows for them); over the terminal's top, your request once it scrolls
/// out of view (TurnPin). An open one
/// covers the terminal content, as an open overlay extension (Skins) does;
/// an open window extension (Branches) covers everything here, the bottom
/// bar included, until closed. The terminal never changes size for an app.
struct ExtensionSidebarLayout<Content: View>: View {
    @ObservedObject var model: ExtensionSidebarModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                content()
                    // Lostty: where a new window's or card's question centers.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(NewWindowPromptOverlay.space)) } action: {
                        model.terminalsFrame = $0
                    }
                    .overlay(alignment: .top) { TurnPin(model: model) }
                    .overlay(alignment: .bottom) { SharpenedOverlay(model: model) }
            }
            .overlay { PaneTaskOverlay(model: model) }
            .modifier(WexShellBox())
            .overlay {
                if let ext = model.active, ext.presentation == .overlay {
                    ExtensionContentView(ext: ext, model: model)
                        .transition(.opacity)
                }
            }
            // Above an open app, so it never hides a notification.
            .overlay(alignment: .topTrailing) {
                if model.showsNotifications { NotificationStackView() }
            }
            // The Lostty window style (wex) has no Sharpened line for now: its look gets redone later.
            if model.showsSharpenLine { SharpenLine(model: model) }
            if model.showsTasks { PaneTaskStrip(model: model) }
            // Orca: the Mockup style's bar is the edition's (OrcaBottomBar).
            if LosttyWindowStyle.isMockup { OrcaBottomBar(model: model) } else { ClaudeUsageBar(model: model) }
        }
        .overlay {
            if let ext = model.active, ext.presentation == .window {
                ExtensionContentView(ext: ext, model: model)
                    .background(Color(nsColor: model.chromeColor ?? .windowBackgroundColor))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.active)
        .animation(LosttyWindowStyle.isMockup ? nil : .easeOut(duration: 0.15), value: model.openTaskID)
        .animation(.easeOut(duration: 0.15), value: model.showsSharpened)
        .animation(.easeOut(duration: 0.15), value: model.showsTurn)
    }
}
#endif
