#if os(macOS)
import AppKit
import Foundation

/// A control whose hit frame or hit-test target disagrees with its drawn frame.
struct BugHitFrameViolation: Codable, Equatable {
    var source: String
    var label: String
    var className: String
    var zoom: Double
    var backingScale: Double
    var drawnFrameTopLeft: BugRect
    var hitFrameTopLeft: BugRect?
    var centerHitClassName: String?
    var reason: String
}

/// Audits a rendered window to verify that every visible control's hit frame
/// and hit-test target match its drawn frame within `tolerance` points.
@MainActor
enum BugHitFrameAudit {
    static let defaultTolerance: CGFloat = 2.0

    static func audit(
        window: NSWindow,
        zoom: CGFloat = 1.0,
        backingScale: CGFloat? = nil,
        tolerance: CGFloat = defaultTolerance
    ) -> [BugHitFrameViolation] {
        window.layoutIfNeeded()
        guard let root = window.contentView?.superview ?? window.contentView else { return [] }
        let scale = Double(backingScale ?? window.backingScaleFactor)
        let windowFrame = window.frame
        var violations: [BugHitFrameViolation] = []

        func walk(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0.01 else { return }

            if let control = view as? NSControl, control.isEnabled {
                let drawnInWindow = control.convert(control.bounds, to: nil)
                let visibleWindowRect = root.convert(root.bounds, to: nil)
                let clipped = drawnInWindow.intersection(visibleWindowRect)

                if !clipped.isNull, clipped.width >= 4, clipped.height >= 4 {
                    let drawnTopLeft = CGRect(
                        x: drawnInWindow.origin.x,
                        y: windowFrame.height - drawnInWindow.maxY,
                        width: drawnInWindow.width,
                        height: drawnInWindow.height
                    )
                    let label = (control as? NSButton)?.title
                        ?? control.accessibilityLabel()
                        ?? control.identifier?.rawValue
                        ?? String(describing: type(of: control))

                    // 1. Center hit-test must land on the control (or its descendant).
                    let center = NSPoint(x: clipped.midX, y: clipped.midY)
                    let hitPoint = root.superview?.convert(center, from: nil) ?? center
                    let hit = root.hitTest(hitPoint)
                    let hitOK = hit.map { $0 === control || $0.isDescendant(of: control) } ?? false
                    if !hitOK {
                        violations.append(BugHitFrameViolation(
                            source: "viewTree",
                            label: label,
                            className: String(describing: type(of: control)),
                            zoom: Double(zoom),
                            backingScale: scale,
                            drawnFrameTopLeft: BugRect(drawnTopLeft),
                            hitFrameTopLeft: hit.map {
                                let hf = $0.convert($0.bounds, to: nil)
                                return BugRect(
                                    x: Double(hf.origin.x),
                                    y: Double(windowFrame.height - hf.maxY),
                                    width: Double(hf.width),
                                    height: Double(hf.height)
                                )
                            },
                            centerHitClassName: hit.map { String(describing: type(of: $0)) },
                            reason: "hitTest at drawn center missed control"
                        ))
                    }

                    // 2. Accessibility frame (when non-empty) must match drawn frame.
                    let axScreen = control.accessibilityFrame()
                    if axScreen.width > 0, axScreen.height > 0 {
                        let axTopLeft = BugCapture.screenRectToWindowTopLeft(axScreen, windowFrame: windowFrame)
                        let dx = abs(axTopLeft.x - Double(drawnTopLeft.origin.x))
                        let dy = abs(axTopLeft.y - Double(drawnTopLeft.origin.y))
                        let dw = abs(axTopLeft.width - Double(drawnTopLeft.width))
                        let dh = abs(axTopLeft.height - Double(drawnTopLeft.height))
                        if max(dx, dy, dw, dh) > Double(tolerance) {
                            violations.append(BugHitFrameViolation(
                                source: "accessibility",
                                label: label,
                                className: String(describing: type(of: control)),
                                zoom: Double(zoom),
                                backingScale: scale,
                                drawnFrameTopLeft: BugRect(drawnTopLeft),
                                hitFrameTopLeft: axTopLeft,
                                centerHitClassName: hit.map { String(describing: type(of: $0)) },
                                reason: String(
                                    format: "AX frame drifted by dx=%.1f dy=%.1f dw=%.1f dh=%.1f",
                                    dx, dy, dw, dh
                                )
                            ))
                        }
                    }
                }
            }

            for sub in view.subviews {
                walk(sub)
            }
        }

        walk(root)
        return violations
    }
}
#endif
