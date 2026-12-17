import Foundation
import Testing
@testable import ZeroTapCore

private extension TimerPreset {
    static func stub(name: String = "Minuteur", seconds: Int = 90, advance: Int? = nil) throws -> TimerPreset {
        try TimerPreset(name: name, durationSeconds: seconds, advanceAlertSeconds: advance)
    }
}

private func board(_ presets: TimerPreset...) -> TimerBoard { TimerBoard(presets: presets) }

@Test func finishedCardRestartsItsTimerAndCannotReplaceANewerOne() throws {
    let timer = try TimerPreset.stub(seconds: 15, advance: 10)
    let other = try TimerPreset.stub()
    let start = ContinuousClock.now
    var timers = board(timer, other)
    _ = try timers.start(timer.id, at: start)
    let end = start.advanced(by: timer.duration)
    _ = timers.handleDue(at: end)

    #expect(timers.lastFinishedPreset?.id == timer.id)
    _ = timers.restartFromCard(timer.id, at: end)
    let repeatedReset = end.advanced(by: .seconds(2))
    _ = timers.restartFromCard(timer.id, at: repeatedReset)
    #expect(timers.remaining(of: timer.id, at: repeatedReset) == timer.duration)
    #expect(timers.pendingAlerts().map(\.kind) == [.advance(seconds: 10), .expiry])

    _ = try timers.start(other.id, at: repeatedReset)
    #expect(timers.restartFromCard(timer.id, at: repeatedReset).isEmpty)
    #expect(timers.activePresetID == other.id)
}

@Test func activeCountdownSurvivesProcessRelaunch() throws {
    let start = ContinuousClock.now
    let wallStart = Date(timeIntervalSinceReferenceDate: 1_000)
    let timer = try TimerPreset.stub(advance: 10), other = try TimerPreset.stub()
    var before = board(timer, other)
    _ = try before.start(timer.id, at: start)
    let data = try JSONEncoder().encode(before.checkpoint(at: start, wallTime: wallStart))
    let saved = try JSONDecoder().decode(TimerBoard.Checkpoint.self, from: data)

    let reopened = start.advanced(by: .seconds(25))
    var recovered = TimerBoard(presets: [timer, other], checkpoint: saved,
                               at: reopened, wallTime: wallStart.addingTimeInterval(25))
    #expect(recovered.remaining(of: timer.id, at: reopened) == .seconds(65))
    #expect(recovered.activePresetID == timer.id)
    #expect(recovered.pendingAlerts().map(\.kind) == [.advance(seconds: 10), .expiry])
    let expiry = start.advanced(by: .seconds(90))
    let kinds: [TimerAlertKind] = recovered.handleDue(at: expiry).compactMap { effect in
        if case .alertDue(_, _, let kind, _) = effect { return kind }
        return nil
    }
    #expect(kinds == [.advance(seconds: 10), .expiry])
    #expect(recovered.status(of: timer.id) == .finished)
    #expect(recovered.activePresetID == nil)
}

@Test func pausedCountdownStaysFrozenAcrossRelaunch() throws {
    let start = ContinuousClock.now
    let wall = Date(timeIntervalSinceReferenceDate: 1_000)
    let timer = try TimerPreset.stub(), other = try TimerPreset.stub()
    var before = board(timer, other)
    _ = try before.start(timer.id, at: start)
    let pausedAt = start.advanced(by: .seconds(30))
    _ = try before.pause(timer.id, at: pausedAt)
    let saved = before.checkpoint(at: pausedAt, wallTime: wall)
    let reopened = pausedAt.advanced(by: .seconds(600))
    let recovered = TimerBoard(presets: [timer, other], checkpoint: saved,
                               at: reopened, wallTime: wall.addingTimeInterval(600))
    #expect(recovered.status(of: timer.id) == .paused(remaining: .seconds(60)))
    #expect(recovered.pendingAlerts().isEmpty)
    #expect(recovered.activePresetID == timer.id)
}

@Test func recoveryAfterDeadlineFinishesTheTimerWithoutReplayingAlerts() throws {
    let start = ContinuousClock.now
    let wall = Date(timeIntervalSinceReferenceDate: 1_000)
    let timer = try TimerPreset.stub(advance: 10), other = try TimerPreset.stub()
    var before = board(timer, other)
    _ = try before.start(timer.id, at: start)
    let saved = before.checkpoint(at: start, wallTime: wall)
    let reopened = start.advanced(by: .seconds(95))
    var recovered = TimerBoard(presets: [timer, other], checkpoint: saved,
                               at: reopened, wallTime: wall.addingTimeInterval(95))
    #expect(recovered.status(of: timer.id) == .finished)
    #expect(recovered.pendingAlerts().isEmpty)
    #expect(recovered.handleDue(at: reopened).isEmpty)
    #expect(recovered.activePresetID == nil)
    #expect(recovered.remaining(of: timer.id, at: reopened) == timer.duration)
    #expect(recovered.isCurrent(presetID: timer.id, run: 1, kind: .expiry))
}

@Test func startingAnotherTimerResetsPreviousAndCancelsItsAlerts() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(name: "Gainage"), rest = try TimerPreset.stub(name: "Repos")
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    let switchedAt = start.advanced(by: .seconds(53))
    let effects = try timers.toggle(rest.id, at: switchedAt)
    #expect(effects == [.cancelAlerts(presetID: plank.id), .scheduleAlerts(presetID: rest.id, alerts: [
        ScheduledAlert(presetID: rest.id, run: 2, kind: .expiry, fireAt: switchedAt.advanced(by: rest.duration))
    ])])
    #expect(timers.status(of: plank.id) == .ready)
    #expect(timers.remaining(of: plank.id, at: switchedAt) == plank.duration)
    #expect(timers.activePresetID == rest.id)
    #expect(!timers.isCurrent(presetID: plank.id, run: 1, kind: .expiry))
}

@Test func testPausedTimerKeepsSlotUntilReset() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(), rest = try TimerPreset.stub()
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    #expect(try timers.pause(plank.id, at: start.advanced(by: .seconds(5))) == [.cancelAlerts(presetID: plank.id)])
    #expect(timers.activePresetID == plank.id)
    #expect(timers.reset(plank.id, at: start.advanced(by: .seconds(5))) == [.cancelAlerts(presetID: plank.id)])
    #expect(timers.status(of: plank.id) == .ready)
    #expect(timers.remaining(of: plank.id, at: start) == .seconds(90))
    #expect(timers.activePresetID == nil)
    _ = try timers.start(rest.id, at: start.advanced(by: .seconds(6)))
    #expect(timers.activePresetID == rest.id)
}

@Test func startingAnotherTimerAlsoResetsAPausedTimer() throws {
    let start = ContinuousClock.now
    let first = try TimerPreset.stub(), second = try TimerPreset.stub()
    var timers = board(first, second)
    _ = try timers.start(first.id, at: start)
    let pausedAt = start.advanced(by: .seconds(25))
    _ = try timers.pause(first.id, at: pausedAt)
    _ = try timers.toggle(second.id, at: pausedAt)
    #expect(timers.status(of: first.id) == .ready)
    #expect(timers.remaining(of: first.id, at: pausedAt) == first.duration)
    #expect(timers.activePresetID == second.id)
}

@Test func testResetRunningTimerRestartsFromFullDurationAndReschedulesAlerts() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 90, advance: 10), rest = try TimerPreset.stub()
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    _ = timers.handleDue(at: start.advanced(by: .seconds(80)))

    let resetAt = start.advanced(by: .seconds(82))
    let advanceAt = resetAt.advanced(by: .seconds(80))
    let deadline = resetAt.advanced(by: .seconds(90))
    #expect(timers.reset(plank.id, at: resetAt) == [.scheduleAlerts(presetID: plank.id, alerts: [
        ScheduledAlert(presetID: plank.id, run: 2, kind: .advance(seconds: 10), fireAt: advanceAt),
        ScheduledAlert(presetID: plank.id, run: 2, kind: .expiry, fireAt: deadline)
    ])])
    #expect(timers.status(of: plank.id) == .running(endsAt: deadline))
    #expect(timers.remaining(of: plank.id, at: resetAt) == .seconds(90))
    #expect(timers.remaining(of: plank.id, at: resetAt.advanced(by: .seconds(1))) == .seconds(89))
    #expect(timers.activePresetID == plank.id)
    #expect(!timers.isCurrent(presetID: plank.id, run: 1, kind: .expiry))
}

@Test func testPauseFreezesAndResumeContinuesFromRemaining() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 90)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    _ = try timers.pause(plank.id, at: start.advanced(by: .seconds(30)))
    #expect(timers.remaining(of: plank.id, at: start.advanced(by: .seconds(500))) == .seconds(60))
    let resumeAt = start.advanced(by: .seconds(600))
    #expect(try timers.resume(plank.id, at: resumeAt) == [
        .scheduleAlerts(presetID: plank.id, alerts: [
            ScheduledAlert(presetID: plank.id, run: 2, kind: .expiry, fireAt: resumeAt.advanced(by: .seconds(60)))
        ])
    ])
    #expect(!timers.isCurrent(presetID: plank.id, run: 1, kind: .expiry))
    #expect(timers.remaining(of: plank.id, at: resumeAt.advanced(by: .seconds(15))) == .seconds(45))
}

@Test func testExpiryAtDeadlineFinishesAndFreesSlotOnce() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 90), rest = try TimerPreset.stub()
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    let deadline = start.advanced(by: .seconds(90))
    #expect(timers.nextDueInstant == deadline)
    let beforeDeadline = deadline.advanced(by: .milliseconds(-1))
    #expect(timers.status(of: plank.id, at: beforeDeadline) == .running(endsAt: deadline))
    #expect(TimerPreset.display(timers.remaining(of: plank.id, at: beforeDeadline)) == "00:01")
    #expect(timers.handleDue(at: beforeDeadline) == [])
    #expect(timers.handleDue(at: deadline) == [.alertDue(presetID: plank.id, run: 1, kind: .expiry, lateness: .zero)])
    #expect(timers.status(of: plank.id) == .finished)
    #expect(timers.remaining(of: plank.id, at: deadline) == plank.duration)
    #expect(timers.handleDue(at: deadline.advanced(by: .seconds(1))) == [])
    #expect(timers.nextDueInstant == nil)
    #expect(timers.remaining(of: plank.id, at: deadline) == plank.duration)
}

@Test func testAdvanceAlertSchedulesAndFiresOnceBeforeExpiry() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 120, advance: 90)
    var timers = board(plank)
    let effects = try timers.start(plank.id, at: start)
    let advanceAt = start.advanced(by: .seconds(30)), deadline = start.advanced(by: .seconds(120))
    #expect(effects == [.scheduleAlerts(presetID: plank.id, alerts: [
        ScheduledAlert(presetID: plank.id, run: 1, kind: .advance(seconds: 90), fireAt: advanceAt),
        ScheduledAlert(presetID: plank.id, run: 1, kind: .expiry, fireAt: deadline)
    ])])
    #expect(timers.nextDueInstant == advanceAt)
    #expect(timers.handleDue(at: advanceAt.advanced(by: .milliseconds(20))) == [
        .alertDue(presetID: plank.id, run: 1, kind: .advance(seconds: 90), lateness: .milliseconds(20))
    ])
    #expect(timers.handleDue(at: advanceAt.advanced(by: .seconds(1))) == [])
    #expect(timers.status(of: plank.id) == .running(endsAt: deadline))
    #expect(timers.remaining(of: plank.id, at: advanceAt.advanced(by: .seconds(1))) == .seconds(89))
    #expect(timers.nextDueInstant == deadline)
}

@Test func testResumeAfterAdvanceMomentSkipsObsoleteAdvanceAlert() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 60, advance: 10)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    // Paused with 5 s left, after the 10 s pre-alert moment, without handleDue having run.
    _ = try timers.pause(plank.id, at: start.advanced(by: .seconds(55)))
    let resumeAt = start.advanced(by: .seconds(70))
    #expect(try timers.resume(plank.id, at: resumeAt) == [.scheduleAlerts(presetID: plank.id, alerts: [
        ScheduledAlert(presetID: plank.id, run: 2, kind: .expiry, fireAt: resumeAt.advanced(by: .seconds(5)))
    ])])
    #expect(timers.handleDue(at: resumeAt.advanced(by: .seconds(1))) == [])
}

@Test func testLateCatchUpReportsLatenessForBothAlerts() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 60, advance: 10)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    let resumedFromBackground = start.advanced(by: .seconds(65))
    #expect(timers.handleDue(at: resumedFromBackground) == [
        .alertDue(presetID: plank.id, run: 1, kind: .advance(seconds: 10), lateness: .seconds(15)),
        .alertDue(presetID: plank.id, run: 1, kind: .expiry, lateness: .seconds(5))
    ])
    #expect(timers.activePresetID == nil)
}

@Test func testResetOrDeleteCancelsAlertsAndInactiveResetHasNoEffect() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(), rest = try TimerPreset.stub()
    var timers = board(plank, rest)
    #expect(timers.reset(rest.id, at: start) == [])
    _ = try timers.start(plank.id, at: start)
    #expect(try timers.delete(plank.id) == [.cancelAlerts(presetID: plank.id)])
    #expect(timers.preset(plank.id) == nil)
    #expect(timers.nextDueInstant == nil)
    #expect(timers.handleDue(at: start.advanced(by: .seconds(1_000))) == [])
}

@Test func testFinishedTimerRestartsFromFullDurationAndResetClearsFinished() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 10)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    _ = timers.handleDue(at: start.advanced(by: .seconds(10)))
    // Resetting a finished timer also clears its delivered end notification.
    #expect(timers.reset(plank.id, at: start.advanced(by: .seconds(10))) == [.cancelAlerts(presetID: plank.id)])
    #expect(timers.status(of: plank.id) == .ready)
    let again = start.advanced(by: .seconds(20))
    _ = try timers.toggle(plank.id, at: again)
    #expect(timers.remaining(of: plank.id, at: again) == .seconds(10))
}

@Test func testEditingActiveTimerIsRefused() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 30)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    let edited = try TimerPreset(id: plank.id, name: "Long", durationSeconds: 300, advanceAlertSeconds: nil)
    #expect(throws: TimerBoardError.presetIsActive(plank.id)) { try timers.upsert(edited) }
}

@Test func testPauseCommandCannotPauseAnotherTimer() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(), rest = try TimerPreset.stub()
    var timers = board(plank, rest)
    _ = try timers.toggle(plank.id, at: start)
    #expect(throws: TimerBoardError.invalidTransition(rest.id)) { try timers.pause(rest.id, at: start) }
    #expect(timers.activePresetID == plank.id)
}

@Test func testOtherTimerStartsAtExactDeadlineWithoutPriorDueCheck() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 30), rest = try TimerPreset.stub(seconds: 60)
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    let deadline = start.advanced(by: .seconds(30))
    #expect(timers.status(of: plank.id, at: deadline) == .finished)
    #expect(timers.remaining(of: plank.id, at: deadline) == plank.duration)
    // No handleDue ran: the start itself finishes the previous timer and reports its expiry once.
    let effects = try timers.toggle(rest.id, at: deadline)
    #expect(effects == [
        .alertDue(presetID: plank.id, run: 1, kind: .expiry, lateness: .zero),
        .scheduleAlerts(presetID: rest.id, alerts: [
            ScheduledAlert(presetID: rest.id, run: 2, kind: .expiry, fireAt: deadline.advanced(by: .seconds(60)))
        ])
    ])
    #expect(timers.status(of: plank.id) == .finished)
    #expect(timers.activePresetID == rest.id)
}

@Test func testAlertFromResetOrRestartedRunIsObsolete() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 30, advance: 10)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    #expect(timers.isCurrent(presetID: plank.id, run: 1, kind: .advance(seconds: 10)))
    _ = try timers.pause(plank.id, at: start.advanced(by: .seconds(5)))
    #expect(!timers.isCurrent(presetID: plank.id, run: 1, kind: .advance(seconds: 10)))
    _ = timers.reset(plank.id, at: start.advanced(by: .seconds(5)))
    _ = try timers.start(plank.id, at: start.advanced(by: .seconds(6)))
    #expect(!timers.isCurrent(presetID: plank.id, run: 1, kind: .expiry))
    #expect(timers.isCurrent(presetID: plank.id, run: 2, kind: .expiry))
    _ = timers.handleDue(at: start.advanced(by: .seconds(36)))
    // The system notification may arrive just after the in-app expiry: still the same run.
    #expect(timers.isCurrent(presetID: plank.id, run: 2, kind: .expiry))
    #expect(!timers.isCurrent(presetID: plank.id, run: 2, kind: .advance(seconds: 10)))
    _ = timers.reset(plank.id, at: start.advanced(by: .seconds(36)))
    #expect(!timers.isCurrent(presetID: plank.id, run: 2, kind: .expiry))
}

@Test func testPauseTapJustAfterPreAlertMomentStillPauses() throws {
    let start = ContinuousClock.now
    let plank = try TimerPreset.stub(seconds: 60, advance: 10)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    let tap = start.advanced(by: .milliseconds(50_010))
    #expect(try timers.toggle(plank.id, at: tap) == [
        .alertDue(presetID: plank.id, run: 1, kind: .advance(seconds: 10), lateness: .milliseconds(10)),
        .cancelAlerts(presetID: plank.id)
    ])
    #expect(timers.status(of: plank.id) == .paused(remaining: .milliseconds(9_990)))
}

@Test func alwaysOnFramesEndOnTheDeadlineAndShowTheFinishedTimer() throws {
    let timer = try TimerPreset.stub(seconds: 75)
    let start = ContinuousClock.now
    // A realistic wall time makes Date arithmetic round, as on the watch.
    let wallStart = Date(timeIntervalSinceReferenceDate: 787_000_000.123_456)
    var timers = board(timer)
    _ = try timers.start(timer.id, at: start)
    guard case .running(let endsAt) = timers.status(of: timer.id) else {
        Issue.record("the timer should be running")
        return
    }
    let deadline = wallStart.addingTimeInterval(Double(timer.durationSeconds))
    let frames = CountdownFrames.alwaysOnDates(from: wallStart, to: deadline)
    let shown = frames.map { CountdownFrames.instant(for: $0, deadline: deadline, endsAt: endsAt) }

    #expect(frames.last == deadline)
    #expect(frames == frames.sorted())
    #expect(timers.status(of: timer.id, at: shown[shown.count - 1]) == .finished)
    #expect(timers.remaining(of: timer.id, at: shown[shown.count - 1]) == timer.duration)
    // Each per-second frame shows its own second, down to 00:01 just before the end.
    let lastSeconds = shown.dropLast().suffix(CountdownFrames.perSecondWindow)
    let readouts = lastSeconds.map { TimerPreset.display(timers.remaining(of: timer.id, at: $0)) }
    let expected = (1 ... CountdownFrames.perSecondWindow).reversed().map { TimerPreset.display(.seconds($0)) }
    #expect(readouts == expected)
}

@Test func frameJustBeforeTheWallDeadlineStillCountsDown() throws {
    let timer = try TimerPreset.stub(seconds: 5)
    let start = ContinuousClock.now
    var timers = board(timer)
    _ = try timers.start(timer.id, at: start)
    guard case .running(let endsAt) = timers.status(of: timer.id) else {
        Issue.record("the timer should be running")
        return
    }
    let deadline = Date(timeIntervalSinceReferenceDate: 787_000_000.5)
    let almost = CountdownFrames.instant(for: deadline.addingTimeInterval(-0.5), deadline: deadline, endsAt: endsAt)
    #expect(timers.status(of: timer.id, at: almost) == .running(endsAt: endsAt))
    #expect(CountdownFrames.instant(for: deadline.addingTimeInterval(1), deadline: deadline, endsAt: endsAt) == endsAt)
}

@Test func finishedCardRestartsBeforeTheDueCheckRuns() throws {
    let timer = try TimerPreset.stub(seconds: 20, advance: 5)
    let start = ContinuousClock.now
    var timers = board(timer)
    _ = try timers.start(timer.id, at: start)
    // The suspended app has not processed the deadline yet when the card's reset arrives.
    let tap = start.advanced(by: .seconds(21))
    #expect(timers.status(of: timer.id, at: tap) == .finished)
    let effects = timers.restartFromCard(timer.id, at: tap)
    #expect(effects.count == 1)
    #expect(timers.remaining(of: timer.id, at: tap) == timer.duration)
    #expect(timers.pendingAlerts().map(\.kind) == [.advance(seconds: 5), .expiry])
}
