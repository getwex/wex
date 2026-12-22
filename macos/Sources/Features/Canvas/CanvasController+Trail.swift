#if os(macOS)
import AppKit

extension CanvasController {
    /// Pane `pane`'s agent messaged `target`: a notice when the message
    /// came into a zone from outside it, and the trail between their
    /// cards. No trail when it's off, the target isn't on this canvas, or
    /// both are in one card.
    func messageSent(from pane: UUID, to target: ClaudeRuntime.MessageTarget, arrives: Bool) {
        if arrives { noticeIfEntering(from: pane, to: target) }
        guard !UserDefaults.ghostty.bool(forKey: MessageTrail.offKey),
              let sender = cards.first(where: { $0.surfaceTree.contains { $0.id == pane } }),
              let from = model.card(sender.id)?.frame else { return }
        let receiver: CardController? = switch target {
        case .pane(let id): cards.first { $0.surfaceTree.contains { $0.id == id } }
        case .agent(let name): cards.first { $0.surfaceTree.contains { self.agentName(of: $0.id) == name } }
        }
        guard let receiver, receiver.id != sender.id, let to = model.card(receiver.id)?.frame else { return }
        let name: String = if case .agent(let name) = target { name } else { CanvasModel.noticeTitle(receiver.title) }
        surface.trailState.fire(MessageTrail.Flight(
            from: from, to: to, card: receiver.id, name: name, arrives: arrives,
            still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }

    /// The zone a message came into: the receiver's, when the sender is in
    /// another zone or in none.
    nonisolated static func zoneEntered(from sender: UUID?, to receiver: UUID?) -> UUID? {
        sender == receiver ? nil : receiver
    }

    /// Only tells: the message isn't held. A click goes to the receiver.
    private func noticeIfEntering(from pane: UUID, to target: ClaudeRuntime.MessageTarget) {
        let receiver = cards.lazy.flatMap(\.surfaceTree).first {
            switch target {
            case .pane(let id): $0.id == id
            case .agent(let name): self.agentName(of: $0.id) == name
            }
        }?.id
        guard let receiver,
              let zone = Self.zoneEntered(from: projectZone(ofPane: pane), to: projectZone(ofPane: receiver)),
              let zoneName = model.zone(zone)?.name,
              let sender = cards.first(where: { $0.surfaceTree.contains { $0.id == pane } }),
              let card = cards.first(where: { $0.surfaceTree.contains { $0.id == receiver } }) else { return }
        LosttyNotifications.shared.post(LosttyNotification(
            kind: .enteredZone(pane: receiver),
            style: .update,
            title: "Message into \(zoneName)",
            detail: "\(CanvasModel.noticeTitle(sender.title)) messaged "
                + "\(agentName(of: receiver) ?? CanvasModel.noticeTitle(card.title)), from outside the zone.",
            open: { [weak self, id = card.id] in self?.goTo(id) },
            zone: zone))
    }
}
#endif
