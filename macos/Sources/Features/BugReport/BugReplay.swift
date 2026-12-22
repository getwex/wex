#if os(macOS)
import Foundation

/// One TestDoor command generated from a recorded UI bug snapshot.
struct BugReplayCommand: Codable, Equatable {
    var delaySeconds: TimeInterval
    var command: String
}

/// Converts a captured bug folder (`window-snapshot.json` + `recorder.json`)
/// into a `RestartHandoff` for the existing handoff loader and a sequence of
/// `TestDoor` commands for isolated replay.
enum BugReplay {
    /// Non-existent PID so `RestartHandoff.isFresh(now:isAlive:)` always sees
    /// the previous process as already exited.
    static let syntheticExitedPID: Int32 = 999_999

    /// Maximum wait between two consecutive replayed events.
    static let maxInterEventDelay: TimeInterval = 1.0

    /// Builds a fresh `RestartHandoff` carrying `snapshot` for the isolated
    /// test copy's existing handoff loader.
    static func makeRestartHandoff(
        from snapshot: WindowSnapshot,
        now: Date = Date()
    ) -> RestartHandoff {
        RestartHandoff(
            pid: syntheticExitedPID,
            at: now,
            claude: [:],
            stayAwakeOn: false,
            stayAwakeUntil: nil,
            hookAgents: [],
            keepWindows: nil,
            transcripts: nil,
            tasks: nil,
            windows: snapshot
        )
    }

    /// Writes `restart-<bundleID>.json` into `appSupportWexURL` from a captured
    /// `window-snapshot.json` file.
    @discardableResult
    static func writeHandoff(
        fromWindowSnapshotFile snapshotURL: URL,
        bundleID: String,
        appSupportWexURL: URL,
        now: Date = Date()
    ) throws -> URL {
        let data = try Data(contentsOf: snapshotURL)
        let snapshot = try JSONDecoder().decode(WindowSnapshot.self, from: data)
        let handoff = makeRestartHandoff(from: snapshot, now: now)
        let targetURL = RestartHandoff.url(bundleID: bundleID, in: appSupportWexURL)
        try handoff.save(to: targetURL)
        return targetURL
    }

    /// Translates recorded clicks and drags into ordered `TestDoor` commands.
    /// Clicks that were the mouse-down of a recorded drag are folded into the
    /// drag sequence (`down` / `drag` / `up`) so they are not replayed twice.
    static func doorCommands(from snapshot: BugRecordSnapshot) -> [BugReplayCommand] {
        // Identify drag start points/times so we don't duplicate their initial mouse-down as a click.
        var dragStarts: [(uptime: TimeInterval, x: Double, y: Double)] = []
        for entry in snapshot.entries {
            if case .drag(let drag) = entry.kind {
                let startTime = entry.uptime - drag.duration
                dragStarts.append((startTime, drag.startTopLeftPoint.x, drag.startTopLeftPoint.y))
            }
        }

        var commands: [BugReplayCommand] = []
        var lastUptime: TimeInterval?

        func delay(for uptime: TimeInterval) -> TimeInterval {
            defer { lastUptime = uptime }
            guard let prev = lastUptime else { return 0 }
            return min(max(0, uptime - prev), maxInterEventDelay)
        }

        for entry in snapshot.entries {
            switch entry.kind {
            case .click(let click) where click.phase == "down":
                let isDragStart = dragStarts.contains { start in
                    abs(start.uptime - entry.uptime) < 0.25
                        && hypot(start.x - click.windowTopLeftPoint.x, start.y - click.windowTopLeftPoint.y) < 3.0
                }
                if isDragStart { continue }
                let x = Int(click.windowTopLeftPoint.x.rounded())
                let y = Int(click.windowTopLeftPoint.y.rounded())
                let cmd = click.button == "right" ? "click \(x) \(y) right" : "appclick \(x) \(y)"
                commands.append(BugReplayCommand(delaySeconds: delay(for: entry.uptime), command: cmd))

            case .drag(let drag):
                let dt = delay(for: entry.uptime)
                let sx = Int(drag.startTopLeftPoint.x.rounded())
                let sy = Int(drag.startTopLeftPoint.y.rounded())
                commands.append(BugReplayCommand(delaySeconds: dt, command: "down \(sx) \(sy)"))
                let trail = drag.trailTopLeft.dropFirst()
                if trail.isEmpty {
                    let ex = Int(drag.endTopLeftPoint.x.rounded())
                    let ey = Int(drag.endTopLeftPoint.y.rounded())
                    commands.append(BugReplayCommand(delaySeconds: 0.03, command: "drag \(ex) \(ey)"))
                } else {
                    for pt in trail {
                        commands.append(BugReplayCommand(
                            delaySeconds: 0.02,
                            command: "drag \(Int(pt.x.rounded())) \(Int(pt.y.rounded()))"
                        ))
                    }
                }
                let ex = Int(drag.endTopLeftPoint.x.rounded())
                let ey = Int(drag.endTopLeftPoint.y.rounded())
                commands.append(BugReplayCommand(delaySeconds: 0.02, command: "up \(ex) \(ey)"))

            case .key(let key) where !key.isSecureInput && key.keyName != BugKeyName.typed:
                let dt = delay(for: entry.uptime)
                let spec = (key.modifiers + [key.keyName]).joined(separator: "+")
                commands.append(BugReplayCommand(delaySeconds: dt, command: "key \(spec)"))

            case .state(let state) where state.cause == .timer:
                // Preserve timer-driven wait window so Replay feeds the same timer spacing back in.
                let dt = delay(for: entry.uptime)
                if dt > 0 {
                    commands.append(BugReplayCommand(delaySeconds: dt, command: "wait \(Int((dt * 1000).rounded()))"))
                }

            default:
                break
            }
        }

        return commands
    }
}
#endif
