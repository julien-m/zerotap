import Foundation
import Testing
@testable import ZeroTapCore

@Test(arguments: [0, 90, 120, -5])
func testAdvanceOutsideOpenIntervalIsRejected(advance: Int) {
    #expect(throws: TimerPresetError.advanceOutOfRange(seconds: advance, durationSeconds: 90)) {
        try TimerPreset(name: "Gainage", durationSeconds: 90, advanceAlertSeconds: advance)
    }
}

@Test(arguments: [(90, 1), (120, 90), (600, 300), (90, 89)])
func testAdvanceStrictlyInsideDurationIsAcceptedWithoutSixtySecondCap(input: (Int, Int)) throws {
    let preset = try TimerPreset(name: "Gainage", durationSeconds: input.0, advanceAlertSeconds: input.1)
    #expect(preset.advanceAlert == .seconds(input.1))
}

@Test func testNameAndDurationBoundsAreValidated() {
    #expect(throws: TimerPresetError.emptyName) { try TimerPreset(name: "  ", durationSeconds: 10, advanceAlertSeconds: nil) }
    #expect(throws: TimerPresetError.nameTooLong(maximum: 32)) {
        try TimerPreset(name: String(repeating: "a", count: 33), durationSeconds: 10, advanceAlertSeconds: nil)
    }
    #expect(throws: TimerPresetError.durationOutOfRange(seconds: 0)) { try TimerPreset(name: "a", durationSeconds: 0, advanceAlertSeconds: nil) }
    #expect(throws: TimerPresetError.durationOutOfRange(seconds: 6_000)) { try TimerPreset(name: "a", durationSeconds: 6_000, advanceAlertSeconds: nil) }
}

@Test func testStoredPresetRoundTripsAndInvalidStoredDataIsRejected() throws {
    let preset = try TimerPreset(name: " Récupération ", durationSeconds: 180, advanceAlertSeconds: 15)
    let data = try JSONEncoder().encode([preset])
    #expect(try JSONDecoder().decode([TimerPreset].self, from: data) == [preset])
    #expect(preset.name == "Récupération")
    let corrupt = Data(#"[{"id":"\#(preset.id.uuidString)","name":"x","durationSeconds":30,"advanceAlertSeconds":30}]"#.utf8)
    #expect(throws: TimerPresetError.self) { try JSONDecoder().decode([TimerPreset].self, from: corrupt) }
}

@Test(arguments: [
    (Duration.seconds(90), "01:30"),
    (.milliseconds(83_001), "01:24"),
    (.milliseconds(1), "00:01"),
    (.zero, "00:00"),
    (.seconds(3_600), "1:00:00")
])
func testCountdownDisplayRoundsUpToWholeSeconds(input: (Duration, String)) {
    #expect(TimerPreset.display(input.0) == input.1)
}

@Test(arguments: [(10, "10 s"), (90, "1:30"), (600, "10:00")])
func testShortDurationText(input: (Int, String)) {
    #expect(TimerPreset.shortDuration(seconds: input.0) == input.1)
}

@Test(arguments: [
    (Duration.milliseconds(58_429), "00:58", "42"),
    (.milliseconds(3_725_060), "1:02:05", "06"),
    (.zero, "00:00", "00")
])
func testStopwatchPartsKeepStableMainDigitsAndSecondaryFraction(input: (Duration, String, String)) {
    let parts = Stopwatch.displayParts(input.0)
    #expect(parts.main == input.1)
    #expect(parts.fraction == input.2)
}
