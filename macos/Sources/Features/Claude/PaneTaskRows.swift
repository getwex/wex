#if os(macOS)
import AppKit
import SwiftUI

/// The strip's rows (PaneTaskStrip), from plain values: a row a task, each
/// drawn like the pinned request (TurnPin): its band and the terminal's
/// font, in line with the terminal's text. Past `cap` they scroll, with half
/// a row showing that there are more.
struct PaneTaskRows: View {
    static let rowHeight: CGFloat = 26
    /// The terminal's own left margin, so the bands line up with its text.
    static var inset: CGFloat { LosttyWindowStyle.isMockup ? LosttyWindowStyle.mockupPaddingX : 6 }
    static let cap = 8
    static let peek: CGFloat = 14

    /// In the order shown (PaneTasks.ordered).
    let tasks: [PaneTask]
    let entries: [String: TaskFeedEntry]
    /// When each task's output last changed.
    let changed: [String: Date]
    let openID: String?
    let look: PaneTaskLook
    var open: (PaneTask) -> Void = { _ in }
    var dismiss: (PaneTask) -> Void = { _ in }

    /// The height `count` tasks take.
    static func height(rows count: Int) -> CGFloat {
        CGFloat(min(count, cap)) * rowHeight + (count > cap ? peek : 0)
    }

    var body: some View {
        if tasks.count > Self.cap {
            ScrollView(.vertical) { list(tasks) }.frame(height: Self.height(rows: tasks.count))
        } else {
            list(tasks)
        }
    }

    private func list(_ rows: [PaneTask]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { task in
                PaneTaskRow(
                    task: task, entry: entries[task.id], changed: changed[task.id], open: openID == task.id,
                    ruled: task.id != rows.last?.id, look: look, dismiss: { dismiss(task) })
                    .onTapGesture { if task.kind != .timer { open(task) } }
                    .accessibilityAction { if task.kind != .timer { open(task) } }
            }
        }
    }
}

/// The rows' colors, on a dark card or a light one.
struct PaneTaskLook {
    let text, meta, dim, line, rowLine, hover, open, track: Color
    let done, failed, quiet: Color
    let light: Bool

    init(light: Bool) {
        self.light = light
        func hex(_ value: UInt32) -> Color {
            Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
        if light {
            (text, meta, dim) = (hex(0x1F1B24), hex(0x625A69), hex(0x7A7282))
            (line, rowLine) = (.black.opacity(0.12), .black.opacity(0.06))
            (hover, open, track) = (.black.opacity(0.04), .black.opacity(0.08), .black.opacity(0.15))
            (done, failed, quiet) = (hex(0x1E7A48), hex(0xB3363F), hex(0x8A6100))
        } else {
            (text, meta, dim) = (hex(0xE8E2EE), hex(0xA39BA9), hex(0x857D8D))
            (line, rowLine) = (hex(0x2B2831), hex(0x1D1B22))
            (hover, open, track) = (hex(0x1C1A21), hex(0x24212A), hex(0x3A3640))
            (done, failed, quiet) = (hex(0x8FD9AD), hex(0xF2A3A8), hex(0xE6C784))
        }
    }
}

/// One task: its name at the left; at the right, a subagent's tokens where
/// the pin has its state, then how long it has run (a timer: how long until
/// it fires).
private struct PaneTaskRow: View {
    static let fade: TimeInterval = 0.4

    let task: PaneTask
    let entry: TaskFeedEntry?
    let changed: Date?
    let open: Bool
    /// A line under it: every row but the last.
    let ruled: Bool
    let look: PaneTaskLook
    let dismiss: () -> Void
    @State private var hovering = false
    @State private var hoveringX = false
    @State private var faded = false

    private var isOver: Bool { task.status == .done || task.status == .stopped }

    var body: some View {
        // Only the clock of one still going ticks.
        if task.status == .running {
            TimelineView(.periodic(from: .now, by: 1)) { row(now: $0.date) }
        } else {
            row(now: Date())
        }
    }

    private func row(now: Date) -> some View {
        let stuck = task.stuckFor(changed: changed, now: now)
        let ink = TurnPinInk(light: look.light)
        return HStack(spacing: 0) {
            Text(title).foregroundStyle(ink.text).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 16)
            if task.kind == .subagent, let tokens = entry?.tokens {
                Text(PaneTaskTime.tokens(tokens)).foregroundStyle(ink.grey).lineLimit(1)
            }
            trailing(now: now, stuck: stuck, ink: ink).lineLimit(1).padding(.leading, 12)
        }
        .font(Font(TurnPin.font()))
        // The name starts under the request's words, past the pin's "❯ ".
        .padding(.leading, ("❯ " as NSString).size(withAttributes: [.font: TurnPin.font()]).width)
        .padding(.trailing, 8)
        .frame(maxHeight: .infinity)
        .background(band(ink, stuck: stuck != nil))
        .overlay(alignment: .leading) { if open { ink.text.frame(width: 2) } }
        .padding(.vertical, 1)
        .padding(.horizontal, PaneTaskRows.inset)
        .frame(height: PaneTaskRows.rowHeight)
        .opacity(isOver ? (faded ? 0 : 0.6) : 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(help(now: now))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(task.kind == .timer ? [] : .isButton)
        // One that's over fades just before PaneTasks drops it.
        .task(id: task.status) {
            guard isOver else { return faded = false }
            try? await Task.sleep(for: PaneTasks.linger - .seconds(Self.fade))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: Self.fade)) { faded = true }
        }
    }

    /// The pin's band, a shade lighter open or under the pointer, amber
    /// tinted when it may be stuck.
    private func band(_ ink: TurnPinInk, stuck: Bool) -> some View {
        let lift = open ? 0.07 : hovering && task.kind != .timer ? 0.04 : 0
        return ink.band
            .overlay(look.text.opacity(lift))
            .overlay(look.quiet.opacity(stuck ? 0.08 : 0))
    }

    /// What Claude asked for.
    private var title: String { task.kind == .subagent ? entry?.caption ?? task.title : task.title }

    private func help(now: Date) -> String {
        guard task.kind == .timer else { return "\(title)\nShow its full output in the terminal's place" }
        guard let due = task.nextDue(now: now) else { return title }
        return "\(title)\nAt \(due.formatted(date: Calendar.current.isDateInToday(due) ? .omitted : .abbreviated, time: .shortened))"
    }

    @ViewBuilder private func trailing(now: Date, stuck: TimeInterval?, ink: TurnPinInk) -> some View {
        switch task.status {
        case .running where task.kind == .timer:
            Text(task.nextDue(now: now).map { PaneTaskTime.until($0.timeIntervalSince(now)) } ?? "").foregroundStyle(ink.grey)
        case .running:
            let time = PaneTaskTime.span(now.timeIntervalSince(task.started ?? now))
            Text(stuck.map { "\(PaneTaskTime.quiet($0)) · \(time)" } ?? time).foregroundStyle(stuck == nil ? ink.faint : ink.waiting)
        case .done, .stopped:
            Text(took).foregroundStyle(ink.faint)
        case .failed:
            HStack(spacing: 10) {
                Text("Failed").foregroundStyle(ink.failed)
                Text(took).foregroundStyle(ink.faint)
                Button(action: dismiss) {
                    Text("×").foregroundStyle(hoveringX ? ink.text : ink.grey)
                        .frame(height: PaneTaskRows.rowHeight)
                        .contentShape(Rectangle())
                }
                .onHover { hoveringX = $0 }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
        }
    }

    private var took: String {
        guard task.kind != .timer, let started = task.started, let ended = task.ended else { return "" }
        return PaneTaskTime.span(ended.timeIntervalSince(started))
    }
}

/// A task's kind, drawn in a 12 pt square: a prompt, a star, an eye, a clock,
/// or three agents joined up.
struct PaneTaskIcon: Shape {
    let kind: PaneTask.Kind

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func line(_ points: CGPoint...) { path.addLines(points) }
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
        switch kind {
        case .shell:
            line(point(2.5, 3.5), point(5.5, 6), point(2.5, 8.5))
            line(point(6.5, 9), point(10, 9))
        case .subagent:
            line(
                point(6, 1.5), point(7.2, 4.8), point(10.5, 6), point(7.2, 7.2),
                point(6, 10.5), point(4.8, 7.2), point(1.5, 6), point(4.8, 4.8))
            path.closeSubpath()
        case .watch:
            path.move(to: point(1, 6))
            path.addCurve(to: point(6, 2.8), control1: point(1, 6), control2: point(2.8, 2.8))
            path.addCurve(to: point(11, 6), control1: point(9.2, 2.8), control2: point(11, 6))
            path.addCurve(to: point(6, 9.2), control1: point(11, 6), control2: point(9.2, 9.2))
            path.addCurve(to: point(1, 6), control1: point(2.8, 9.2), control2: point(1, 6))
            circle(6, 6, 1.3)
        case .timer:
            circle(6, 6, 4.5)
            line(point(6, 3.5), point(6, 6), point(7.7, 7))
        case .team:
            circle(6, 2.7, 1.5)
            circle(2.7, 9, 1.5)
            circle(9.3, 9, 1.5)
            line(point(5.2, 4), point(3.5, 7.6))
            line(point(6.8, 4), point(8.5, 7.6))
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 12, y: rect.height / 12))
            .offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// How the rows word times.
enum PaneTaskTime {
    /// "31s", "4m 05s", "1h 02m", as the pin words a turn's time.
    static func span(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return total < 60 ? "\(total)s" : total < 3600
            ? String(format: "%dm %02ds", total / 60, total % 60) : String(format: "%dh %02dm", total / 3600, total / 60 % 60)
    }

    /// "830 tokens", "6.6k tokens", "128k tokens".
    static func tokens(_ count: Int) -> String {
        if count < 1000 { return "\(count) tokens" }
        if count < 100_000 { return String(format: "%.1fk tokens", Double(count) / 1000) }
        return "\(count / 1000)k tokens"
    }

    /// "quiet 6m", "quiet 2h".
    static func quiet(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        return minutes < 60 ? "quiet \(minutes)m" : "quiet \(minutes / 60)h"
    }

    /// "in 40s", "in 12m", "in 2h 5m", "in 3d".
    static func until(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        if total < 60 { return "in \(total)s" }
        let minutes = (total + 30) / 60
        if minutes < 60 { return "in \(minutes)m" }
        if minutes < 24 * 60 { return minutes % 60 == 0 ? "in \(minutes / 60)h" : "in \(minutes / 60)h \(minutes % 60)m" }
        return "in \(minutes / (24 * 60))d"
    }
}
#endif
