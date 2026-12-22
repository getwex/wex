#if os(macOS)
import SwiftUI

/// The wex tile (the squircle with its X), drawn from `WexLogoArt`.
struct OrcaWexMark: View {
    let size: CGFloat

    private static let box = CGRect(x: 0, y: 0, width: 44, height: 44)

    var body: some View {
        Canvas { ctx, area in
            let scale = area.height / Self.box.height
            ctx.scaleBy(x: scale, y: scale)
            for (fill, d) in WexLogoArt.tile {
                ctx.fill(SVGPath.parse(d), with: .color(Color(losttyHex: fill)))
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("wex")
    }
}

/// A lone shell's header icon: the wex tile while its new-terminal question
/// is up (nothing runs there yet), the shell's prompt after.
struct OrcaNewTerminalMark: View {
    @ObservedObject var sidebar: ExtensionSidebarModel

    var body: some View {
        if sidebar.newWindowPrompt != nil {
            OrcaWexMark(size: 20)
        } else {
            WexAgentIcon(agent: nil, size: 20)
        }
    }
}
#endif
