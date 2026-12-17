import Foundation
import os

/// A read-only timing snapshot for the watch app's WidgetKit extension.
struct CountdownWidgetState: Codable {
    enum StopwatchReadout: Codable, Equatable {
        case running(since: Date)
        case paused(seconds: Int)
    }

    static let group = "group.app.zerotap.ios"
    static let kind = "ZeroTapCountdown"
    static let url = URL(string: "zerotap-watch://timers")
    private static let key = "zerotap.widget-countdown.v1"
    /// How long the card shows a finished countdown, with its targeted reset, before handing
    /// over to the stopwatch or the idle state. A past deadline marks the countdown as finished.
    static let finishedDisplay: TimeInterval = 60
    private static let logger = Logger(subsystem: "app.zerotap", category: "widget-snapshot")

    let timerID: UUID?
    let name: String?
    let deadline: Date?
    let pausedSeconds: Int?
    let stopwatch: StopwatchReadout?

    /// Returns nil when nothing is stored or the snapshot is unreadable; only the latter is logged.
    static func load(from defaults: UserDefaults? = UserDefaults(suiteName: group)) -> Self? {
        guard let defaults else {
            logger.error("event=widget_snapshot_group_unavailable")
            return nil
        }
        // No snapshot yet: nothing runs, or the app has not saved since installation.
        guard let data = defaults.data(forKey: key) else { return nil }
        do {
            return try JSONDecoder().decode(Self.self, from: data)
        } catch {
            // The next save from the app replaces the unreadable snapshot.
            logger.error("event=widget_snapshot_decode_failed bytes=\(data.count, privacy: .public)")
            return nil
        }
    }

    /// Returns true only when the widget needs to reload its timeline.
    static func update(_ state: Self?, in defaults: UserDefaults) throws -> Bool {
        let previous = load(from: defaults)
        if let state {
            // Converting the monotonic deadline to wall time on each save introduces tiny rounding differences.
            if let previous, state.timerID == previous.timerID, state.name == previous.name,
               state.pausedSeconds == previous.pausedSeconds,
               state.matchesStopwatch(previous.stopwatch) {
                if state.deadline == previous.deadline { return false }
                if let deadline = state.deadline, let previousDeadline = previous.deadline,
                   abs(deadline.timeIntervalSince(previousDeadline)) < 0.1 {
                    return false
                }
            }
            defaults.set(try JSONEncoder().encode(state), forKey: key)
        } else {
            guard defaults.object(forKey: key) != nil else { return false }
            defaults.removeObject(forKey: key)
        }
        return true
    }

    /// End of the finished display for a running or finished countdown.
    var finishedUntil: Date? {
        pausedSeconds == nil ? deadline?.addingTimeInterval(Self.finishedDisplay) : nil
    }

    private func matchesStopwatch(_ previous: StopwatchReadout?) -> Bool {
        if case .running(let start) = stopwatch, case .running(let previousStart) = previous {
            return abs(start.timeIntervalSince(previousStart)) < 0.1
        }
        return stopwatch == previous
    }
}
