import Foundation
import Testing
@testable import ZeroTapCore

private func timer(seconds: Int, advance: Int?) throws -> TimerPreset {
    try TimerPreset(name: "Minuteur", durationSeconds: seconds, advanceAlertSeconds: advance)
}

/// Alerts the system would accept now, as (kind, wait) pairs in board order.
private func delays(_ alerts: [ScheduledAlert], at now: ContinuousClock.Instant) -> [String] {
    alerts.compactMap { alert in
        SystemAlertDelay.delay(until: alert.fireAt, at: now).map { "\(alert.kind):\($0)" }
    }
}

private func describe(_ kind: TimerAlertKind, _ delay: Duration) -> String { "\(kind):\(delay)" }

@Test func authorizationAfterThePreAlertSchedulesOnlyTheEnd() throws {
    let preset = try timer(seconds: 15, advance: 10)
    let start = ContinuousClock.now
    var board = TimerBoard(presets: [preset])
    _ = try board.start(preset.id, at: start)
    let alerts = board.pendingAlerts()

    // The permission answer arrives one second after the pre-alert moment.
    let granted = start.advanced(by: .seconds(6))
    #expect(delays(alerts, at: granted) == [describe(.expiry, .seconds(9))])
    #expect(alerts.map(\.fireAt) == [start.advanced(by: .seconds(5)), start.advanced(by: .seconds(15))])
}

@Test func authorizationJustBeforeThePreAlertSchedulesBoth() throws {
    let preset = try timer(seconds: 15, advance: 10)
    let start = ContinuousClock.now
    var board = TimerBoard(presets: [preset])
    _ = try board.start(preset.id, at: start)

    // The permission answer arrives 200 ms before the pre-alert moment.
    let granted = start.advanced(by: .milliseconds(4_800))
    #expect(delays(board.pendingAlerts(), at: granted) == [
        describe(.advance(seconds: 10), .milliseconds(200)), describe(.expiry, .milliseconds(10_200))
    ])
}

@Test func authorizationAfterTheEndSchedulesNothing() throws {
    let preset = try timer(seconds: 15, advance: 10)
    let start = ContinuousClock.now
    var board = TimerBoard(presets: [preset])
    _ = try board.start(preset.id, at: start)
    #expect(delays(board.pendingAlerts(), at: start.advanced(by: .seconds(15))).isEmpty)
}

@Test func resumeJustBeforeTheEndStillSchedulesTheEnd() throws {
    let preset = try timer(seconds: 15, advance: 10)
    let start = ContinuousClock.now
    var board = TimerBoard(presets: [preset])
    _ = try board.start(preset.id, at: start)
    _ = try board.pause(preset.id, at: start.advanced(by: .milliseconds(14_700)))
    let resumed = start.advanced(by: .seconds(40))
    let effects = try board.resume(preset.id, at: resumed)

    guard case .scheduleAlerts(_, let alerts) = effects.first else {
        Issue.record("resume must hand its alerts to the system")
        return
    }
    #expect(alerts.map(\.kind) == [.expiry])
    #expect(delays(alerts, at: resumed) == [describe(.expiry, .milliseconds(300))])
}

@Test func systemDelayIsStrictlyPositive() {
    let now = ContinuousClock.now
    #expect(SystemAlertDelay.delay(until: now.advanced(by: .nanoseconds(1)), at: now) == SystemAlertDelay.minimum)
    #expect(SystemAlertDelay.delay(until: now, at: now) == nil)
    #expect(SystemAlertDelay.delay(until: now.advanced(by: .seconds(-1)), at: now) == nil)
}

@Test func playedAlertsStayBoundedAcrossManyResets() throws {
    let preset = try timer(seconds: 15, advance: 10)
    let other = try timer(seconds: 30, advance: nil)
    var board = TimerBoard(presets: [preset, other])
    var ledger = PlayedAlertLedger()
    var now = ContinuousClock.now
    _ = try board.start(preset.id, at: now)
    var oldRuns: [Int] = []
    for _ in 0 ..< 1_000 {
        let run = try #require(board.pendingAlerts().first?.run)
        oldRuns.append(run)
        let first = ledger.record(presetID: preset.id, run: run, kind: .advance(seconds: 10), on: board)
        let repeated = ledger.record(presetID: preset.id, run: run, kind: .advance(seconds: 10), on: board)
        #expect(first && !repeated)
        now = now.advanced(by: .milliseconds(10))
        _ = board.reset(preset.id, at: now)
        ledger.prune(keepingCurrentOn: board)
        #expect(ledger.count <= 2)
    }
    // A late callback from an earlier run is obsolete for the board, so it stays hidden without a ledger entry.
    for run in oldRuns.suffix(3) {
        #expect(!board.isCurrent(presetID: preset.id, run: run, kind: .advance(seconds: 10)))
        #expect(!ledger.contains(presetID: preset.id, run: run, kind: .advance(seconds: 10)))
    }
}

@Test func playedEndStaysRecordedWhileItsNotificationCanArrive() throws {
    let preset = try timer(seconds: 15, advance: 10)
    let start = ContinuousClock.now
    var board = TimerBoard(presets: [preset])
    var ledger = PlayedAlertLedger()
    _ = try board.start(preset.id, at: start)
    let run = try #require(board.pendingAlerts().first?.run)
    let end = start.advanced(by: .seconds(15))
    _ = board.handleDue(at: end)
    let recorded = ledger.record(presetID: preset.id, run: run, kind: .expiry, on: board)
    #expect(recorded)

    ledger.prune(keepingCurrentOn: board)
    #expect(ledger.contains(presetID: preset.id, run: run, kind: .expiry))

    // The next run's end has not been presented in the app, so its notification is still shown.
    _ = board.restartFromCard(preset.id, at: end)
    ledger.prune(keepingCurrentOn: board)
    let nextRun = try #require(board.pendingAlerts().first?.run)
    #expect(ledger.count == 0)
    #expect(!ledger.contains(presetID: preset.id, run: nextRun, kind: .expiry))
}

/// Mirrors the scheduler: replace takes a ticket when called, then waits for the permission answer
/// before handing alerts over, and submits only while its ticket is current.
@Test func lateAuthorizationDoesNotSubmitAlertsOfAResetRun() throws {
    let preset = try timer(seconds: 15, advance: 10)
    let start = ContinuousClock.now
    var board = TimerBoard(presets: [preset])
    var submissions = AlertSubmissionSlot()
    _ = try board.start(preset.id, at: start)
    _ = try board.pause(preset.id, at: start.advanced(by: .milliseconds(14_700)))
    let resumedAt = start.advanced(by: .seconds(20))
    guard case .scheduleAlerts(_, let oldAlerts) = try board.resume(preset.id, at: resumedAt).first else {
        Issue.record("resume must hand its alerts to the system")
        return
    }
    let oldTicket = submissions.replace(presetID: preset.id)

    // Reset 100 ms later, while the permission prompt is still open for the resumed run.
    let resetAt = resumedAt.advanced(by: .milliseconds(100))
    guard case .scheduleAlerts(_, let newAlerts) = board.reset(preset.id, at: resetAt).first else {
        Issue.record("reset of a running timer must start a new run")
        return
    }
    let newTicket = submissions.replace(presetID: preset.id)

    // The answer arrives after the reset, while the old run still has 190 ms left.
    let granted = resetAt.advanced(by: .milliseconds(10))
    #expect(!submissions.allowsSubmission(oldTicket))
    #expect(delays(oldAlerts, at: granted) == [describe(.expiry, .milliseconds(190))])
    #expect(submissions.allowsSubmission(newTicket))
    #expect(delays(newAlerts, at: granted) == [
        describe(.advance(seconds: 10), .milliseconds(4_990)), describe(.expiry, .milliseconds(14_990))
    ])
    #expect(newAlerts.allSatisfy { board.isCurrent(presetID: preset.id, run: $0.run, kind: $0.kind) })
    #expect(!oldAlerts.contains { board.isCurrent(presetID: preset.id, run: $0.run, kind: $0.kind) })

    // A reconciliation of the same running timer keeps the replace's ticket instead of superseding it.
    #expect(submissions.reconcile(activePresetID: board.activePresetID) == newTicket)
    #expect(submissions.allowsSubmission(newTicket))
}

@Test func cancelledWhileWaitingDropsTheSubmission() throws {
    let preset = try timer(seconds: 15, advance: nil)
    var board = TimerBoard(presets: [preset])
    var submissions = AlertSubmissionSlot()
    let start = ContinuousClock.now
    _ = try board.start(preset.id, at: start)
    let ticket = submissions.replace(presetID: preset.id)
    #expect(try board.pause(preset.id, at: start.advanced(by: .seconds(1))) == [.cancelAlerts(presetID: preset.id)])
    submissions.cancel(presetID: preset.id)
    #expect(!submissions.allowsSubmission(ticket))
}

@Test func deletingAFinishedTimerKeepsTheRunningTimersAlerts() throws {
    let running = try timer(seconds: 60, advance: 10)
    let finishedTimer = try timer(seconds: 15, advance: nil)
    let start = ContinuousClock.now
    var board = TimerBoard(presets: [running, finishedTimer])
    var submissions = AlertSubmissionSlot()
    _ = try board.start(finishedTimer.id, at: start)
    _ = board.handleDue(at: start.advanced(by: .seconds(15)))
    _ = try board.start(running.id, at: start.advanced(by: .seconds(20)))
    let ticket = submissions.replace(presetID: running.id)

    // Deleting the finished timer cancels its delivered alert only.
    #expect(try board.delete(finishedTimer.id) == [.cancelAlerts(presetID: finishedTimer.id)])
    submissions.cancel(presetID: finishedTimer.id)
    #expect(submissions.allowsSubmission(ticket))
    #expect(board.activePresetID == running.id)
}

@Test func reconciliationOfARestoredRunCanBeCancelled() throws {
    let preset = try timer(seconds: 90, advance: 10)
    let start = ContinuousClock.now
    let wallStart = Date(timeIntervalSinceReferenceDate: 1_000)
    var before = TimerBoard(presets: [preset])
    _ = try before.start(preset.id, at: start)
    let saved = before.checkpoint(at: start, wallTime: wallStart)
    let reopened = start.advanced(by: .seconds(5))
    var restored = TimerBoard(presets: [preset], checkpoint: saved, at: reopened,
                              wallTime: wallStart.addingTimeInterval(5))
    var submissions = AlertSubmissionSlot()

    // A fresh process has no ticket yet: reconciliation seeds the slot for the restored run.
    let ticket = submissions.reconcile(activePresetID: restored.activePresetID)
    #expect(submissions.allowsSubmission(ticket))
    #expect(submissions.reconcile(activePresetID: restored.activePresetID) == ticket)

    _ = restored.reset(preset.id, at: reopened.advanced(by: .seconds(100)))
    submissions.cancel(presetID: preset.id)
    #expect(!submissions.allowsSubmission(ticket))
    #expect(submissions.reconcile(activePresetID: nil) == nil)
}
