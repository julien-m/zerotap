import AppIntents
import Foundation

enum TimingControl: String {
    case pause, resume, reset
}

struct TimingControlIntent: AppIntent {
    static let title: LocalizedStringResource = "timing.control.title"
    static let isDiscoverable = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed
    private static let stopwatch = "stopwatch"

    #if os(watchOS)
    @available(watchOS 26, *)
    static var supportedModes: IntentModes { .foreground(.dynamic) }
    #endif

    @Parameter(title: "timing.control.title") var command: String
    @Parameter(title: "timing.control.timer") var target: String

    init() {}

    init(_ control: TimingControl, timerID: UUID?) {
        command = control.rawValue
        target = timerID?.uuidString ?? Self.stopwatch
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if ZERO_TAP_APP
        guard let control = TimingControl(rawValue: command) else { return .result() }
        let store = TimerStore.live
        if let timerID = UUID(uuidString: target) {
            store.perform(control, forTimer: timerID)
        } else if target == Self.stopwatch {
            store.performStopwatch(control)
        }
        #if os(iOS)
        let timing = PhoneLiveTiming(board: store.board, stopwatch: store.stopwatch, isForeground: false)
        await PhoneLiveActivity.shared.update(timing).value
        await store.waitForScheduledAlerts()
        #endif
        #endif
        return .result()
    }
}

#if os(iOS)
extension TimingControlIntent: LiveActivityIntent {}
#elseif os(watchOS) && ZERO_TAP_APP
// Widget commands need the app process, which owns the timer and its scheduled alerts.
extension TimingControlIntent: ForegroundContinuableIntent {}
#endif
