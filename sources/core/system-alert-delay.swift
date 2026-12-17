import Foundation

/// How long the system waits before presenting an alert handed to it now.
///
/// The alert keeps its original instant: the wait is measured from the moment ZeroTap hands
/// the alert over, which may come after a late notification authorization. An alert whose
/// moment has already passed is never presented after the fact.
enum SystemAlertDelay {
    /// Apple's time-interval trigger requires a strictly positive interval.
    static let minimum: Duration = .milliseconds(1)

    /// The wait before `fireAt`, or nil when that moment is not in the future.
    static func delay(until fireAt: ContinuousClock.Instant, at now: ContinuousClock.Instant) -> Duration? {
        let remaining = now.duration(to: fireAt)
        guard remaining > .zero else { return nil }
        return max(remaining, minimum)
    }
}
