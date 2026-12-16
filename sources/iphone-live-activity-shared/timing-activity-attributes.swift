import ActivityKit
import Foundation

/// Dates are projected from the app's monotonic clock when its timing state changes.
struct TimingActivityAttributes: ActivityAttributes {
    enum ContentState: Codable, Hashable {
        case stopwatch(start: Date)
        case countdown(name: String, interval: ClosedRange<Date>, stopwatchStart: Date?)
        case controlledCountdown(id: UUID, name: String, interval: ClosedRange<Date>, stopwatchStart: Date?)
        case pausedCountdown(id: UUID, name: String, seconds: Int)
        case pausedStopwatch(seconds: Int)
    }
}
