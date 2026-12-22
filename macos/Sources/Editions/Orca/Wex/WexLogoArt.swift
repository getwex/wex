// swiftlint:disable line_length
import SwiftUI

/// The wex logo: the word "wex" alone. A tap switches to the earlier all-block WEX (viewBox -1 11 138 44),
/// remembered. The squircle tile with its sharpened X stays as the app's mark.
enum WexLogoArt {
    /// The wordmark's outline and its bounds: lowercase Arial at weight 600 (Arial has no semibold, so its
    /// Bold, as a browser resolves it) with letter spacing -0.07em. It's outlined at 100pt, the logo's
    /// reference size, and scaled as a whole, so the spacing shrinks with the letters.
    static let word: (path: Path, box: CGRect) = {
        let size: CGFloat = 100
        let font = CTFontCreateWithName("Arial-BoldMT" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "wex", attributes: [.font: font, .kern: -0.07 * size]))
        let outline = CGMutablePath()
        for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var spots = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &spots)
            for (glyph, spot) in zip(glyphs, spots) {
                // Flipped: CoreText's y runs up, the canvas's down.
                var place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: spot.x, ty: -spot.y)
                if let shape = CTFontCreatePathForGlyph(font, glyph, &place) { outline.addPath(shape) }
            }
        }
        return (Path(outline), outline.boundingBoxOfPath)
    }()

    /// The tile's (fill, SVG path) pairs: dark with a light X, as the app icon (macos/Icons/wex-mac.svg).
    static let tile: [(UInt32, String)] = [
        (0x17151B, "M22.00 1.00C33.74 1.00 37.50 1.04 40.23 3.77C42.96 6.50 43.00 10.26 43.00 22.00C43.00 33.74 42.96 37.50 40.23 40.23C37.50 42.96 33.74 43.00 22.00 43.00C10.26 43.00 6.50 42.96 3.77 40.23C1.04 37.50 1.00 33.74 1.00 22.00C1.00 10.26 1.04 6.50 3.77 3.77C6.50 1.04 10.26 1.00 22.00 1.00Z"),
        (0xF4F1F6, "M9.20 9.20L12.26 15.48L28.52 31.74L34.80 34.80L31.74 28.52L15.48 12.26Z"),
        (0xF4F1F6, "M9.20 34.80L15.48 31.74L31.74 15.48L34.80 9.20L28.52 12.26L12.26 28.52Z"),
    ]
    static let block = "M0.00 15.00Q0 12 3.00 12.00L9.00 12.00Q12 12 12.00 15.00L12.00 40.00Q12 42 14.00 42.00L16.00 42.00Q18 42 18.00 40.00L18.00 25.00Q18 22 21.00 22.00L27.00 22.00Q30 22 30.00 25.00L30.00 40.00Q30 42 32.00 42.00L34.00 42.00Q36 42 36.00 40.00L36.00 15.00Q36 12 39.00 12.00L45.00 12.00Q48 12 48.00 15.00L48.00 46.00Q48 54 40.00 54.00L8.00 54.00Q0 54 0.00 46.00ZM54.00 20.00Q54 12 62.00 12.00L87.00 12.00Q90 12 90.00 15.00L90.00 19.50Q90 22.5 87.00 22.50L68.00 22.50Q66 22.5 66.00 24.50L66.00 25.75Q66 27.75 68.00 27.75L79.00 27.75Q82 27.75 82.00 30.75L82.00 35.25Q82 38.25 79.00 38.25L68.00 38.25Q66 38.25 66.00 40.25L66.00 41.50Q66 43.5 68.00 43.50L87.00 43.50Q90 43.5 90.00 46.50L90.00 51.00Q90 54 87.00 54.00L62.00 54.00Q54 54 54.00 46.00ZM96.00 15.00Q96 12 99.00 12.00L108.00 12.00Q111 12 111.00 15.00L111.00 23.00Q111 25 113.00 25.00L119.00 25.00Q121 25 121.00 23.00L121.00 15.00Q121 12 124.00 12.00L133.00 12.00Q136 12 136.00 15.00L136.00 23.00Q136 26 133.00 26.00L131.00 26.00Q129 26 129.00 28.00L129.00 38.00Q129 40 131.00 40.00L133.00 40.00Q136 40 136.00 43.00L136.00 51.00Q136 54 133.00 54.00L124.00 54.00Q121 54 121.00 51.00L121.00 43.00Q121 41 119.00 41.00L113.00 41.00Q111 41 111.00 43.00L111.00 51.00Q111 54 108.00 54.00L99.00 54.00Q96 54 96.00 51.00L96.00 43.00Q96 40 99.00 40.00L101.00 40.00Q103 40 103.00 38.00L103.00 28.00Q103 26 101.00 26.00L99.00 26.00Q96 26 96.00 23.00Z"
    static let blockBox = CGRect(x: -1, y: 11, width: 138, height: 44)
}
// swiftlint:enable line_length
