import SwiftUI

/// A zone's page (› on its header): back, its name, branch and folder, its brief, its sub-zones,
/// terminals and tickets, and "New agent in …" (the artifact's `renderPage`).
struct WexZonePage: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot
    let zone: WexSnapshot.Zone

    private static let ticketOrder: [CanvasTicket.State] = [.blocked, .review, .working, .queued]

    var body: some View {
        let parent = snapshot.zone(zone.parent)
        let subs = snapshot.subZones(of: zone.id)
        let panes = snapshot.panes(in: zone.id)
        let tickets = snapshot.tickets.filter { $0.zone == zone.id && $0.state != .done }
            .sorted { Self.rank($0.state) < Self.rank($1.state) }
        let manager = (parent ?? zone).manager
        VStack(alignment: .leading, spacing: 0) {
            WexBackButton(title: parent?.name ?? "Back") { list.back() }
            HStack(spacing: 9) {
                WexZoneSquare(color: snapshot.color(of: zone), sub: zone.parent != nil, size: 12)
                // A long name wraps. CSS's 1.35 line is 22.95; SwiftUI sets 17pt bold 20 tall,
                // so the rest goes between the lines and half above and below.
                Text(zone.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(WexTheme.textPrimary)
                    .lineSpacing(2.95)
                    .padding(.vertical, 1.475)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(EdgeInsets(top: 4, leading: 14, bottom: 2, trailing: 14))
            if let folder = list.folder(of: zone.id) {
                // The branch comes from git after the page opens: its line keeps its room till then.
                meta(list.branch(of: zone.id).map { "⎇ \($0)" } ?? "")
                meta(folder)
            }
            // The brief's box shows even with no brief: just its padding and border, as an empty div.
            Group {
                if zone.brief.isEmpty {
                    Color.clear.frame(height: 0)
                } else {
                    Text(zone.brief)
                        .font(.system(size: 12.5))
                        .foregroundStyle(WexListColors.brief)
                        .lineSpacing(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The artifact's 1.35 line height leaves 2pt more under the last line.
            .padding(.top, 9)
            .padding(.bottom, zone.brief.isEmpty ? 9 : 10.95)
            .padding(.horizontal, 11)
            .background(RoundedRectangle(cornerRadius: 8, style: .circular).fill(WexTheme.background))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
            .padding(EdgeInsets(top: 8, leading: 14, bottom: 2, trailing: 14))
            if !subs.isEmpty {
                section("Sub-zones", "\(subs.count)")
                WexRowRun(list: list, keys: subs.map { "z" + $0.id.uuidString }) { index, rule in
                    WexZoneRow(list: list, snapshot: snapshot, zone: subs[index], rule: rule)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 1)
            }
            section("Terminals", "\(panes.count)")
            if panes.isEmpty {
                meta("No terminals here yet.")
            } else {
                WexRowRun(list: list, keys: panes.map(WexPaneRow.key)) { index, rule in
                    let pane = panes[index]
                    WexPaneRow(list: list, snapshot: snapshot, pane: pane, rule: rule,
                               trailing: pane.id == manager ? .manager : .age)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 1)
            }
            section("Tickets", "\(zone.prefix) · \(tickets.count) open")
            WexRowRun(list: list, keys: tickets.map { "t" + $0.key }) { index, rule in
                WexTicketRow(list: list, snapshot: snapshot, ticket: tickets[index], rule: rule)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, tickets.isEmpty ? 0 : 1)
            WexNewAgentButton(name: zone.name, open: list.recipesOpen) { list.recipesOpen.toggle() }
                .anchorPreference(key: WexNewAgentAnchor.self, value: .bounds) { $0 }
                // 12 under the heading; under a ticket its 1pt margin and the 12 collapse to 12.
                .padding(EdgeInsets(top: tickets.isEmpty ? 12 : 11, leading: 14, bottom: 0, trailing: 14))
        }
        .overlayPreferenceValue(WexNewAgentAnchor.self) { anchor in
            if list.recipesOpen, let anchor {
                GeometryReader { geometry in
                    let rect = geometry[anchor]
                    // A press anywhere off the menu closes it and still lands (the canvas
                    // content's mouse-down watch); on the button it opens again, as the artifact's.
                    ZStack(alignment: .topLeading) {
                        WexRecipeMenu { recipe in
                            list.recipesOpen = false
                            list.newAgent(recipe, in: zone.id)
                        }
                        // As wide as its longest line, at least 190, at most the button (CSS's
                        // shrink-to-fit with min-width and max-width).
                        .frame(minWidth: min(190, rect.width), maxWidth: rect.width, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { list.recipesRect = $0 }
                        .frame(height: max(0, rect.minY - 6), alignment: .bottom)
                        .offset(x: rect.minX)
                    }
                }
            }
        }
    }

    private static func rank(_ state: CanvasTicket.State) -> Int {
        ticketOrder.firstIndex(of: state) ?? ticketOrder.count
    }

    private func meta(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(WexTheme.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .offset(y: -0.5)
            .frame(maxWidth: .infinity, minHeight: 16.2, alignment: .leading)
            .padding(.vertical, 2)
            .padding(.horizontal, 14)
    }

    private func section(_ title: String, _ count: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(count)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(WexTheme.textSecondary)
        .lineLimit(1)
        .frame(height: 19)
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 5, trailing: 14))
    }
}

/// "‹ Back" (or the parent zone's name): secondary text, lit under the pointer.
private struct WexBackButton: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("‹ \(title)")
                .font(.system(size: 13))
                .offset(y: WexListType.rowNudge)
                .foregroundStyle(hovering ? WexTheme.textPrimary : WexTheme.textSecondary)
                .frame(height: 17.55)
                .padding(.vertical, 4)
                .padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 6, style: .circular).fill(hovering ? WexTheme.surfaceRaised : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .modifier(WexKeyFocus(radius: 6, action: action))
        .onHover { hovering = $0 }
        .accessibilityLabel("Back to \(title)")
    }
}

/// A sub-zone on its parent's page: indented, its square, name, how many wait, › on hover.
private struct WexZoneRow: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot
    let zone: WexSnapshot.Zone
    let rule: Bool
    @State private var moreFocused = false

    var body: some View {
        let key = "z" + zone.id.uuidString
        let waiting = snapshot.deep(zone.id).flatMap { snapshot.panes(in: $0) }.filter { $0.status == .waiting }.count
        HStack(spacing: 8) {
            WexZoneSquare(color: snapshot.color(of: zone), sub: zone.parent != nil, size: 9)
            Text(zone.name)
                .font(.system(size: 13))
                .foregroundStyle(WexTheme.textPrimary)
                .lineLimit(1)
                .offset(y: WexListType.rowNudge)
                .frame(maxWidth: .infinity, alignment: .leading)
            if waiting > 0 {
                Text("\(waiting)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Color(losttyHex: 0x1A1300))
                    .padding(.horizontal, 6)
                    .frame(height: 15)
                    .background(Capsule(style: .circular).fill(WexTheme.warning))
                    .help("\(waiting) waiting on you")
            }
            WexMoreButton(name: zone.name, focused: $moreFocused) { list.open(zone: zone.id) }
                .opacity(list.hovered == key || moreFocused ? 1 : 0.001)
                .padding(.leading, -2)
                .padding(.trailing, -4)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { list.open(zone: zone.id) })
        .modifier(WexRowChrome(list: list, key: key, rule: rule, leading: zone.parent != nil ? 24 : 8,
                               height: 32, label: zone.name) {
            list.activate(zone: zone.id)
        })
    }
}

/// A ticket on its zone's page: key, title, state. One being worked on pans to its terminal.
private struct WexTicketRow: View {
    @ObservedObject var list: WexListModel
    let snapshot: WexSnapshot
    let ticket: WexSnapshot.Ticket
    let rule: Bool

    var body: some View {
        HStack(spacing: 8) {
            WexPill(text: ticket.key)
            Text(ticket.title)
                .font(.system(size: 13))
                .foregroundStyle(WexTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .offset(y: WexListType.rowNudge)
                .frame(maxWidth: .infinity, alignment: .leading)
            WexPill(text: ticket.state.rawValue, color: color, border: border)
        }
        .modifier(WexRowChrome(list: list, key: "t" + ticket.key, rule: rule, label: "\(ticket.key) \(ticket.title)") {
            if let pane = ticket.pane, snapshot.panes.contains(where: { $0.id == pane }) {
                list.activate(pane: pane)
            } else {
                list.toast("\(ticket.key) opens in the tickets panel")
            }
        })
    }

    private var color: Color {
        switch ticket.state {
        case .working: WexTheme.success
        case .review: WexTheme.zone(.blue)
        case .blocked: WexTheme.danger
        default: WexTheme.textSecondary
        }
    }

    private var border: Color {
        switch ticket.state {
        case .working: WexTheme.success.opacity(0.4)
        case .review: WexTheme.zone(.blue).opacity(0.4)
        case .blocked: WexTheme.danger.opacity(0.45)
        default: WexTheme.hairline
        }
    }
}

/// "＋ New agent in <zone>": a dashed box, the accent under the pointer and while its menu is open.
private struct WexNewAgentButton: View {
    let name: String
    let open: Bool
    let action: () -> Void
    @State private var hovering = false
    @State private var keyboard = false

    var body: some View {
        // Lit under the pointer, with its menu open, and with the keyboard on it.
        let lit = hovering || open || keyboard
        Button(action: action) {
            HStack(spacing: 8) {
                Text("＋").font(.system(size: 16)).foregroundStyle(WexTheme.accent)
                Text("New agent in \(name)")
                    .font(.system(size: 13))
                    .foregroundStyle(lit ? WexTheme.accent : WexTheme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            // The page lays the 21.6pt line out 39pt tall, border included.
            .frame(height: 21)
            .padding(.vertical, 9)
            .padding(.horizontal, 13)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .circular)
                    // The page's 1pt dashed border: 3pt dashes, 2pt gaps.
                    .strokeBorder(lit ? WexTheme.accent : WexListColors.dashed,
                                  style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .modifier(WexKeyFocus(lit: $keyboard, action: action))
        .onHover { hovering = $0 }
        .accessibilityLabel("New agent in \(name)")
    }
}

/// The agents "New agent in …" can start, the app's recipes, over the button.
private struct WexRecipeMenu: View {
    let choose: (AgentRecipe) -> Void
    private let recipes = AgentRecipe.all()

    /// The built-in agents' one-line descriptions.
    private static let blurbs = [
        "coordinator": "Plans, hands out tickets, takes the manager seat",
        "worker": "Builds one ticket",
        "verifier": "Runs the app and checks the work",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(recipes) { recipe in
                WexRecipeItem(name: recipe.name, blurb: Self.blurbs[recipe.id]) { choose(recipe) }
            }
        }
        // CSS's 4px padding sits inside its 1px border.
        .padding(5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .circular).fill(WexTheme.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .circular).strokeBorder(WexTheme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 15, y: 12)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct WexRecipeItem: View {
    let name: String
    let blurb: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                // Lines as tall as the artifact's (1.35 of the size).
                Text(name).font(.system(size: 13)).foregroundStyle(WexTheme.textPrimary).frame(height: 17.55)
                if let blurb {
                    Text(blurb)
                        .font(.system(size: 11))
                        .foregroundStyle(hovering ? .white : WexTheme.textSecondary)
                        // CSS's 1.35 line height (14.85pt): SwiftUI lays an 11pt line out about
                        // 14.2pt tall, so a little spacing between lines and around them
                        // (measured against the artifact at 2x).
                        .lineSpacing(0.7)
                        .padding(.vertical, 0.3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 7)
            .padding(.horizontal, 9)
            .background(RoundedRectangle(cornerRadius: 6, style: .circular).fill(hovering ? WexTheme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .backport.pointerStyle(.link)
        .onHover { hovering = $0 }
        .accessibilityLabel(name)
    }
}

/// Where "New agent in …" is, for its menu.
private struct WexNewAgentAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
