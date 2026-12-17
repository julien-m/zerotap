import ActivityKit
import Foundation
import os

/// The countdown shown by the Live Activity.
struct PhoneLiveCountdown: Equatable {
    enum Phase: Equatable {
        case running(until: ContinuousClock.Instant)
        case paused(seconds: Int)
    }

    let id: UUID
    let name: String
    let phase: Phase
}

/// A snapshot of running clocks. Using monotonic instants keeps repeated view evaluations equal.
struct PhoneLiveTiming: Equatable {
    typealias Countdown = PhoneLiveCountdown

    let countdown: Countdown?
    let finishedCountdown: TimerPreset?
    let stopwatchStart: ContinuousClock.Instant?
    let pausedStopwatchSeconds: Int?
    let isForeground: Bool

    init(board: TimerBoard, stopwatch: Stopwatch, isForeground: Bool) {
        if let id = board.activePresetID, let preset = board.preset(id) {
            switch board.status(of: id) {
            case .running(let end):
                countdown = Countdown(id: id, name: preset.name, phase: .running(until: end))
            case .paused(let remaining):
                let seconds = Int(ceil(Self.seconds(remaining)))
                countdown = Countdown(id: id, name: preset.name, phase: .paused(seconds: seconds))
            case .ready, .finished:
                countdown = nil
            }
        } else {
            countdown = nil
        }
        finishedCountdown = board.lastFinishedPreset
        stopwatchStart = stopwatch.runningOrigin
        if stopwatch.isPaused {
            pausedStopwatchSeconds = Int(stopwatch.elapsed().components.seconds)
        } else {
            pausedStopwatchSeconds = nil
        }
        self.isForeground = isForeground
    }

    /// The system draws elapsed/remaining time from these dates while the app is suspended.
    func content(at now: ContinuousClock.Instant, wallTime: Date,
                 displayedCountdownID: UUID?) -> ActivityContent<TimingActivityAttributes.ContentState>? {
        let stopwatchDate = stopwatchStart.map { wallTime.addingTimeInterval(Self.seconds(now.duration(to: $0))) }
        if let countdown {
            switch countdown.phase {
            case .running(let deadline) where deadline > now:
                let end = wallTime.addingTimeInterval(Self.seconds(now.duration(to: deadline)))
                return ActivityContent(
                    state: .controlledCountdown(id: countdown.id, name: countdown.name, interval: wallTime...end,
                                                stopwatchStart: stopwatchDate),
                    staleDate: end
                )
            case .paused(let seconds):
                return ActivityContent(
                    state: .pausedCountdown(id: countdown.id, name: countdown.name, seconds: seconds),
                    staleDate: nil
                )
            case .running:
                if countdown.id == displayedCountdownID {
                    return ActivityContent(state: .finishedCountdown(id: countdown.id, name: countdown.name),
                                           staleDate: nil)
                }
            }
        }
        if let finishedCountdown, finishedCountdown.id == displayedCountdownID {
            return ActivityContent(
                state: .finishedCountdown(id: finishedCountdown.id, name: finishedCountdown.name),
                staleDate: nil
            )
        }
        if let stopwatchDate { return ActivityContent(state: .stopwatch(start: stopwatchDate), staleDate: nil) }
        return pausedStopwatchSeconds.map { ActivityContent(state: .pausedStopwatch(seconds: $0), staleDate: nil) }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}

/// Serializes ActivityKit requests so rapid user actions cannot leave duplicate activities.
@MainActor
final class PhoneLiveActivity {
    static let shared = PhoneLiveActivity()

    private var queue: Task<Void, Never>?
    private var pendingTiming: PhoneLiveTiming?
    private let logger = Logger(subsystem: "app.zerotap", category: "live-activity")

    @discardableResult
    func update(_ timing: PhoneLiveTiming) -> Task<Void, Never> {
        pendingTiming = timing
        if let queue { return queue }
        let task = Task { [weak self] in
            guard let self else { return }
            while let next = self.pendingTiming {
                self.pendingTiming = nil
                await self.apply(next)
            }
            self.queue = nil
        }
        queue = task
        return task
    }

    private func apply(_ timing: PhoneLiveTiming) async {
        let activities = Activity<TimingActivityAttributes>.activities
        let activity = activities.first
        guard ActivityAuthorizationInfo().areActivitiesEnabled,
              let content = timing.content(at: .now, wallTime: .now,
                                           displayedCountdownID: activity?.content.state.countdownID) else {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }

        if let activity {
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
