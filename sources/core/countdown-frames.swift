import Foundation

/// Wall-clock frames for a countdown drawn by a timeline that watchOS may render ahead of the app,
/// such as the Always On display while ZeroTap is suspended.
enum CountdownFrames {
    /// Frames land just after each whole second, so rounding the remaining time up shows that second.
    static let boundaryLag: TimeInterval = 0.1
    /// Apple recommends per-second Always On updates only for the final minute of a countdown.
    static let perSecondWindow = 60

    /// Minute frames, then one frame per second in the last minute, ending exactly at the deadline.
    static func alwaysOnDates(from now: Date, to deadline: Date) -> [Date] {
        guard now < deadline else { return [now] }
        let remainingSeconds = Int(ceil(deadline.timeIntervalSince(now)))
        let minutes = stride(from: perSecondWindow * 2, to: remainingSeconds, by: perSecondWindow)
        let lastSeconds = 1 ..< max(1, min(perSecondWindow + 1, remainingSeconds))
        let boundaries = (Array(minutes) + Array(lastSeconds)).sorted(by: >).map {
            deadline.addingTimeInterval(boundaryLag - Double($0))
        }
        return [now] + boundaries.filter { $0 > now } + [deadline]
    }

    /// Monotonic instant shown by a frame. From the wall deadline on it is exactly the end, so the
    /// last frame reads as finished instead of a rounding remainder displayed as one second.
    static func instant(for date: Date, deadline: Date, endsAt: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let ahead = deadline.timeIntervalSince(date)
        guard ahead > 0 else { return endsAt }
        return endsAt.advanced(by: .seconds(-ahead))
    }
}
