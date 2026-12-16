import Foundation

/// A monotonic stopwatch: display refreshes never advance its state.
struct Stopwatch {
    /// Local snapshot used to reconstruct a monotonic stopwatch after the app relaunches.
    struct Checkpoint: Codable {
        let elapsed: Duration
        let runningAsOf: Date?
    }

    private var startedAt: ContinuousClock.Instant?
    private var accumulated: Duration = .zero

    init() {}

    init(checkpoint: Checkpoint?, at instant: ContinuousClock.Instant, wallTime: Date) {
        guard let checkpoint, checkpoint.elapsed >= .zero else { return }
        accumulated = checkpoint.elapsed
        if let savedAt = checkpoint.runningAsOf {
            accumulated += .seconds(max(wallTime.timeIntervalSince(savedAt), 0))
            startedAt = instant
        }
    }

    func checkpoint(at instant: ContinuousClock.Instant, wallTime: Date) -> Checkpoint {
        Checkpoint(elapsed: elapsed(at: instant), runningAsOf: isRunning ? wallTime : nil)
    }

    var isRunning: Bool { startedAt != nil }
    var isPaused: Bool { !isRunning && accumulated > .zero }

    /// The monotonic origin including any time accumulated before a pause and resume.
    var runningOrigin: ContinuousClock.Instant? {
        startedAt?.advanced(by: .zero - accumulated)
    }

    func elapsed(at instant: ContinuousClock.Instant = .now) -> Duration {
        accumulated + (startedAt.map { $0.duration(to: instant) } ?? .zero)
    }

    mutating func toggle(at instant: ContinuousClock.Instant = .now) {
        if isRunning {
            accumulated = elapsed(at: instant)
            startedAt = nil
        } else {
            startedAt = instant
        }
    }

    /// Reset preserves the running or stopped state.
    mutating func reset(at instant: ContinuousClock.Instant = .now) {
        accumulated = .zero
        if isRunning { startedAt = instant }
    }

    static func display(_ duration: Duration) -> String {
        let components = max(duration, .zero).components
        let hours = components.seconds / 3_600
        let minutes = (components.seconds / 60) % 60
        let seconds = components.seconds % 60
        let milliseconds = components.attoseconds / 1_000_000_000_000_000
        let short = String(format: "%02lld:%02lld.%03lld", minutes, seconds, milliseconds)
        return hours > 0 ? String(format: "%02lld:", hours) + short : short
    }

    /// Stable main digits ("mm:ss", or "h:mm:ss" after an hour) and a secondary two-digit
    /// hundredths fraction, for layouts that de-emphasize the fraction.
    static func displayParts(_ duration: Duration) -> (main: String, fraction: String) {
        let components = max(duration, .zero).components
        let hours = components.seconds / 3_600
        let minutes = (components.seconds / 60) % 60
        let seconds = components.seconds % 60
        let hundredths = components.attoseconds / 10_000_000_000_000_000
        let short = String(format: "%02lld:%02lld", minutes, seconds)
        let main = hours > 0 ? String(format: "%lld:", hours) + short : short
        return (main, String(format: "%02lld", hundredths))
    }
}
