import SwiftUI

/// The side menu, top to bottom as in the artifact: the logo row (40pt, logo at the right),
/// "Search or ask", the Zone/Status switch with the terminals list, and the minimap (150pt).
struct WexSideMenu: View {
    @ObservedObject var state: WexSideMenuState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                WexLogoView()
            }
            .padding(.trailing, 14)
            .padding(.bottom, 1)
            .frame(height: 40)
            WexSearchBox(state: state)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            WexTerminalList(state: state)
                .frame(maxHeight: .infinity)
            WexMinimap(state: state)
                .frame(height: 150)
        }
        // The content stops at the 1pt right border, as the artifact's box sizing has it.
        .padding(.trailing, 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WexTheme.surface)
        .overlay(alignment: .trailing) {
            Rectangle().fill(WexTheme.hairline).frame(width: 1)
        }
        .ignoresSafeArea()
    }
}
