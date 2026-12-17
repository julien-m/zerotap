import Foundation
import Observation
import os

/// Loads and saves reusable timer configurations on this device.
@MainActor
protocol TimerPresetStoring {
    func load() -> [TimerPreset]
    func save(_ presets: [TimerPreset])
    func loadSession() -> TimingCheckpoint?
    /// `countdownPreset` is the active timer, or else the timer whose run just finished.
    func saveSession(_ checkpoint: TimingCheckpoint, countdownPreset: TimerPreset?)
}

/// One local snapshot updated by stopwatch and timer commands.
struct TimingCheckpoint: Codable {
    let stopwatch: Stopwatch.Checkpoint
    let timers: TimerBoard.Checkpoint
}

/// Hands timer alerts to the system so they reach the wearer while ZeroTap is suspended.
@MainActor
protocol TimerAlertScheduling: AnyObject {
    /// Keeps system alerts for the recovered run and restores any missing future alerts.
    func reconcile(board: TimerBoard)
    func replace(presetID: UUID, name: String, alerts: [ScheduledAlert])
    func cancel(presetID: UUID)
    func waitForPendingChanges() async
}

/// Plays in-app feedback (haptic and VoiceOver announcement) for a due alert.
@MainActor
protocol TimerAlertFeedback {
    func play(_ kind: TimerAlertKind, timerName: String, repeatWhileCurrent: @escaping @MainActor () -> Bool)
}

/// Owns the timer board on the main actor and turns its effects into platform calls.
///
/// A single supervised task sleeps until the board's next monotonic deadline, so expiry
/// never depends on display refreshes. ZeroTap presents feedback at that deadline while
/// active. Scheduled notifications cover the background, and late duplicates are hidden.
@MainActor
@Observable
final class TimerStore {
    /// Late in-app alerts (after returning from the background) only update state.
    static let staleAlertTolerance: Duration = .seconds(2)

    private(set) var board: TimerBoard
    private(set) var stopwatch: Stopwatch
    private(set) var visibleAlert: (presetID: UUID, kind: TimerAlertKind)?

    @ObservationIgnored private let presetStore: any TimerPresetStoring
    @ObservationIgnored private let alertScheduler: (any TimerAlertScheduling)?
    @ObservationIgnored private let feedback: any TimerAlertFeedback
    @ObservationIgnored private var dueTask: Task<Void, Never>?
    @ObservationIgnored private var alertDismissalTask: Task<Void, Never>?
    @ObservationIgnored private var isForeground = false
    /// Alerts already played in-app, so a late system notification cannot replay one.
    @ObservationIgnored private var playedAlerts: Set<String> = []
    @ObservationIgnored private let logger = Logger(subsystem: "app.zerotap", category: "timers")

    init(presetStore: any TimerPresetStoring, alertScheduler: (any TimerAlertScheduling)? = nil, feedback: any TimerAlertFeedback) {
        self.presetStore = presetStore
        self.alertScheduler = alertScheduler
        self.feedback = feedback
        let persisted = presetStore.loadSession()
        let now = ContinuousClock.now
        let wallTime = Date.now
        board = TimerBoard(presets: presetStore.load(), checkpoint: persisted?.timers, at: now, wallTime: wallTime)
        stopwatch = Stopwatch(checkpoint: persisted?.stopwatch, at: now, wallTime: wallTime)
        alertScheduler?.reconcile(board: board)
        saveSession()
    }

    var presets: [TimerPreset] { board.presets }

    func toggleStopwatch() {
        stopwatch.toggle()
        saveSession()
    }

    func resetStopwatch() {
        let now = ContinuousClock.now
        if !stopwatch.isRunning, stopwatch.elapsed(at: now) == .zero {
            stopwatch.toggle(at: now)
        } else {
            stopwatch.reset(at: now)
        }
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
        let now = ContinuousClock.now
        switch board.status(of: id, at: now) {
        case .ready, .finished:
            toggle(id)
        case .running, .paused:
            apply(board.reset(id, at: now))
        }
    }

    /// Applies a card command only to the timer represented by the card.
    func perform(_ command: TimingControl, forTimer id: UUID) {
        let now = ContinuousClock.now
        #if os(watchOS)
        // The watch card of a finished timer offers only reset, which starts that timer again.
        // It may still hold the expired run when the widget command arrives before the due check.
        if command == .reset, board.status(of: id, at: now) == .finished {
            apply(board.restartFromCard(id, at: now))
            return
        }
        #else
        if command == .reset {
            apply(board.restartFromCard(id, at: now))
            return
        }
        #endif
        guard board.activePresetID == id else { return }
        switch (command, board.status(of: id, at: now)) {
        case (.pause, .running), (.resume, .paused): toggle(id)
        case (.reset, .running), (.reset, .paused): reset(id)
        default: break
        }
    }

    func performStopwatch(_ command: TimingControl) {
        switch (command, stopwatch.isRunning) {
        case (.pause, true): toggleStopwatch()
        case (.resume, false) where stopwatch.isPaused: toggleStopwatch()
        case (.reset, _):
            guard stopwatch.isRunning || stopwatch.isPaused else { return }
            resetStopwatch()
        default: break
        }
    }

    func waitForScheduledAlerts() async {
        await alertScheduler?.waitForPendingChanges()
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
            alertScheduler?.reconcile(board: board)
        } else {
            dismissVisibleAlert()
        }
    }

    /// Called when the system presents one of our notifications while ZeroTap runs.
    /// - Returns: true if the app owns the alert or the notification is obsolete.
    func presentSystemAlert(presetID: UUID, run: Int, kind: TimerAlertKind) -> Bool {
        processDue()
        guard board.isCurrent(presetID: presetID, run: run, kind: kind) else { return true }
        return isForeground || playedAlerts.contains(alertKey(presetID: presetID, run: run, kind: kind))
    }

    private func playOnce(presetID: UUID, run: Int, kind: TimerAlertKind) {
        let key = alertKey(presetID: presetID, run: run, kind: kind)
        guard board.isCurrent(presetID: presetID, run: run, kind: kind) else { return }
        guard playedAlerts.insert(key).inserted else { return }
        showAlert(presetID: presetID, kind: kind)
        feedback.play(kind, timerName: board.preset(presetID)?.name ?? "") { [weak self] in
            guard let self, self.isForeground else { return false }
            return self.board.isCurrent(presetID: presetID, run: run, kind: kind)
        }
    }

    private func alertKey(presetID: UUID, run: Int, kind: TimerAlertKind) -> String {
        "\(presetID.uuidString).\(run).\(kind == .expiry ? "expiry" : "advance")"
    }

    private func showAlert(presetID: UUID, kind: TimerAlertKind) {
        alertDismissalTask?.cancel()
        visibleAlert = (presetID, kind)
        // The design gives the completion confirmation longer than the in-run highlight.
        let duration: Duration = kind == .expiry ? .seconds(3) : .milliseconds(1_500)
        alertDismissalTask = Task { [weak self] in
            do {
                try await Task.sleep(for: duration)
                self?.visibleAlert = nil
            } catch {
                // Replacing an alert cancels the previous dismissal.
            }
        }
    }

    private func dismissVisibleAlert() {
        alertDismissalTask?.cancel()
        alertDismissalTask = nil
        visibleAlert = nil
    }

    private func processDue() {
        apply(board.handleDue(at: .now))
    }

    private func apply(_ effects: [TimerEffect]) {
        if !effects.isEmpty { saveSession() }
        for effect in effects {
            switch effect {
            case .scheduleAlerts(let presetID, let alerts):
                if visibleAlert?.presetID == presetID { dismissVisibleAlert() }
                alertScheduler?.replace(presetID: presetID, name: board.preset(presetID)?.name ?? "", alerts: alerts)
            case .cancelAlerts(let presetID):
                if visibleAlert?.presetID == presetID { dismissVisibleAlert() }
                alertScheduler?.cancel(presetID: presetID)
            case .alertDue(let presetID, let run, let kind, let lateness):
                if isForeground, lateness <= Self.staleAlertTolerance {
                    playOnce(presetID: presetID, run: run, kind: kind)
                }
            }
        }
        scheduleDueCheck()
    }

    private func saveSession() {
        let now = ContinuousClock.now
        let wallTime = Date.now
        let checkpoint = TimingCheckpoint(
            stopwatch: stopwatch.checkpoint(at: now, wallTime: wallTime),
            timers: board.checkpoint(at: now, wallTime: wallTime)
        )
        let preset = checkpoint.timers.active.flatMap { board.preset($0.presetID) } ?? board.lastFinishedPreset
        presetStore.saveSession(checkpoint, countdownPreset: preset)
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
