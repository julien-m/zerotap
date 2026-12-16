import Foundation
import os
import SwiftUI
#if os(watchOS)
import UserNotifications
import WatchKit
import WidgetKit
#elseif os(iOS)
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

    func saveSession(_ checkpoint: TimingCheckpoint, runningPreset: TimerPreset?) {
        do {
            defaults.set(try JSONEncoder().encode(checkpoint), forKey: Self.sessionKey)
        } catch {
            logger.error("event=timing_session_encode_failed")
        }
        #if os(watchOS)
        updateWidget(with: checkpoint, preset: runningPreset)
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
        let countdown = preset.flatMap { preset -> CountdownWidgetState? in
            switch checkpoint.timers.active?.phase {
            case .running(let deadline) where deadline > Date.now:
                CountdownWidgetState(timerID: preset.id, name: preset.name, deadline: deadline,
                                     pausedSeconds: nil, stopwatch: stopwatch)
            case .paused(let remaining):
                CountdownWidgetState(timerID: preset.id, name: preset.name, deadline: nil,
                                     pausedSeconds: Int(remaining.components.seconds) + (remaining.components.attoseconds > 0 ? 1 : 0),
                                     stopwatch: stopwatch)
            default: nil
            }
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

#if os(watchOS)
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

    private static func content(name: String, run: Int, kind: TimerAlertKind) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = name
        switch kind {
        case .advance(let seconds):
            content.body = "Plus que \(TimerPreset.shortDuration(seconds: seconds))"
        case .expiry:
            content.body = "Terminé"
        }
        content.sound = .default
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

/// Plays watch haptics and posts a VoiceOver announcement for in-app alerts.
/// The simulator accepts these calls but produces no physical vibration.
struct DeviceAlertFeedback: TimerAlertFeedback {
    private static let repeatDelay: Duration = .milliseconds(700)

    func play(_ kind: TimerAlertKind, timerName: String, repeatWhileCurrent: @escaping @MainActor () -> Bool) {
        WKInterfaceDevice.current().play(.notification)
        // WatchKit supplies fixed patterns. Repeat the same pattern while this alert is current.
        Task { @MainActor in
            try await Task.sleep(for: Self.repeatDelay)
            guard repeatWhileCurrent() else { return }
            WKInterfaceDevice.current().play(.notification)
        }
        switch kind {
        case .advance(let seconds):
            AccessibilityNotification.Announcement("\(timerName) : plus que \(TimerPreset.shortDuration(seconds: seconds))").post()
        case .expiry:
            AccessibilityNotification.Announcement("\(timerName) terminé").post()
        }
    }
}

extension TimerStore {
    /// Production wiring: local defaults, system notifications and device haptics.
    static let live: TimerStore = {
        let center = UNUserNotificationCenter.current()
        let delegate = TimerNotificationDelegate()
        center.delegate = delegate
        let store = TimerStore(
            presetStore: UserDefaultsPresetStore(),
            alertScheduler: NotificationAlertScheduler(center: center),
            feedback: DeviceAlertFeedback()
        )
        delegate.store = store
        liveDelegate = delegate
        return store
    }()

    /// The notification center keeps only a weak reference to its delegate.
    @MainActor private static var liveDelegate: TimerNotificationDelegate?
}
#elseif os(iOS)
/// iPhone alerts run in the foreground without sending a notification to the paired watch.
struct PhoneAlertFeedback: TimerAlertFeedback {
    private static let pulseSpacing: Duration = .milliseconds(230)

    func play(_ kind: TimerAlertKind, timerName: String, repeatWhileCurrent: @escaping @MainActor () -> Bool) {
        let generator = UIImpactFeedbackGenerator(style: .heavy)
        generator.impactOccurred()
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

extension TimerStore {
    static let live = TimerStore(presetStore: UserDefaultsPresetStore(), feedback: PhoneAlertFeedback())
}
#endif
