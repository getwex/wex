#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// SwiftUI on the canvas. Under the canvas zoom (an ancestor magnified) SwiftUI misreads where the
/// pointer is: it sees the true point times the zoom, measured from its top left, so clicks, hover and
/// drags land on the wrong control or none (canvas UI checklist C-01). Here the SwiftUI host is kept at
/// the window's own scale, the zoom undone in this view's bounds, and SwiftUI draws the zoom itself, so
/// it knows it and every event lands where it's drawn. Use it for any SwiftUI placed on the canvas,
/// never a bare NSHostingView.
@MainActor
class CanvasHostingView<Content: View>: NSView {
    private let zoom = CanvasHostZoom()
    private let host: NSHostingView<CanvasHostZoomed<Content>>
    private var watch: AnyCancellable?
    /// Whether its card is the focused one: a scroll over it then scrolls its
    /// lists, as over the focused pane; over any other it pans the canvas.
    var isFocused: () -> Bool = { false }

    var content: Content {
        get { host.rootView.content }
        set { host.rootView = CanvasHostZoomed(zoom: zoom, content: newValue) }
    }

    /// Window points per point of this view's frame: the canvas zoom, nesting included.
    var scale: CGFloat {
        guard let superview else { return 1 }
        let size = superview.convert(NSSize(width: 1, height: 1), to: nil)
        return size.width > 0 && size.width.isFinite ? size.width : 1
    }

    init(rootView: Content) {
        host = NSHostingView(rootView: CanvasHostZoomed(zoom: zoom, content: rootView))
        super.init(frame: .zero)
        addSubview(host)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    /// A scroll is the canvas's unless it claims it as it starts
    /// (CanvasScrollView.claims), so SwiftUI's lists never see a swipe that
    /// pans, nor one that slides this view under the pointer mid-pan.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard let event = CanvasScrollView.deliveringScroll, let canvas = enclosingScrollView as? CanvasScrollView else { return hit }
        if CanvasScrollView.startsScroll(event) {
            canvas.scrollingList = canvas.claims(event, focused: isFocused()) ? self : nil
        }
        return canvas.scrollingList === self ? hit : self
    }

    override func scrollWheel(with event: NSEvent) {
        if let canvas = enclosingScrollView as? CanvasScrollView {
            canvas.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A zoom or pan changes the clip view's bounds.
        watch = enclosingScrollView.map { scroll in
            scroll.contentView.postsBoundsChangedNotifications = true
            return NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: scroll.contentView)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        }
        follow()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        follow()
    }

    /// Keeps the host at 1:1 with the window and tells SwiftUI the zoom and the size to lay out in.
    func follow() {
        let scale = scale
        let size = frame.size
        let bounds = NSSize(width: size.width * scale, height: size.height * scale)
        if self.bounds.size != bounds { setBoundsSize(bounds) }
        if host.frame != self.bounds { host.frame = self.bounds }
        if zoom.scale != scale { zoom.scale = scale }
        if zoom.size != size { zoom.size = size }
    }
}

@MainActor
final class CanvasHostZoom: ObservableObject {
    @Published var scale: CGFloat = 1
    @Published var size: CGSize = .zero
}

/// The content laid out at the view's own size, drawn at the zoom from the top left.
struct CanvasHostZoomed<Content: View>: View {
    @ObservedObject var zoom: CanvasHostZoom
    let content: Content

    var body: some View {
        content
            .frame(width: zoom.size.width, height: zoom.size.height)
            .scaleEffect(zoom.scale, anchor: .topLeading)
            .frame(width: zoom.size.width * zoom.scale, height: zoom.size.height * zoom.scale, alignment: .topLeading)
    }
}
#endif
