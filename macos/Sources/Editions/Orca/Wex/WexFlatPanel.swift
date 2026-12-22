#if os(macOS)
import SwiftUI

/// wex's floating chrome over the canvas (the + button and its menu, the
/// dock): the raised surface inside a hairline, flat, no glass or glow.
struct WexFlatPanel<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(shape.fill(LosttyTheme.surfaceRaised))
            .overlay(shape.strokeBorder(LosttyTheme.hairline, lineWidth: 1).allowsHitTesting(false))
    }
}
#endif
