import Foundation
import os
import SwiftUI
import UserNotifications
#if os(watchOS)
import WatchKit
import WidgetKit
#elseif os(iOS)
import AudioToolbox
import UIKit
#endif

/// Stores timer configurations and the current timing session in local defaults.
struct UserDefaultsPresetStore: TimerPresetStoring {
    static let key = "zerotap.timer-presets.v1"
    private static let sessionKey = "zerotap.timing-session.v1"

    private let defaults: UserDefaults
    #if os(watchOS)
    private let widgetDefaults = UserDefaults(suiteName: CountdownWidgetState.group)
    #endif
    private let logger = Logger(subsystem: "app.zerotap", category: "timer-presets")

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [TimerPreset] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        do {
            return try JSONDecoder().decode([TimerPreset].self, from: data)
        } catch {
            // Invalid stored data is ignored rather than crashing; the next save replaces it.
            logger.error("event=presets_decode_failed bytes=\(data.count, privacy: .public)")
            return []
        }
    }

    func save(_ presets: [TimerPreset]) {
        do {
            defaults.set(try JSONEncoder().encode(presets), forKey: Self.key)
        } catch {
            logger.error("event=presets_encode_failed count=\(presets.count, privacy: .public)")
        }
    }

    func loadSession() -> TimingCheckpoint? {
        guard let data = defaults.data(forKey: Self.sessionKey) else { return nil }
        do {
            return try JSONDecoder().decode(TimingCheckpoint.self, from: data)
        } catch {
            logger.error("event=timing_session_decode_failed")
            return nil
        }
    }

    func saveSession(_ checkpoint: TimingCheckpoint, countdownPreset: TimerPreset?) {
        do {
            defaults.set(try JSONEncoder().encode(checkpoint), forKey: Self.sessionKey)
        } catch {
            logger.error("event=timing_session_encode_failed")
        }
        #if os(watchOS)
        updateWidget(with: checkpoint, preset: countdownPreset)
        #endif
    }

    #if os(watchOS)
    private func updateWidget(with checkpoint: TimingCheckpoint, preset: TimerPreset?) {
        guard let widgetDefaults else { return }
        let elapsed = checkpoint.stopwatch.elapsed.components
        let stopwatch: CountdownWidgetState.StopwatchReadout?
        if let runningAsOf = checkpoint.stopwatch.runningAsOf {
            let seconds = TimeInterval(elapsed.seconds) + TimeInterval(elapsed.attoseconds) / 1e18
            stopwatch = .running(since: runningAsOf.addingTimeInterval(-seconds))
        } else if checkpoint.stopwatch.elapsed > .zero {
            stopwatch = .paused(seconds: Int(elapsed.seconds))
        } else {
            stopwatch = nil
        }
        let now = Date.now
        let countdown = preset.flatMap { preset -> CountdownWidgetState? in
            let deadline: Date?
            switch checkpoint.timers.active?.phase {
            case .running(let runDeadline):
                deadline = runDeadline
            case .paused(let remaining):
                return CountdownWidgetState(timerID: preset.id, name: preset.name, deadline: nil,
                                            pausedSeconds: Int(remaining.components.seconds) + (remaining.components.attoseconds > 0 ? 1 : 0),
                                            stopwatch: stopwatch)
            case nil:
                // The run of `preset` just finished; its last deadline keeps the end on the card.
                let previous = CountdownWidgetState.load(from: widgetDefaults)
                deadline = previous?.timerID == preset.id ? previous?.deadline : nil
            }
            let state = deadline.map {
                CountdownWidgetState(timerID: preset.id, name: preset.name, deadline: $0, pausedSeconds: nil, stopwatch: stopwatch)
            }
            guard let state, let until = state.finishedUntil, until > now else { return nil }
            return state
        }
        let state = countdown ?? stopwatch.map { readout in
            CountdownWidgetState(timerID: nil, name: nil, deadline: nil, pausedSeconds: nil, stopwatch: readout)
        }
        do {
            if try CountdownWidgetState.update(state, in: widgetDefaults) {
                WidgetCenter.shared.reloadTimelines(ofKind: CountdownWidgetState.kind)
                // watchOS caches suggestion relevance separately from the displayed timeline.
                if #available(watchOS 11, *) {
                    WidgetCenter.shared.invalidateRelevance(ofKind: CountdownWidgetState.kind)
                }
            }
        } catch {
            logger.error("event=widget_countdown_encode_failed")
        }
    }
    #endif
}

/// Schedules timer alerts as local notifications with time-interval triggers.
///
/// Operations run strictly in call order, so a pause or reset issued while the permission
/// prompt is open still removes the alerts the earlier start adds.
@MainActor
final class NotificationAlertScheduler: TimerAlertScheduling {
    nonisolated static let identifierPrefix = "zerotap.timer."
    /// Shorter intervals are left to the in-app check; the system needs a positive interval.
    static let minimumLeadTime: Duration = .milliseconds(500)

    private var deliversAlerts = false
    /// Alerts the system accepted, keyed by identifier, with the run they belong to.
    private var scheduledRuns: [String: Int] = [:]
    private let center: UNUserNotificationCenter
    private var queue: Task<Void, Never>?
    private let logger = Logger(subsystem: "app.zerotap", category: "timer-alerts")

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    static func identifier(presetID: UUID, kind: TimerAlertKind) -> String {
        switch kind {
        case .advance: return "\(identifierPrefix)\(presetID.uuidString).advance"
        case .expiry: return "\(identifierPrefix)\(presetID.uuidString).expiry"
        }
    }

    static func identifiers(presetID: UUID) -> [String] {
        [identifier(presetID: presetID, kind: .advance(seconds: 0)), identifier(presetID: presetID, kind: .expiry)]
    }

    private func isScheduled(presetID: UUID, run: Int, kind: TimerAlertKind) -> Bool {
        scheduledRuns[Self.identifier(presetID: presetID, kind: kind)] == run
    }

    func reconcile(board: TimerBoard) {
        enqueue { [center] in
            let pending = await center.pendingNotificationRequests()
            var stale: [String] = []
            self.scheduledRuns = [:]
            for request in pending where request.identifier.hasPrefix(Self.identifierPrefix) {
                let info = request.content.userInfo
                if let alert = Self.parse(identifier: request.identifier, kindName: info["kind"] as? String),
                   let run = info["run"] as? Int,
                   board.isCurrent(presetID: alert.presetID, run: run, kind: alert.kind) {
                    self.scheduledRuns[request.identifier] = run
                } else {
                    stale.append(request.identifier)
                }
            }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            let status = await center.notificationSettings().authorizationStatus
            self.deliversAlerts = status == .authorized || status == .provisional
            guard self.deliversAlerts else { return }
            for alert in board.pendingAlerts() where !self.isScheduled(
                presetID: alert.presetID, run: alert.run, kind: alert.kind
            ) {
                await self.schedule(alert, name: board.preset(alert.presetID)?.name ?? "")
            }
        }
    }

    func replace(presetID: UUID, name: String, alerts: [ScheduledAlert]) {
        enqueue { [center] in
            let identifiers = Self.identifiers(presetID: presetID)
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
            identifiers.forEach { self.scheduledRuns[$0] = nil }
            guard await self.ensureAuthorization() else { return }
            for alert in alerts {
                await self.schedule(alert, name: name)
            }
        }
    }

    private func schedule(_ alert: ScheduledAlert, name: String) async {
        let interval = ContinuousClock.now.duration(to: alert.fireAt)
        guard interval >= Self.minimumLeadTime else { return }
        let identifier = Self.identifier(presetID: alert.presetID, kind: alert.kind)
        let request = UNNotificationRequest(
            identifier: identifier,
            content: Self.content(name: name, run: alert.run, kind: alert.kind),
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: Self.seconds(interval), repeats: false)
        )
        do {
            try await center.add(request)
            scheduledRuns[identifier] = alert.run
            logger.info("event=timer_alert_scheduled kind=\(Self.kindName(alert.kind), privacy: .public) run=\(alert.run, privacy: .public)")
        } catch {
            logger.error("event=alert_schedule_failed kind=\(Self.kindName(alert.kind), privacy: .public)")
        }
    }

    func cancel(presetID: UUID) {
        enqueue { [center] in
            let identifiers = Self.identifiers(presetID: presetID)
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
            identifiers.forEach { self.scheduledRuns[$0] = nil }
        }
    }

    private func ensureAuthorization() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            do {
                deliversAlerts = try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                logger.error("event=alert_authorization_failed")
                deliversAlerts = false
            }
        } else {
            deliversAlerts = status == .authorized || status == .provisional
        }
        if !deliversAlerts { logger.notice("event=alert_authorization_denied") }
        return deliversAlerts
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            await operation()
        }
    }

    func waitForPendingChanges() async {
        await queue?.value
    }

    private static func content(name: String, run: Int, kind: TimerAlertKind) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = name
        #if os(iOS)
        switch kind {
        case .advance(let seconds):
            let time = TimerPreset.shortDuration(seconds: seconds)
            content.body = String(localized: "timer.alert.advance \(time)")
        case .expiry:
            content.body = String(localized: "timer.alert.finished")
        }
        content.sound = UNNotificationSound(named: UNNotificationSoundName(PhoneAlertFeedback.soundFile))
        #else
        switch kind {
        case .advance(let seconds):
            content.body = "Plus que \(TimerPreset.shortDuration(seconds: seconds))"
        case .expiry:
            content.body = "Terminé"
        }
        content.sound = .default
        #endif
        content.threadIdentifier = "zerotap.timers"
        content.userInfo = ["kind": kindName(kind), "run": run]
        return content
    }

    static func kindName(_ kind: TimerAlertKind) -> String {
        if case .advance(let seconds) = kind { return "advance:\(seconds)" }
        return "expiry"
    }

    nonisolated static func parse(identifier: String, kindName: String?) -> (presetID: UUID, kind: TimerAlertKind)? {
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        let parts = identifier.dropFirst(identifierPrefix.count).split(separator: ".")
        guard let first = parts.first, let presetID = UUID(uuidString: String(first)) else { return nil }
        if let kindName, kindName.hasPrefix("advance:"), let seconds = Int(kindName.dropFirst("advance:".count)) {
            return (presetID, .advance(seconds: seconds))
        }
        return (presetID, .expiry)
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let components = duration.components
        return TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}

/// Decides how a ZeroTap notification appears while the app runs.
///
/// The foreground uses the timer deadline for feedback. The system presents pending
/// alerts while the app is inactive, unless ZeroTap already presented the same alert.
@MainActor
final class TimerNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    weak var store: TimerStore?

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let identifier = notification.request.identifier
        let userInfo = notification.request.content.userInfo
        guard let alert = NotificationAlertScheduler.parse(identifier: identifier, kindName: userInfo["kind"] as? String),
              let run = userInfo["run"] as? Int else {
            return [.banner, .sound, .list]
        }
        let handledInApp = await MainActor.run {
            self.store?.presentSystemAlert(presetID: alert.presetID, run: run, kind: alert.kind) ?? false
        }
        return handledInApp ? [] : [.banner, .sound, .list]
    }
}

#if os(watchOS)
/// Plays watch haptics and posts a VoiceOver announcement for in-app alerts.
/// The simulator accepts these calls but produces no physical vibration.
struct DeviceAlertFeedback: TimerAlertFeedback {
    private static let repeatDelay: Duration = .milliseconds(700)

    func play(_ kind: TimerAlertKind, timerName: String, repeatWhileCurrent: @escaping @MainActor () -> Bool) {
        // Use the same WatchKit pattern for the pre-alert and expiry. Like STRAPT, repeat it
        // only while that run can still present its alert.
        let pattern: WKHapticType = .notification
        WKInterfaceDevice.current().play(pattern)
        Task { @MainActor in
            try await Task.sleep(for: Self.repeatDelay)
            guard repeatWhileCurrent() else { return }
            WKInterfaceDevice.current().play(pattern)
        }
        switch kind {
        case .advance(let seconds):
            AccessibilityNotification.Announcement("\(timerName) : plus que \(TimerPreset.shortDuration(seconds: seconds))").post()
        case .expiry:
            AccessibilityNotification.Announcement("\(timerName) terminé").post()
        }
    }
}

#elseif os(iOS)
/// Plays the bundled beep and haptics when ZeroTap handles an alert in the foreground.
struct PhoneAlertFeedback: TimerAlertFeedback {
    static let soundFile = "timer-beep.wav"
    private static let pulseSpacing: Duration = .milliseconds(230)
    private static let logger = Logger(subsystem: "app.zerotap", category: "phone-feedback")
    // Keep the registered sound for the life of the app so successive alerts can reuse it.
    private static let sound: SystemSoundID? = {
        guard let url = Bundle.main.url(forResource: soundFile, withExtension: nil) else {
            logger.error("event=timer_sound_missing")
            return nil
        }
        var id: SystemSoundID = 0
        let status = AudioServicesCreateSystemSoundID(url as CFURL, &id)
        guard status == noErr else {
            logger.error("event=timer_sound_load_failed code=\(status, privacy: .public)")
            return nil
        }
        return id
    }()

    func play(_ kind: TimerAlertKind, timerName: String, repeatWhileCurrent: @escaping @MainActor () -> Bool) {
        if let sound = Self.sound { AudioServicesPlaySystemSoundWithCompletion(sound, nil) }
        let generator = UIImpactFeedbackGenerator(style: .heavy)
        generator.impactOccurred()
        Self.logger.info("event=foreground_timer_feedback kind=\(NotificationAlertScheduler.kindName(kind), privacy: .public)")
        switch kind {
        case .advance(let seconds):
            let time = TimerPreset.shortDuration(seconds: seconds)
            AccessibilityNotification.Announcement(String(localized: "timer.announce.advance \(timerName) \(time)")).post()
        case .expiry:
            AccessibilityNotification.Announcement(String(localized: "timer.announce.finished \(timerName)")).post()
        }
        Task { @MainActor in
            for _ in 0..<2 {
                generator.prepare()
                try await Task.sleep(for: Self.pulseSpacing)
                guard repeatWhileCurrent() else { return }
                generator.impactOccurred()
            }
        }
    }
}
#endif

extension TimerStore {
    /// Production wiring: local defaults, system notifications and device feedback.
    static let live: TimerStore = {
        let center = UNUserNotificationCenter.current()
        let delegate = TimerNotificationDelegate()
        center.delegate = delegate
        #if os(watchOS)
        let feedback = DeviceAlertFeedback()
        #else
        let feedback = PhoneAlertFeedback()
        #endif
        let store = TimerStore(
            presetStore: UserDefaultsPresetStore(),
            alertScheduler: NotificationAlertScheduler(center: center),
            feedback: feedback
        )
        delegate.store = store
        liveDelegate = delegate
        return store
    }()

    /// The notification center keeps only a weak reference to its delegate.
    @MainActor private static var liveDelegate: TimerNotificationDelegate?
}
