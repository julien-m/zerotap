import os
import SwiftUI
#if os(watchOS)
import WatchKit
#elseif os(iOS)
import AudioToolbox
import UIKit
#endif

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
        let announcement: String
        switch kind {
        case .advance(let seconds):
            let time = TimerPreset.shortDuration(seconds: seconds)
            announcement = String(localized: "watch.announce.advance \(timerName) \(time)")
        case .expiry:
            announcement = String(localized: "timer.announce.finished \(timerName)")
        }
        AccessibilityNotification.Announcement(announcement).post()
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
        let kindName = NotificationAlertScheduler.kindName(kind)
        Self.logger.info("event=foreground_timer_feedback kind=\(kindName, privacy: .public)")
        switch kind {
        case .advance(let seconds):
            let time = TimerPreset.shortDuration(seconds: seconds)
            let announcement = String(localized: "timer.announce.advance \(timerName) \(time)")
            AccessibilityNotification.Announcement(announcement).post()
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
