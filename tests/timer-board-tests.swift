import Foundation
import Testing
@testable import ZeroTapCore

private extension TimerPreset {
    static func stub(name: String = "Minuteur", seconds: Int = 90, advance: Int? = nil) -> TimerPreset {
        // Valid by construction for every call site below; an invalid stub is a test bug.
        try! TimerPreset(name: name, durationSeconds: seconds, advanceAlertSeconds: advance)
    }
}

private func board(_ presets: TimerPreset...) -> TimerBoard { TimerBoard(presets: presets) }

@Test func testStartSecondTimerWhileFirstRunsIsRefused() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(name: "Gainage"), rest = TimerPreset.stub(name: "Repos")
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    #expect(!timers.canStart(rest.id, at: start.advanced(by: .seconds(1))))
    #expect(throws: TimerBoardError.slotOccupied(by: plank.id)) {
        try timers.start(rest.id, at: start.advanced(by: .seconds(1)))
    }
    #expect(timers.status(of: rest.id) == .ready)
}

@Test func testPausedTimerKeepsSlotUntilReset() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(), rest = TimerPreset.stub()
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    #expect(try timers.pause(plank.id, at: start.advanced(by: .seconds(5))) == [.cancelAlerts(presetID: plank.id)])
    #expect(throws: TimerBoardError.slotOccupied(by: plank.id)) { try timers.start(rest.id, at: start) }
    #expect(timers.reset(plank.id, at: start.advanced(by: .seconds(5))) == [.cancelAlerts(presetID: plank.id)])
    #expect(timers.status(of: plank.id) == .ready)
    #expect(timers.remaining(of: plank.id, at: start) == .seconds(90))
    #expect(timers.canStart(rest.id, at: start))
    _ = try timers.start(rest.id, at: start.advanced(by: .seconds(6)))
    #expect(timers.activePresetID == rest.id)
}

@Test func testResetRunningTimerRestartsFromFullDurationAndReschedulesAlerts() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(seconds: 90, advance: 10), rest = TimerPreset.stub()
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
    #expect(!timers.canStart(rest.id, at: resetAt))
    #expect(!timers.isCurrent(presetID: plank.id, run: 1, kind: .expiry))
}

@Test func testPauseFreezesAndResumeContinuesFromRemaining() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(seconds: 90)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    _ = try timers.pause(plank.id, at: start.advanced(by: .seconds(30)))
    #expect(timers.remaining(of: plank.id, at: start.advanced(by: .seconds(500))) == .seconds(60))
    let resumeAt = start.advanced(by: .seconds(600))
    #expect(try timers.resume(plank.id, at: resumeAt) == [
        .scheduleAlerts(presetID: plank.id, alerts: [ScheduledAlert(presetID: plank.id, run: 2, kind: .expiry, fireAt: resumeAt.advanced(by: .seconds(60)))])
    ])
    #expect(!timers.isCurrent(presetID: plank.id, run: 1, kind: .expiry))
    #expect(timers.remaining(of: plank.id, at: resumeAt.advanced(by: .seconds(15))) == .seconds(45))
}

@Test func testExpiryAtDeadlineFinishesAndFreesSlotOnce() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(seconds: 90), rest = TimerPreset.stub()
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    let deadline = start.advanced(by: .seconds(90))
    #expect(timers.nextDueInstant == deadline)
    #expect(timers.handleDue(at: deadline.advanced(by: .milliseconds(-1))) == [])
    #expect(timers.handleDue(at: deadline) == [.alertDue(presetID: plank.id, run: 1, kind: .expiry, lateness: .zero)])
    #expect(timers.status(of: plank.id) == .finished)
    #expect(timers.remaining(of: plank.id, at: deadline) == .zero)
    #expect(timers.handleDue(at: deadline.advanced(by: .seconds(1))) == [])
    #expect(timers.nextDueInstant == nil)
    #expect(timers.canStart(rest.id, at: deadline))
}

@Test func testAdvanceAlertSchedulesAndFiresOnceBeforeExpiry() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(seconds: 120, advance: 90)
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
    #expect(timers.nextDueInstant == deadline)
}

@Test func testResumeAfterAdvanceMomentSkipsObsoleteAdvanceAlert() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(seconds: 60, advance: 10)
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
    let plank = TimerPreset.stub(seconds: 60, advance: 10)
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
    let plank = TimerPreset.stub(), rest = TimerPreset.stub()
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
    let plank = TimerPreset.stub(seconds: 10)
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
    let plank = TimerPreset.stub(seconds: 30)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    let edited = try TimerPreset(id: plank.id, name: "Long", durationSeconds: 300, advanceAlertSeconds: nil)
    #expect(throws: TimerBoardError.presetIsActive(plank.id)) { try timers.upsert(edited) }
}

@Test func testToggleOnOneTimerCannotPauseAnother() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(), rest = TimerPreset.stub()
    var timers = board(plank, rest)
    _ = try timers.toggle(plank.id, at: start)
    #expect(throws: TimerBoardError.slotOccupied(by: plank.id)) { try timers.toggle(rest.id, at: start) }
    #expect(throws: TimerBoardError.invalidTransition(rest.id)) { try timers.pause(rest.id, at: start) }
}

@Test func testOtherTimerStartsAtExactDeadlineWithoutPriorDueCheck() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(seconds: 30), rest = TimerPreset.stub(seconds: 60)
    var timers = board(plank, rest)
    _ = try timers.start(plank.id, at: start)
    let deadline = start.advanced(by: .seconds(30))
    #expect(!timers.canStart(rest.id, at: deadline.advanced(by: .milliseconds(-1))))
    #expect(timers.canStart(rest.id, at: deadline))
    // No handleDue ran: the start itself finishes the previous timer and reports its expiry once.
    let effects = try timers.toggle(rest.id, at: deadline)
    #expect(effects == [
        .alertDue(presetID: plank.id, run: 1, kind: .expiry, lateness: .zero),
        .scheduleAlerts(presetID: rest.id, alerts: [ScheduledAlert(presetID: rest.id, run: 2, kind: .expiry, fireAt: deadline.advanced(by: .seconds(60)))])
    ])
    #expect(timers.status(of: plank.id) == .finished)
    #expect(timers.activePresetID == rest.id)
}

@Test func testAlertFromResetOrRestartedRunIsObsolete() throws {
    let start = ContinuousClock.now
    let plank = TimerPreset.stub(seconds: 30, advance: 10)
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
    let plank = TimerPreset.stub(seconds: 60, advance: 10)
    var timers = board(plank)
    _ = try timers.start(plank.id, at: start)
    let tap = start.advanced(by: .milliseconds(50_010))
    #expect(try timers.toggle(plank.id, at: tap) == [
        .alertDue(presetID: plank.id, run: 1, kind: .advance(seconds: 10), lateness: .milliseconds(10)),
        .cancelAlerts(presetID: plank.id)
    ])
    #expect(timers.status(of: plank.id) == .paused(remaining: .milliseconds(9_990)))
}
