import ActivityKit
import Foundation
import os

/// A snapshot of running clocks. Using monotonic instants keeps repeated view evaluations equal.
struct PhoneLiveTiming: Equatable {
    struct Countdown: Equatable {
        let name: String
        let end: ContinuousClock.Instant
    }

    let countdown: Countdown?
    let stopwatchStart: ContinuousClock.Instant?
    let isForeground: Bool

    init(board: TimerBoard, stopwatch: Stopwatch, isForeground: Bool) {
        if let id = board.activePresetID, let preset = board.preset(id),
           case .running(let end) = board.status(of: id) {
            countdown = Countdown(name: preset.name, end: end)
        } else {
            countdown = nil
        }
        stopwatchStart = stopwatch.runningOrigin
        self.isForeground = isForeground
    }

    /// The system draws elapsed/remaining time from these dates while the app is suspended.
    func content(at now: ContinuousClock.Instant, wallTime: Date) -> ActivityContent<TimingActivityAttributes.ContentState>? {
        let stopwatchDate = stopwatchStart.map { wallTime.addingTimeInterval(Self.seconds(now.duration(to: $0))) }
        if let countdown, countdown.end > now {
            let end = wallTime.addingTimeInterval(Self.seconds(now.duration(to: countdown.end)))
            return ActivityContent(
                state: .countdown(name: countdown.name, interval: wallTime...end, stopwatchStart: stopwatchDate),
                staleDate: end
            )
        }
        return stopwatchDate.map { ActivityContent(state: .stopwatch(start: $0), staleDate: nil) }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}

/// Serializes ActivityKit requests so rapid user actions cannot leave duplicate activities.
@MainActor
final class PhoneLiveActivity {
    private var queue: Task<Void, Never>?
    private var pendingTiming: PhoneLiveTiming?
    private let logger = Logger(subsystem: "app.zerotap", category: "live-activity")

    func update(_ timing: PhoneLiveTiming) {
        pendingTiming = timing
        guard queue == nil else { return }
        queue = Task { [weak self] in
            guard let self else { return }
            while let next = self.pendingTiming {
                self.pendingTiming = nil
                await self.apply(next)
            }
            self.queue = nil
        }
    }

    private func apply(_ timing: PhoneLiveTiming) async {
        let activities = Activity<TimingActivityAttributes>.activities
        guard ActivityAuthorizationInfo().areActivitiesEnabled,
              let content = timing.content(at: .now, wallTime: .now) else {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }

        if let activity = activities.first {
            if activity.content.state != content.state {
                await activity.update(content)
            }
            for duplicate in activities.dropFirst() {
                await duplicate.end(nil, dismissalPolicy: .immediate)
            }
        } else if timing.isForeground {
            do {
                _ = try Activity.request(attributes: TimingActivityAttributes(), content: content, pushType: nil)
            } catch {
                logger.error("event=timing_activity_request_failed code=\((error as NSError).code, privacy: .public)")
            }
        }
    }
}
