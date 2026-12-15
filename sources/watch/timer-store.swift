import Foundation
import Observation
import os

/// Loads and saves reusable timer configurations on this device.
@MainActor
protocol TimerPresetStoring {
    func load() -> [TimerPreset]
    func save(_ presets: [TimerPreset])
    func loadSession() -> WatchTimingCheckpoint?
    func saveSession(_ checkpoint: WatchTimingCheckpoint, runningPreset: TimerPreset?)
}

/// One local snapshot updated by stopwatch and timer commands.
struct WatchTimingCheckpoint: Codable {
    let stopwatch: Stopwatch.Checkpoint
    let timers: TimerBoard.Checkpoint
}

/// Hands timer alerts to the system so they reach the wearer while ZeroTap is suspended.
@MainActor
protocol TimerAlertScheduling: AnyObject {
    /// True when the system accepted this exact alert, so it owns its delivery; false when
    /// notifications are not allowed, the alert was too close to schedule or adding it failed.
    func isScheduled(presetID: UUID, run: Int, kind: TimerAlertKind) -> Bool
    /// Keeps system alerts for the recovered run and restores any missing future alerts.
    func reconcile(board: TimerBoard)
    func replace(presetID: UUID, name: String, alerts: [ScheduledAlert])
    func cancel(presetID: UUID)
}

/// Plays in-app feedback (haptic and VoiceOver announcement) for a due alert.
@MainActor
protocol TimerAlertFeedback {
    func play(_ kind: TimerAlertKind, timerName: String, repeatWhileCurrent: @escaping @MainActor () -> Bool)
}

/// Owns the timer board on the main actor and turns its effects into platform calls.
///
/// A single supervised task sleeps until the board's next monotonic deadline, so expiry
/// never depends on display refreshes. Exactly one source delivers each alert: the
/// system notification when the system accepted that alert (presented in-app when ZeroTap
/// is active), otherwise the in-app feedback while ZeroTap is active. Alerts from a run
/// that was paused, reset or restarted are dropped.
@MainActor
@Observable
final class TimerStore {
    /// Late in-app alerts (after returning from the background) only update state.
    static let staleAlertTolerance: Duration = .seconds(2)

    private(set) var board: TimerBoard
    private(set) var stopwatch: Stopwatch

    @ObservationIgnored private let presetStore: any TimerPresetStoring
    @ObservationIgnored private let alertScheduler: any TimerAlertScheduling
    @ObservationIgnored private let feedback: any TimerAlertFeedback
    @ObservationIgnored private var dueTask: Task<Void, Never>?
    @ObservationIgnored private var isForeground = false
    /// Alerts already played in-app, so a late system notification cannot replay one.
    @ObservationIgnored private var playedAlerts: Set<String> = []
    @ObservationIgnored private let logger = Logger(subsystem: "app.zerotap", category: "timers")

    init(presetStore: any TimerPresetStoring, alertScheduler: any TimerAlertScheduling, feedback: any TimerAlertFeedback) {
        self.presetStore = presetStore
        self.alertScheduler = alertScheduler
        self.feedback = feedback
        let persisted = presetStore.loadSession()
        let now = ContinuousClock.now
        let wallTime = Date.now
        board = TimerBoard(presets: presetStore.load(), checkpoint: persisted?.timers, at: now, wallTime: wallTime)
        stopwatch = Stopwatch(checkpoint: persisted?.stopwatch, at: now, wallTime: wallTime)
        alertScheduler.reconcile(board: board)
        saveSession()
    }

    var presets: [TimerPreset] { board.presets }

    func toggleStopwatch() {
        stopwatch.toggle()
        saveSession()
    }

    func resetStopwatch() {
        stopwatch.reset()
        saveSession()
    }

    func toggle(_ id: UUID) {
        do {
            apply(try board.toggle(id, at: .now))
        } catch {
            logger.notice("event=timer_command_refused command=toggle error=\(String(describing: error), privacy: .public)")
        }
    }

    func reset(_ id: UUID) {
        apply(board.reset(id, at: .now))
    }

    func save(_ preset: TimerPreset) throws {
        try board.upsert(preset)
        presetStore.save(board.presets)
        saveSession()
    }

    func delete(_ id: UUID) {
        do {
            apply(try board.delete(id))
            presetStore.save(board.presets)
        } catch {
            logger.notice("event=timer_command_refused command=delete error=\(String(describing: error), privacy: .public)")
        }
    }

    /// Mirrors the scene phase; returning to the foreground reconciles timers that ended meanwhile.
    func setForeground(_ isActive: Bool) {
        isForeground = isActive
        if isActive {
            processDue()
            alertScheduler.reconcile(board: board)
        }
    }

    /// Called when the system presents one of our notifications while ZeroTap runs.
    /// - Returns: true when ZeroTap played the alert itself, so the banner can be suppressed.
    func presentSystemAlert(presetID: UUID, run: Int, kind: TimerAlertKind) -> Bool {
        processDue()
        // An alert already on its way when its run was reset or restarted is obsolete: hide it.
        guard board.isCurrent(presetID: presetID, run: run, kind: kind) else { return true }
        guard isForeground else { return false }
        playOnce(presetID: presetID, run: run, kind: kind)
        return true
    }

    private func playOnce(presetID: UUID, run: Int, kind: TimerAlertKind) {
        let key = "\(presetID.uuidString).\(run).\(kind == .expiry ? "expiry" : "advance")"
        guard playedAlerts.insert(key).inserted else { return }
        feedback.play(kind, timerName: board.preset(presetID)?.name ?? "") { [weak self] in
            guard let self, self.isForeground else { return false }
            return self.board.isCurrent(presetID: presetID, run: run, kind: kind)
        }
    }

    private func processDue() {
        apply(board.handleDue(at: .now))
    }

    private func apply(_ effects: [TimerEffect]) {
        if !effects.isEmpty { saveSession() }
        for effect in effects {
            switch effect {
            case .scheduleAlerts(let presetID, let alerts):
                alertScheduler.replace(presetID: presetID, name: board.preset(presetID)?.name ?? "", alerts: alerts)
            case .cancelAlerts(let presetID):
                alertScheduler.cancel(presetID: presetID)
            case .alertDue(let presetID, let run, let kind, let lateness):
                // When the system accepted this alert, its notification is the single source of feedback.
                if !alertScheduler.isScheduled(presetID: presetID, run: run, kind: kind),
                   isForeground, lateness <= Self.staleAlertTolerance {
                    playOnce(presetID: presetID, run: run, kind: kind)
                }
            }
        }
        scheduleDueCheck()
    }

    private func saveSession() {
        let now = ContinuousClock.now
        let wallTime = Date.now
        let checkpoint = WatchTimingCheckpoint(
            stopwatch: stopwatch.checkpoint(at: now, wallTime: wallTime),
            timers: board.checkpoint(at: now, wallTime: wallTime)
        )
        let preset = checkpoint.timers.active.flatMap { board.preset($0.presetID) }
        presetStore.saveSession(checkpoint, runningPreset: preset)
    }

    private func scheduleDueCheck() {
        dueTask?.cancel()
        guard let next = board.nextDueInstant else {
            dueTask = nil
            return
        }
        dueTask = Task { [weak self] in
            do {
                try await Task.sleep(until: next, clock: .continuous)
            } catch {
                return
            }
            self?.processDue()
        }
    }
}
