#if os(macOS)
import AppKit
import LosttyRemote
import SwiftUI

/// The new terminal's agent and job, in one card: four agents, then five
/// jobs. A choice turns green once its row is left; Start waits until the agent and the job are
/// both green. Number keys show only in the row that has the focus. While
/// its worktree is made, Start waits for it.
struct NewWindowAgentCard: View {
    @ObservedObject var prompt: NewWindowPrompt
    let ink: NewWindowPopupInk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let agentDetails = ["Claude Code", "OpenAI Codex", "Gemini CLI", "Plain shell"]
    private static let jobDetails = ["No job", "Build and edit", "Install queue", "System load", "Zone lead"]

    // Reserve the key's space even when it folds away.
    private static let jobWidths: [CGFloat] = NewWindowPrompt.cardJobs.map { job in
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        return max(88, ceil(((job ?? "None") as NSString).size(withAttributes: [.font: font]).width) + 55)
    }

    @State private var hoveredAgent: Int?
    @State private var hoveredJob: Int?

    private var making: Bool { prompt.stage == .working }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 12) {
                HStack(alignment: .center) {
                    Text("New Agent")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ink.text)
                    Spacer(minLength: 12)
                    place
                }
                Rectangle().fill(ink.edge).frame(height: 1)
            }
            section("Agent", Self.agentDetails[prompt.clickedAgent], row: .agent) {
                HStack(spacing: 8) {
                    ForEach(Array(NewWindowPrompt.choices.enumerated()), id: \.offset) { index, agent in
                        tile(agent, index)
                    }
                }
                .background {
                    GeometryReader { proxy in
                        let stride = (proxy.size.width + 8) / CGFloat(NewWindowPrompt.choices.count)
                        let index: (NSPoint) -> Int? = { point in
                            point.x.truncatingRemainder(dividingBy: stride) < stride - 8 ? Int(point.x / stride) : nil
                        }
                        OrcaBarClick(
                            action: {}, pointAction: { if let agent = index($0) { prompt.clickAgent(agent) } },
                            hoverAction: { hoveredAgent = $0.flatMap(index) })
                    }
                }
                // The tiles' own backgrounds, then the highlight over them, then their contents.
                .background {
                    ZStack {
                        HStack(spacing: 8) {
                            ForEach(NewWindowPrompt.choices.indices, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(ink.field)
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(ink.edge, lineWidth: 1))
                            }
                        }
                        hover(hoveredAgent, count: NewWindowPrompt.choices.count, gap: 8, radius: 8)
                        NewWindowSlider(
                            index: prompt.clickedAgent, count: NewWindowPrompt.choices.count, gap: 8, radius: 8,
                            fill: prompt.agentDone ? ink.greenFill : ink.lit,
                            edge: prompt.agentDone ? ink.green : ink.litEdge)
                    }
                }
            }
            section("Job", Self.jobDetails[prompt.cardJob], row: .job) {
                NewWindowJobCarousel(
                    selected: prompt.cardJob, hovered: $hoveredJob, widths: Self.jobWidths, gap: 2, inset: 3, onClick: prompt.clickJob
                ) {
                    HStack(spacing: 2) {
                        ForEach(Array(NewWindowPrompt.cardJobs.enumerated()), id: \.offset) { index, job in
                            jobButton(job ?? "None", index)
                        }
                    }
                    .background {
                        hover(hoveredJob, count: Self.jobWidths.count, gap: 2, radius: 7, widths: Self.jobWidths)
                        NewWindowSlider(
                            index: prompt.cardJob, count: NewWindowPrompt.cardJobs.count, gap: 2, radius: 7,
                            widths: Self.jobWidths, fill: prompt.jobDone ? ink.greenFill : ink.lit,
                            edge: prompt.jobDone ? ink.green : ink.litEdge)
                    }
                    .padding(3)
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ink.field))
            }
            Rectangle().fill(ink.edge).frame(height: 1)
            HStack(spacing: 0) {
                HStack(spacing: 10) {
                    hint(["←", "→"], "pick")
                    hint(["↑"], "back")
                    hint(["↩", "↓"], "next")
                }
                .fixedSize()
                Spacer(minLength: 0)
                NewWindowStartButton(
                    title: making ? "Start when ready" : "Start", ready: prompt.ready,
                    focused: prompt.row == .start, flashes: prompt.startFlashes, ink: ink,
                    action: prompt.startAgent)
            }
        }
        .animation(spring, value: prompt.clickedAgent)
        .animation(spring, value: prompt.cardJob)
        .animation(spring, value: prompt.agentDone)
        .animation(spring, value: prompt.jobDone)
        .animation(spring, value: prompt.row)
    }

    /// Where it starts: the repo and branch, or the worktree while it's made.
    @ViewBuilder private var place: some View {
        if making || prompt.readyRepo != nil {
            HStack(spacing: 6) {
                if making {
                    NewWindowWorktreeRing(ink: ink)
                    Text("Making worktree")
                } else {
                    NewWindowLocation(prompt: prompt, ink: ink)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(ink.label)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(ink.field))
            .overlay(Capsule().strokeBorder(ink.edge, lineWidth: 1))
            .transition(.opacity)
        }
    }

    private func section<Content: View>(
        _ title: String, _ detail: String, row: NewWindowPrompt.Row, @ViewBuilder content: () -> Content
    ) -> some View {
        let active = prompt.row == row
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle().fill(ink.text).frame(width: 5, height: 5).opacity(active ? 1 : 0).scaleEffect(active ? 1 : 0.5)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? ink.text : ink.label)
                Spacer()
                Text(detail).font(.system(size: 12)).foregroundStyle(ink.label).contentTransition(.opacity)
            }
            content()
        }
    }

    private func hover(_ index: Int?, count: Int, gap: CGFloat, radius: CGFloat, widths: [CGFloat]? = nil) -> some View {
        HStack(spacing: gap) {
            ForEach(0..<count, id: \.self) { item in
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(ink.hover)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(ink.hoverEdge, lineWidth: 1))
                    .frame(width: widths?[item])
                    .opacity(item == index ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: index)
            }
        }
    }

    private func tile(_ agent: TerminalAgent?, _ index: Int) -> some View {
        let chosen = prompt.clickedAgent == index
        let done = chosen && prompt.agentDone
        return NewWindowPressable(zoomClick: false, action: { prompt.clickAgent(index) }, label: { _ in
            VStack(spacing: 8) {
                Group {
                    if let agent {
                        NewWindowAgentMark(agent: agent)
                    } else {
                        PaneTaskIcon(kind: .shell)
                            .stroke(ink.text, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(width: 24, height: 24)
                .frame(height: 30)
                Text(NewWindowPrompt.name(agent))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ink.text)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 82)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    keycap("\(index + 1)", chosen: chosen, row: .agent)
                        .opacity(prompt.row == .agent && !prompt.agentDone ? 1 : 0)
                    NewWindowCheck(ink: ink)
                        .opacity(done ? 1 : 0)
                        .scaleEffect(done ? 1 : 0.6)
                }
                .padding(6)
            }
        })
        .accessibilityLabel(agent.map { "\($0.name), key \(index + 1)" } ?? "Shell, key \(index + 1)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func jobButton(_ job: String, _ index: Int) -> some View {
        let chosen = prompt.cardJob == index
        let done = chosen && prompt.jobDone
        // The keys fold away outside the focused row, and the names slide to
        // the middle; in the row, a green job's check takes its key's place.
        let keysShow = prompt.row == .job
        return NewWindowPressable(zoomClick: false, action: { prompt.clickJob(index) }, label: { _ in
            HStack(spacing: 5) {
                if keysShow && !done {
                    keycap("\(index)", chosen: chosen, row: .job)
                        .transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity))
                }
                if done {
                    NewWindowCheck(ink: ink, size: 14).transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                Text(job)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(chosen || hoveredJob == index ? ink.text : ink.jobText)
            }
            .frame(width: Self.jobWidths[index], height: 32)
        })
        .disabled(!NewWindowPrompt.takes(job, NewWindowPrompt.choices[prompt.clickedAgent]))
        .opacity(NewWindowPrompt.takes(job, NewWindowPrompt.choices[prompt.clickedAgent]) ? 1 : 0.4)
        .accessibilityLabel("\(job) job, key \(index)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func keycap(_ key: String, chosen: Bool, row: NewWindowPrompt.Row) -> some View {
        NewWindowKeycap(key: key, ink: ink, bright: chosen && prompt.row == row, small: true)
    }

    private func hint(_ keys: [String], _ label: String) -> some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { NewWindowKeycap(key: $0, ink: ink, bright: false, small: false) }
            Text(label).font(.system(size: 11)).foregroundStyle(ink.label)
        }
    }
}

/// A picked choice's mark: a green disc with a check.
private struct NewWindowCheck: View {
    let ink: NewWindowPopupInk

    var size: CGFloat = 15

    var body: some View {
        Circle().fill(ink.green)
            .frame(width: size, height: size)
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 3))
                    path.addLine(to: CGPoint(x: 2.5, y: 5.5))
                    path.addLine(to: CGPoint(x: 8, y: 0))
                }
                .stroke(ink.greenInk, lineWidth: 1.6)
                .frame(width: 8, height: 5.5)
            }
    }
}

private struct NewWindowWorktreeRing: View {
    let ink: NewWindowPopupInk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let turns = context.date.timeIntervalSinceReferenceDate / 0.75
            Circle()
                .strokeBorder(ink.label.opacity(0.28), lineWidth: 1.75)
                .overlay {
                    Circle().inset(by: 0.875)
                        .trim(from: 0, to: 0.25)
                        .stroke(reduceMotion ? ink.label : ink.text, lineWidth: 1.75)
                        .rotationEffect(.degrees((reduceMotion ? 0 : turns.truncatingRemainder(dividingBy: 1)) * 360 - 135))
                }
        }
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
    }
}

private struct NewWindowKeycap: View {
    let key: String
    let ink: NewWindowPopupInk
    let bright: Bool
    let small: Bool

    var body: some View {
        Text(key)
            .font(.system(size: small ? 10 : 10.5, design: .monospaced))
            .foregroundStyle(bright ? ink.text : ink.label)
            .padding(.horizontal, small ? 3 : 5)
            .frame(minWidth: small ? 16 : 19, minHeight: small ? 16 : 19)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ink.field.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(ink.text.opacity(bright ? 0.34 : 0.16), lineWidth: 1))
    }
}

/// A plain button that tells its look when it's hovered, dims a little
/// while pressed (it never moves), and shows the pointing hand.
private struct NewWindowPressable<Label: View>: View {
    var enabled = true
    var zoomClick = true
    let action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovered = false

    var body: some View {
        Button { if !OrcaBarClickView.pressing { action() } } label: { label(hovered && enabled).contentShape(Rectangle()) }
            .buttonStyle(NewWindowPressStyle())
            // Zoomed out, the card hands clicks to this view, not to SwiftUI (CardTerminalHost).
            .background {
                if zoomClick { OrcaBarClick(action: action) }
            }
            .onHover { hovered = $0 }
            .backport.pointerStyle(enabled ? .link : nil)
            .animation(.easeOut(duration: 0.14), value: hovered)
    }
}

private struct NewWindowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Start, with its Return key: dim until the agent and job are both
/// picked, edged green once they are; waits for the worktree while it's made.
private struct NewWindowStartButton: View {
    let title: String
    let ready: Bool
    /// Focused by the keys or a confirmed job: a green ring, and a flash
    /// each time `flashes` goes up.
    let focused: Bool
    let flashes: Int
    let ink: NewWindowPopupInk
    let action: () -> Void
    @State private var flash = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Ready, both green: white with black text, the one thing to press.
    private static let white = Color(red: 0.957, green: 0.945, blue: 0.969)
    private static let black = Color(red: 0.078, green: 0.071, blue: 0.090)

    private func fill(_ hovered: Bool) -> Color {
        if ready {
            return flash ? Color(red: 0.79, green: 0.95, blue: 0.87) : hovered ? .white : Self.white
        }
        return hovered ? ink.lit : ink.button
    }

    var body: some View {
        NewWindowPressable(enabled: ready, action: action) { hovered in
            HStack(spacing: 7) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                    .fixedSize()
                    .foregroundStyle(ready ? Self.black : ink.text)
                Text("↩")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(ready ? Self.black : ink.text)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 19, minHeight: 19)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(ready ? Self.black.opacity(0.08) : ink.field.opacity(0.55)))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(ready ? Self.black.opacity(0.25) : ink.text.opacity(0.34), lineWidth: 1))
            }
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill(hovered)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(ready ? (flash ? ink.green : .clear) : ink.edgeStrong, lineWidth: 1))
            .padding(2)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(ink.green.opacity(focused ? 0.55 : 0), lineWidth: 2))
            .padding(-2)
            .opacity(ready ? 1 : 0.4)
            .animation(.easeOut(duration: 0.14), value: ready)
        }
        .onChange(of: flashes) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.12)) { flash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.easeOut(duration: 0.36)) { flash = false }
            }
        }
        .accessibilityLabel(title)
        .accessibilityHint(ready ? "" : "Pick an agent and a job first")
    }
}

/// The jobs, in an offset-and-clip carousel: more than fit slide sideways
/// to keep the picked job in view with a peek beyond, and the edges fade
/// where more jobs wait. One `OrcaBarClick` over the visible track maps
/// zoomed-out clicks by coordinate so clicks work at any canvas zoom and
/// clipped-out jobs never catch them.
private struct NewWindowJobCarousel<Content: View>: View {
    let selected: Int
    @Binding var hovered: Int?
    let widths: [CGFloat]
    let gap: CGFloat
    let inset: CGFloat
    let onClick: (Int) -> Void
    @ViewBuilder let content: () -> Content
    @State private var trackWidth: CGFloat = 0
    @State private var scrollOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let peek: CGFloat = 28

    private var contentWidth: CGFloat {
        inset * 2 + widths.reduce(0, +) + CGFloat(max(widths.count - 1, 0)) * gap
    }

    private var maxScroll: CGFloat { max(0, contentWidth - trackWidth) }
    private var moreLeft: Bool { scrollOffset > 1 }
    private var moreRight: Bool { scrollOffset < maxScroll - 1 }

    var body: some View {
        content()
            .fixedSize(horizontal: true, vertical: false)
            .offset(x: -scrollOffset)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        trackWidth = proxy.size.width
                        scrollToSelected(animated: false)
                    }
                    .onChange(of: proxy.size.width) { _, width in
                        trackWidth = width
                        scrollToSelected(animated: false)
                    }
            })
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: moreLeft ? peek : 0)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: moreRight ? peek : 0)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: moreLeft)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: moreRight)
            }
            .background(OrcaBarClick(
                action: {}, pointAction: { if let index = item(at: $0) { onClick(index) } },
                scrollAction: scroll, hoverAction: { hovered = $0.flatMap(item) }))
            .onChange(of: selected) { _, _ in scrollToSelected(animated: true) }
    }

    private func scrollToSelected(animated: Bool) {
        guard trackWidth > 0, widths.indices.contains(selected) else { return }
        let left = inset + widths.prefix(selected).reduce(0, +) + CGFloat(selected) * gap
        let right = left + widths[selected]
        var target = scrollOffset
        if left - peek < target {
            target = left - peek
        } else if right + peek - trackWidth > target {
            target = right + peek - trackWidth
        }
        target = min(max(0, target), maxScroll)
        guard target != scrollOffset else { return }
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.25)) { scrollOffset = target }
        } else {
            scrollOffset = target
        }
    }

    private func scroll(_ delta: CGFloat) {
        scrollOffset = min(max(0, scrollOffset - delta), maxScroll)
    }

    private func item(at point: NSPoint) -> Int? {
        var x = point.x + scrollOffset - inset
        for (index, width) in widths.enumerated() {
            if x < 0 { return nil }
            if x <= width { return index }
            x -= width + gap
        }
        return nil
    }
}

/// A row's highlight: one shape that travels over the cards (Astra's
/// slide): a smooth curve, a little longer for longer jumps, and a slight
/// stretch on the way. Reduce Motion: it jumps.
private struct NewWindowSlider: View {
    let index: Int
    let count: Int
    let gap: CGFloat
    let radius: CGFloat
    var widths: [CGFloat]?
    let fill: Color
    let edge: Color
    @State private var shown: Int?
    @State private var stretch = 0
    @State private var travel = 0.22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let position = shown ?? index
            let width = widths?[position] ?? (proxy.size.width - gap * CGFloat(count - 1)) / CGFloat(count)
            let left = widths?.prefix(position).reduce(0, +) ?? CGFloat(position) * width
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(edge, lineWidth: 1))
                .frame(width: width)
                .keyframeAnimator(initialValue: CGFloat(1), trigger: stretch) { shape, scale in
                    shape.scaleEffect(x: scale, y: 1)
                } keyframes: { _ in
                    CubicKeyframe(1.055, duration: travel * 0.34)
                    CubicKeyframe(1, duration: travel * 0.66)
                }
                .offset(x: left + CGFloat(position) * gap)
        }
        .animation(.easeOut(duration: 0.16), value: fill)
        .animation(.easeOut(duration: 0.16), value: edge)
        .onAppear { shown = index }
        .onChange(of: index) { old, new in
            guard !reduceMotion else { shown = new; return }
            travel = 0.19 + 0.03 * Double(abs(new - (shown ?? old)))
            stretch += 1
            withAnimation(.timingCurve(0.25, 0.08, 0.18, 1, duration: travel)) { shown = new }
        }
    }
}

/// Shown after Start while the terminal opens (or its worktree finishes):
/// the picked agent's mark and title, its job on the left and project/worktree
/// on the right, a progress bar in the agent's color, turning dots with
/// "Opening terminal…", and Cancel.
struct NewWindowStartingCard: View {
    @ObservedObject var prompt: NewWindowPrompt
    let ink: NewWindowPopupInk
    @State private var filled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var agent: TerminalAgent? { NewWindowPrompt.choices[prompt.clickedAgent] }
    private var jobName: String { NewWindowPrompt.cardJobs[prompt.cardJob] ?? "None" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) {
                Group {
                    if let agent {
                        NewWindowAgentMark(agent: agent)
                    } else {
                        PaneTaskIcon(kind: .shell)
                            .stroke(ink.text, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(width: 24, height: 24)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ink.field))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ink.edge, lineWidth: 1))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Starting \(NewWindowPrompt.name(agent))")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(ink.text)
                    HStack(spacing: 8) {
                        Text(jobName)
                            .font(.system(size: 12))
                            .foregroundStyle(ink.label)
                        Spacer(minLength: 8)
                        NewWindowLocation(prompt: prompt, ink: ink).font(.system(size: 12))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Capsule()
                .fill(ink.field)
                .frame(height: 3)
                .overlay {
                    Capsule()
                        .fill(NewWindowAgentMark.color(for: agent, fallback: ink.text))
                        .scaleEffect(x: filled ? 1 : 0.08, y: 1, anchor: .leading)
                }
                .clipShape(Capsule())

            HStack {
                HStack(spacing: 7) {
                    if reduceMotion { Text("⠋") } else { WexFidget() }
                    Text("Opening terminal…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ink.label)
                }
                Spacer()
                NewWindowPressable(action: prompt.cancelStarting) { hovered in
                    Text("Cancel")
                        .font(.system(size: 11.5))
                        .foregroundStyle(hovered ? ink.text : ink.label)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(hovered ? ink.hover : .clear))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(hovered ? ink.edgeStrong : ink.edge, lineWidth: 1))
                }
                .accessibilityLabel("Cancel")
            }
        }
        .padding(.top, 2)
        .onAppear {
            if reduceMotion {
                filled = true
            } else {
                withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 1.1)) { filled = true }
            }
        }
    }
}

private struct NewWindowLocation: View {
    @ObservedObject var prompt: NewWindowPrompt
    let ink: NewWindowPopupInk

    private static let branchIcon = Path { path in
        for center in [CGPoint(x: 4.5, y: 3.5), CGPoint(x: 4.5, y: 12.5), CGPoint(x: 11.5, y: 5.5)] {
            path.addEllipse(in: CGRect(x: center.x - 1.6, y: center.y - 1.6, width: 3.2, height: 3.2))
        }
        path.move(to: CGPoint(x: 4.5, y: 5.1))
        path.addLine(to: CGPoint(x: 4.5, y: 10.9))
        path.move(to: CGPoint(x: 11.5, y: 7.1))
        path.addCurve(to: CGPoint(x: 5.9, y: 11.5), control1: CGPoint(x: 11.5, y: 9.7), control2: CGPoint(x: 9.1, y: 10.5))
    }.applying(CGAffineTransform(scaleX: 0.75, y: 0.75))

    var body: some View {
        let shown = prompt.readyRepo ?? prompt.repo
        if let shown {
            HStack(spacing: 9) {
                HStack(spacing: 4) {
                    Image(systemName: "folder.fill").font(.system(size: 9))
                    Text(shown.name)
                }
                .foregroundStyle(prompt.zoneTint.map { Color(nsColor: $0) } ?? ink.label)
                if let branch = prompt.readyRepo?.branch {
                    HStack(spacing: 4) {
                        Self.branchIcon.stroke(style: StrokeStyle(lineWidth: 0.975, lineCap: .round))
                            .frame(width: 12, height: 12)
                            .opacity(0.85)
                        Text(branch)
                    }
                }
            }
            .foregroundStyle(ink.label)
            .lineLimit(1)
        }
    }
}
#endif
