#if os(macOS)
import AppKit
import SwiftUI

/// A Monitor card's top: its "Monitor" tab, and a tab for each meter tapped.
struct OrcaMonitorView: View {
    @ObservedObject var model: OrcaMonitorModel
    @ObservedObject var place: OrcaMonitorPlace
    @State private var opened: [OrcaMonitorTab] = []
    @State private var tab: OrcaMonitorTab = .now
    @State private var fix: OrcaMonitorFix?

    var body: some View {
        VStack(spacing: 0) {
            tabs
            Rectangle().fill(WexTheme.rowRule).frame(height: 1)
            if !place.folded { page }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(WexTheme.terminalBackground)
    }

    private var page: some View {
        ScrollView {
            Group {
                if let reading = model.reading {
                    switch tab {
                    case .now: OrcaMonitorNow(model: model, reading: reading, open: open, fix: { startFix(reading) })
                    case .fix: if let fix { OrcaMonitorFixPage(fix: fix) }
                    default: OrcaMonitorDetail(model: model, reading: reading, tab: tab) { startFix(reading, only: $0) }
                    }
                } else {
                    Text("Reading the Mac…").font(.system(size: 12)).foregroundStyle(WexTheme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                }
            }
            .padding(10)
        }
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            OrcaMonitorTabButton(title: OrcaMonitorTab.now.title, on: tab == .now, close: nil) { show(.now) }
            ForEach(opened, id: \.self) { item in
                OrcaMonitorTabButton(title: item.title, on: tab == item, close: { close(item) }, pick: { show(item) })
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
            Spacer(minLength: 8)
            if place.folded, let reading = model.reading {
                let answer = OrcaMonitorAnswer.of(reading, names: model.name(of:))
                HStack(spacing: 6) {
                    Circle().fill(answer.level.color).frame(width: 6, height: 6)
                    Text(answer.headline).font(.system(size: 11.5)).foregroundStyle(WexTheme.textSecondary).lineLimit(1)
                }
                .transition(.opacity)
            }
            Button {
                place.folded.toggle()
            } label: {
                Image(systemName: place.folded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(WexTheme.textSecondary)
                    .frame(width: 22, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill(WexTheme.surfaceRaised.opacity(0.6)))
            }
            .buttonStyle(OrcaMonitorPressStyle())
            .help(place.folded ? "Show the monitor" : "Fold the monitor away")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: opened)
    }

    /// A tab tapped while folded unfolds the monitor too.
    private func show(_ item: OrcaMonitorTab) {
        tab = item
        if place.folded { place.folded = false }
    }

    private func open(_ item: OrcaMonitorTab) {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        if !opened.contains(item) { opened.append(item) }
        tab = item
    }

    /// A fresh Fix each time: it frees what's safe at once, then lists the rest.
    private func startFix(_ reading: OrcaMonitorReading, only area: OrcaMonitorFix.Area? = nil) {
        if fix == nil || !opened.contains(.fix) || area.map({ fix?.areas != [$0] }) == true {
            fix = OrcaMonitorFix(reading: reading, only: area)
        }
        open(.fix)
    }

    private func close(_ item: OrcaMonitorTab) {
        if item == .fix { fix = nil }
        opened.removeAll { $0 == item }
        if tab == item { tab = .now }
    }
}

enum OrcaMonitorTab: Hashable {
    case now, memory, processor, graphics, heat, disk, fix

    var title: String {
        switch self {
        case .now: "Monitor"
        case .memory: "Memory"
        case .processor: "Processor"
        case .graphics: "Graphics"
        case .heat: "Heat"
        case .disk: "Disk"
        case .fix: "Fix"
        }
    }
}

// MARK: - Parts

private struct OrcaMonitorTabButton: View {
    let title: String
    let on: Bool
    let close: (() -> Void)?
    let pick: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? WexTheme.textPrimary : WexTheme.textSecondary)
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 14, height: 14)
                }
                .buttonStyle(OrcaMonitorPressStyle())
                .foregroundStyle(WexTheme.textSecondary)
                .help("Close")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? WexTheme.rowSelected : hovered ? WexTheme.rowHover : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            pick()
        }
        .backport.pointerStyle(.link)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .animation(.easeOut(duration: 0.12), value: on)
    }
}

/// Hover brightens, press shrinks a little, with a tap felt.
struct OrcaMonitorPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Pressable(configuration: configuration) }

    private struct Pressable: View {
        let configuration: Configuration
        @State private var hovered = false

        var body: some View {
            configuration.label
                .brightness(hovered ? 0.15 : 0)
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .onHover { hovered = $0 }
                .backport.pointerStyle(.link)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovered)
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed { NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now) }
                }
        }
    }
}

/// A small button with a frame: "Show side menu".
struct OrcaMonitorButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(WexTheme.textPrimary)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(WexTheme.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(WexTheme.hairline))
        }
        .buttonStyle(OrcaMonitorPressStyle())
    }
}

struct OrcaMonitorBox<Content: View>: View {
    let title: String
    var trailing: AnyView?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(WexTheme.textPrimary)
                if let trailing { trailing }
                Spacer(minLength: 0)
            }
            content
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(WexTheme.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(WexTheme.rowRule))
    }
}

/// Memory, Processor, …: a choice of what a graph shows.
struct OrcaMonitorSwitch<Value: Hashable>: View {
    let choices: [(Value, String)]
    @Binding var value: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.0) { choice in
                Button { value = choice.0 } label: {
                    Text(choice.1).font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(value == choice.0 ? WexTheme.textPrimary : WexTheme.textSecondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(value == choice.0 ? WexTheme.rowSelected : .clear))
                }
                .buttonStyle(OrcaMonitorPressStyle())
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).stroke(WexTheme.rowRule))
        .animation(.easeOut(duration: 0.15), value: value)
    }
}

enum OrcaMonitorLevel {
    case good, busy, bad

    var color: Color {
        switch self {
        case .good: WexTheme.success
        case .busy: WexTheme.warning
        case .bad: WexTheme.danger
        }
    }
}

struct OrcaMonitorMeter: View {
    let title: String
    let level: OrcaMonitorLevel
    let word: String
    let value: String
    let unit: String
    let fill: Double
    let note: String
    let open: (() -> Void)?
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(title + (open == nil ? "" : " ›")).font(.system(size: 11)).foregroundStyle(WexTheme.textSecondary)
                Spacer(minLength: 2)
                Text(word).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(level.color)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(level.color.opacity(0.14)))
            }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 18, weight: .semibold, design: .monospaced)).foregroundStyle(WexTheme.textPrimary)
                Text(unit).font(.system(size: 11, design: .monospaced)).foregroundStyle(WexTheme.textSecondary)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(level.color).frame(width: geo.size.width * min(max(fill, 0), 1))
                }
            }
            .frame(height: 5)
            Text(note).font(.system(size: 10.5)).foregroundStyle(WexTheme.textSecondary).lineLimit(2)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(hovered ? WexTheme.rowHover : WexTheme.surface.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(WexTheme.rowRule))
        .contentShape(Rectangle())
        .onHover { hovered = open != nil && $0 }
        .onTapGesture { open?() }
        .backport.pointerStyle(open == nil ? nil : .link)
        .scaleEffect(hovered ? 1.01 : 1)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

enum OrcaMonitorFormat {
    static let gb = 1_073_741_824.0

    static func gigabytes(_ bytes: UInt64) -> String { gigabytes(Double(bytes) / gb) }

    static func gigabytes(_ value: Double) -> String {
        value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))" }

    static func rate(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 10 ? String(format: "%.0f MB/s", mb) : String(format: "%.1f MB/s", mb)
    }

    static func size(_ bytes: UInt64) -> String {
        let value = Double(bytes) / gb
        return value >= 1 ? gigabytes(value) + " GB" : String(format: "%.0f MB", Double(bytes) / 1_048_576)
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    static func thermal(_ state: Int) -> (word: String, level: OrcaMonitorLevel) {
        switch state {
        case 0: ("Normal", .good)
        case 1: ("Warm", .busy)
        case 2: ("Slowing", .bad)
        default: ("Critical", .bad)
        }
    }
}
#endif
