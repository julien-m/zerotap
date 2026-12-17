import Foundation

/// Which alert of a running timer is due.
enum TimerAlertKind: Equatable, Sendable {
    /// The optional pre-alert, the given number of seconds before the end.
    case advance(seconds: Int)
    /// The countdown reached zero.
    case expiry
}

/// An alert the platform should deliver at a monotonic instant, even if the app is suspended.
struct ScheduledAlert: Equatable, Sendable {
    let presetID: UUID
    /// Identifies one countdown run, so an alert from an earlier run can be recognised as obsolete.
    let run: Int
    let kind: TimerAlertKind
    let fireAt: ContinuousClock.Instant
}

/// Side effects requested by the board; the app executes them through platform adapters.
enum TimerEffect: Equatable, Sendable {
    /// Replace any pending alerts of this timer with these.
    case scheduleAlerts(presetID: UUID, alerts: [ScheduledAlert])
    /// Remove pending and delivered alerts of this timer.
    case cancelAlerts(presetID: UUID)
    /// An alert became due while the app was running; `lateness` lets the caller drop stale ones.
    case alertDue(presetID: UUID, run: Int, kind: TimerAlertKind, lateness: Duration)
}

/// Commands refused by the board.
enum TimerBoardError: Error, Equatable, Sendable {
    case unknownPreset(UUID)
    /// The timer occupies the active slot and cannot be edited.
    case presetIsActive(UUID)
    /// Pause or resume was requested for a timer that is not in the matching phase.
    case invalidTransition(UUID)
}

/// What a timer currently shows.
enum TimerStatus: Equatable, Sendable {
    case ready
    case running(endsAt: ContinuousClock.Instant)
    case paused(remaining: Duration)
    case finished
}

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

/// Reusable countdowns sharing one active slot, independent from the stopwatch.
///
/// Timing comes from injected monotonic instants, never from display ticks. A running or
/// paused timer occupies the slot until it is cleared or replaced by another timer.
/// Commands return the effects needed to replace or cancel alerts as the countdown changes.
struct TimerBoard: Sendable {
    /// State of the one active slot plus run identifiers needed to reject obsolete alerts.
    struct Checkpoint: Codable {
        struct Active: Codable {
            enum Phase: Codable {
                case running(deadline: Date)
                case paused(remaining: Duration)
            }

            let presetID: UUID
            let run: Int
            let phase: Phase
            let advanceHandled: Bool
        }

        let active: Active?
        let finished: [UUID: Int]
        let lastRun: Int
    }

    private struct ActiveTimer: Sendable {
        enum Phase: Sendable {
            case running(endsAt: ContinuousClock.Instant)
            case paused(remaining: Duration)
        }

        let presetID: UUID
        var run: Int
        var phase: Phase
        /// True once the pre-alert fired, or once its moment passed while paused.
        var advanceHandled: Bool
    }

    private(set) var presets: [TimerPreset]
    private var active: ActiveTimer?
    /// Finished timers with the run that ended, until they are reset or restarted.
    private var finished: [UUID: Int] = [:]
    private var lastRun = 0

    init(presets: [TimerPreset] = []) {
        self.presets = presets
    }

    init(presets: [TimerPreset], checkpoint: Checkpoint?, at now: ContinuousClock.Instant, wallTime: Date) {
        self.init(presets: presets)
        guard let checkpoint, (0 ... Int.max / 2).contains(checkpoint.lastRun) else { return }
        lastRun = checkpoint.lastRun
        let presetIDs = Set(presets.map(\.id))
        finished = checkpoint.finished.filter { presetIDs.contains($0.key) && (1 ... max(1, lastRun)).contains($0.value) }
        guard let state = checkpoint.active, let preset = preset(state.presetID),
              state.run > 0, state.run <= lastRun else { return }
        let phase: ActiveTimer.Phase
        switch state.phase {
        case .running(let deadline):
            let seconds = deadline.timeIntervalSince(wallTime)
            guard seconds.isFinite else { return }
            if seconds <= 0 {
                finished[state.presetID] = state.run
                return
            }
            phase = .running(endsAt: now.advanced(by: min(.seconds(seconds), preset.duration)))
        case .paused(let remaining):
            guard remaining > .zero, remaining <= preset.duration else { return }
            phase = .paused(remaining: remaining)
        }
        finished[state.presetID] = nil
        active = ActiveTimer(presetID: state.presetID, run: state.run, phase: phase, advanceHandled: state.advanceHandled)
    }

    func checkpoint(at now: ContinuousClock.Instant, wallTime: Date) -> Checkpoint {
        let saved = active.map { active -> Checkpoint.Active in
            let phase: Checkpoint.Active.Phase
            switch active.phase {
            case .running(let endsAt):
                let remaining = now.duration(to: endsAt).components
                phase = .running(deadline: wallTime.addingTimeInterval(
                    Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
                ))
            case .paused(let remaining):
                phase = .paused(remaining: remaining)
            }
            return Checkpoint.Active(presetID: active.presetID, run: active.run, phase: phase,
                                     advanceHandled: active.advanceHandled)
        }
        return Checkpoint(active: saved, finished: finished, lastRun: lastRun)
    }

    var activePresetID: UUID? { active?.presetID }

    /// Once the slot is free, only the last run may be restarted from its card.
    var lastFinishedPreset: TimerPreset? {
        guard active == nil, let id = finished.first(where: { $0.value == lastRun })?.key else { return nil }
        return preset(id)
    }

    func preset(_ id: UUID) -> TimerPreset? {
        presets.first { $0.id == id }
    }

    /// With a display instant, reflect expiry even if the wake-up task has yet to run.
    func status(of id: UUID, at now: ContinuousClock.Instant? = nil) -> TimerStatus {
        if let active, active.presetID == id {
            switch active.phase {
            case .running(let endsAt):
                if let now, now >= endsAt { return .finished }
                return .running(endsAt: endsAt)
            case .paused(let remaining): return .paused(remaining: remaining)
            }
        }
        return finished[id] != nil ? .finished : .ready
    }

    func remaining(of id: UUID, at now: ContinuousClock.Instant) -> Duration {
        switch status(of: id, at: now) {
        case .ready, .finished: return preset(id)?.duration ?? .zero
        case .running(let endsAt): return now.duration(to: endsAt)
        case .paused(let remaining): return remaining
        }
    }

    /// Whether an alert from `run` still matches what the timer shows; reset, restart or pause
    /// make an alert already on its way obsolete.
    func isCurrent(presetID: UUID, run: Int, kind: TimerAlertKind) -> Bool {
        if let active, active.presetID == presetID, active.run == run {
            if case .running = active.phase { return true }
            return false
        }
        return kind == .expiry && finished[presetID] == run
    }

    /// The next instant at which `handleDue(at:)` has work, if a timer is running.
    var nextDueInstant: ContinuousClock.Instant? {
        guard let active, case .running(let endsAt) = active.phase else { return nil }
        if !active.advanceHandled, let advance = preset(active.presetID)?.advanceAlert {
            return endsAt.advanced(by: .zero - advance)
        }
        return endsAt
    }

    // MARK: Presets

    /// Adds a timer or replaces the stored configuration of an inactive one.
    mutating func upsert(_ preset: TimerPreset) throws {
        if active?.presetID == preset.id { throw TimerBoardError.presetIsActive(preset.id) }
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        finished[preset.id] = nil
    }

    mutating func delete(_ id: UUID) throws -> [TimerEffect] {
        guard preset(id) != nil else { throw TimerBoardError.unknownPreset(id) }
        let effects = stopAndClear(id)
        presets.removeAll { $0.id == id }
        return effects
    }

    // MARK: Countdown commands

    mutating func start(_ id: UUID, at now: ContinuousClock.Instant) throws -> [TimerEffect] {
        guard let preset = preset(id) else { throw TimerBoardError.unknownPreset(id) }
        // A previous timer that reached its end frees the slot now, without waiting for a tick.
        var effects = handleDue(at: now)
        if let active {
            if active.presetID == id { throw TimerBoardError.invalidTransition(id) }
            effects += stopAndClear(active.presetID)
        }
        effects.append(beginRun(for: preset, at: now))
        return effects
    }

    private mutating func beginRun(for preset: TimerPreset, at now: ContinuousClock.Instant) -> TimerEffect {
        finished[preset.id] = nil
        lastRun += 1
        active = ActiveTimer(
            presetID: preset.id,
            run: lastRun,
            phase: .running(endsAt: now.advanced(by: preset.duration)),
            advanceHandled: false
        )
        return .scheduleAlerts(presetID: preset.id, alerts: pendingAlerts())
    }

    /// Freezes the remaining time; the timer keeps the slot.
    mutating func pause(_ id: UUID, at now: ContinuousClock.Instant) throws -> [TimerEffect] {
        guard var current = active, current.presetID == id, case .running(let endsAt) = current.phase else {
            throw TimerBoardError.invalidTransition(id)
        }
        current.phase = .paused(remaining: max(now.duration(to: endsAt), .zero))
        active = current
        return [.cancelAlerts(presetID: id)]
    }

    /// Continues from the frozen remaining time; a pre-alert whose moment has passed is skipped.
    mutating func resume(_ id: UUID, at now: ContinuousClock.Instant) throws -> [TimerEffect] {
        guard var current = active, current.presetID == id, case .paused(let remaining) = current.phase else {
            throw TimerBoardError.invalidTransition(id)
        }
        if let advance = preset(id)?.advanceAlert, remaining <= advance {
            current.advanceHandled = true
        }
        // A new run number makes any alert still on its way from before the pause obsolete.
        lastRun += 1
        current.run = lastRun
        current.phase = .running(endsAt: now.advanced(by: remaining))
        active = current
        return [.scheduleAlerts(presetID: id, alerts: pendingAlerts())]
    }

    /// Start, pause or resume, matching the single play/pause control of a timer row.
    mutating func toggle(_ id: UUID, at now: ContinuousClock.Instant) throws -> [TimerEffect] {
        if status(of: id) == .ready || status(of: id) == .finished { return try start(id, at: now) }
        let due = handleDue(at: now)
        switch status(of: id) {
        case .ready, .finished: return due // This timer reached its end before the tap.
        case .running: return try due + pause(id, at: now)
        case .paused: return try due + resume(id, at: now)
        }
    }

    /// Restarts a running timer at full duration. Other states return to ready.
    mutating func reset(_ id: UUID, at now: ContinuousClock.Instant) -> [TimerEffect] {
        if case .running(let endsAt) = status(of: id), now < endsAt, let preset = preset(id) {
            return [beginRun(for: preset, at: now)]
        }
        return stopAndClear(id)
    }

    mutating func restartFromCard(_ id: UUID, at now: ContinuousClock.Instant) -> [TimerEffect] {
        guard activePresetID == id || lastFinishedPreset?.id == id, let preset = preset(id) else { return [] }
        return [beginRun(for: preset, at: now)]
    }

    /// Clears the countdown and its alerts without starting a new run.
    private mutating func stopAndClear(_ id: UUID) -> [TimerEffect] {
        // A finished timer may still have its delivered end notification on screen.
        if finished.removeValue(forKey: id) != nil { return [.cancelAlerts(presetID: id)] }
        guard active?.presetID == id else { return [] }
        active = nil
        return [.cancelAlerts(presetID: id)]
    }

    /// Emits each due alert once and finishes an expired timer. Safe to call repeatedly.
    mutating func handleDue(at now: ContinuousClock.Instant) -> [TimerEffect] {
        guard var current = active, case .running(let endsAt) = current.phase else { return [] }
        var effects: [TimerEffect] = []
        if !current.advanceHandled, let advance = preset(current.presetID)?.advanceAlert {
            let advanceAt = endsAt.advanced(by: .zero - advance)
            if now >= advanceAt {
                current.advanceHandled = true
                effects.append(.alertDue(
                    presetID: current.presetID,
                    run: current.run,
                    kind: .advance(seconds: Int(advance.components.seconds)),
                    lateness: advanceAt.duration(to: now)
                ))
            }
        }
        if now >= endsAt {
            effects.append(.alertDue(presetID: current.presetID, run: current.run, kind: .expiry, lateness: endsAt.duration(to: now)))
            finished[current.presetID] = current.run
            active = nil
        } else {
            active = current
        }
        return effects
    }

    func pendingAlerts() -> [ScheduledAlert] {
        guard let active, case .running(let endsAt) = active.phase else { return [] }
        var alerts: [ScheduledAlert] = []
        if !active.advanceHandled, let advance = preset(active.presetID)?.advanceAlert {
            alerts.append(ScheduledAlert(
                presetID: active.presetID,
                run: active.run,
                kind: .advance(seconds: Int(advance.components.seconds)),
                fireAt: endsAt.advanced(by: .zero - advance)
            ))
        }
        alerts.append(ScheduledAlert(presetID: active.presetID, run: active.run, kind: .expiry, fireAt: endsAt))
        return alerts
    }
}
