import os
import SwiftUI
#if os(iOS)
import AVFAudio
import CoreHaptics
import UIKit
#elseif os(watchOS)
import WatchKit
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
final class PhoneAlertFeedback: TimerAlertFeedback {
    static let soundFile = "timer-beep.wav"
    private static let pulseSpacing: Duration = .milliseconds(230)
    private static let logger = Logger(subsystem: "app.zerotap", category: "phone-feedback")
    private var player: AVAudioPlayer?
    private var hapticEngine: CHHapticEngine?

    func play(_ kind: TimerAlertKind, timerName: String, repeatWhileCurrent: @escaping @MainActor () -> Bool) {
        let beepStarted = playBeep()
        playHaptic(repeatWhileCurrent: repeatWhileCurrent)
        let kindName = NotificationAlertScheduler.kindName(kind)
        Self.logger.info("event=foreground_timer_feedback kind=\(kindName, privacy: .public) beep=\(beepStarted)")
        switch kind {
        case .advance(let seconds):
            let time = TimerPreset.shortDuration(seconds: seconds)
            let announcement = String(localized: "timer.announce.advance \(timerName) \(time)")
            AccessibilityNotification.Announcement(announcement).post()
        case .expiry:
            AccessibilityNotification.Announcement(String(localized: "timer.announce.finished \(timerName)")).post()
        }
    }

    private func playBeep() -> Bool {
        guard let url = Bundle.main.url(forResource: Self.soundFile, withExtension: nil) else {
            Self.logger.error("event=timer_sound_missing")
            return false
        }
        do {
            // A timer sounds in Silent mode while existing music can keep playing.
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
            let sound = try player ?? AVAudioPlayer(contentsOf: url)
            player = sound
            sound.currentTime = 0
            return sound.play()
        } catch {
            Self.logger.error("event=timer_sound_playback_failed")
            return false
        }
    }

    private func playHaptic(repeatWhileCurrent: @escaping @MainActor () -> Bool) {
        if CHHapticEngine.capabilitiesForHardware().supportsHaptics {
            do {
                let engine = try hapticEngine ?? CHHapticEngine()
                engine.playsHapticsOnly = true
                engine.isAutoShutdownEnabled = true
                hapticEngine = engine
                try engine.start()
                let parameters = [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1)]
                let event = CHHapticEvent(
                    eventType: .hapticContinuous, parameters: parameters, relativeTime: 0, duration: 0.32
                )
                let pattern = try CHHapticPattern(events: [event], parameters: [])
                try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
                return
            } catch {
                hapticEngine = nil
                Self.logger.error("event=timer_haptic_playback_failed")
            }
        }
        let generator = UIImpactFeedbackGenerator(style: .heavy)
        generator.impactOccurred()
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
