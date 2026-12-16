import Foundation
import Testing
@testable import ZeroTapCore

@Test func runningStopwatchSurvivesProcessRelaunch() throws {
    let start = ContinuousClock.now
    let wallStart = Date(timeIntervalSinceReferenceDate: 1_000)
    var stopwatch = Stopwatch()
    stopwatch.toggle(at: start)
    let checkpoint = stopwatch.checkpoint(at: start.advanced(by: .seconds(10)), wallTime: wallStart)
    let data = try JSONEncoder().encode(checkpoint)
    let saved = try JSONDecoder().decode(Stopwatch.Checkpoint.self, from: data)
    let reopened = start.advanced(by: .seconds(30))
    let recovered = Stopwatch(checkpoint: saved, at: reopened, wallTime: wallStart.addingTimeInterval(20))
    #expect(recovered.isRunning)
    #expect(recovered.elapsed(at: reopened) == .seconds(30))
}

@Test func stopFreezesAndStartResumes() {
    let start = ContinuousClock.now
    var watch = Stopwatch()
    #expect(watch.elapsed(at: start) == .zero)
    watch.toggle(at: start)
    watch.toggle(at: start.advanced(by: .seconds(7)))
    #expect(!watch.isRunning)
    #expect(watch.elapsed(at: start.advanced(by: .seconds(20))) == .seconds(7))
    watch.toggle(at: start.advanced(by: .seconds(30)))
    #expect(watch.elapsed(at: start.advanced(by: .seconds(32))) == .seconds(9))
}

@Test func resetWhileRunningImmediatelyStartsNewInterval() {
    let start = ContinuousClock.now
    var watch = Stopwatch()
    watch.toggle(at: start)
    let reset = start.advanced(by: .seconds(17))
    watch.reset(at: reset)
    #expect(watch.isRunning)
    #expect(watch.elapsed(at: reset) == .zero)
    #expect(watch.elapsed(at: reset.advanced(by: .milliseconds(250))) == .milliseconds(250))
    watch.reset(at: reset.advanced(by: .seconds(1)))
    #expect(watch.elapsed(at: reset.advanced(by: .seconds(2))) == .seconds(1))
}

@Test func resetWhileStoppedStaysStopped() {
    let start = ContinuousClock.now
    var watch = Stopwatch()
    watch.toggle(at: start)
    watch.toggle(at: start.advanced(by: .seconds(4)))
    #expect(watch.isPaused)
    watch.reset(at: start.advanced(by: .seconds(9)))
    #expect(!watch.isRunning)
    #expect(!watch.isPaused)
    #expect(watch.elapsed(at: start.advanced(by: .seconds(30))) == .zero)
}

@Test(arguments: [
    (Duration.zero, "00:00.000"),
    (.milliseconds(59_999), "00:59.999"),
    (.seconds(60), "01:00.000"),
    (.milliseconds(3_661_234), "01:01:01.234"),
    (.seconds(360_000), "100:00:00.000")
])
func formatsElapsedTime(input: (Duration, String)) {
    #expect(Stopwatch.display(input.0) == input.1)
}
