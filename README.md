# ZeroTap

A minimal stopwatch for iPhone and Apple Watch, with reusable countdown timers on Apple Watch. Stop when you need to. Reset instantly when you want to start a fresh interval.

## iPhone: one screen, two buttons

- Black background, large white monospaced digits, and dark circular controls.
- **Left — Start / Stop:** start, freeze the elapsed time, then resume from it.
- **Right — Reset:** immediately return to zero with one tap. While running, timing continues from zero. While stopped, the stopwatch stays stopped.
- Minutes, seconds, and three-digit milliseconds; hours appear automatically after one hour.
- No laps, analog dials, tabs, settings, accounts, ads, or network services.

The digital stopwatches in [Apple Clock for iPhone](https://support.apple.com/guide/iphone/iph96b1e460/ios) and [Apple Watch Stopwatch](https://support.apple.com/guide/watch/apd0d5883fca/watchos) are the visual references. ZeroTap uses its own SwiftUI layout, keeps Stop on the left and Reset on the right, and adds reset during timing. It is not a pixel-for-pixel copy or an Apple product.

## Apple Watch: stopwatch and timers

The watch app is one scrolling screen, without tabs or a mode switch:

- **Stopwatch on top:** large white monospaced digits with a secondary hundredths fraction, a compact Reset and a lime Start/Pause. Reset keeps the running or stopped state, as on iPhone. While it runs and the large digits scroll out of view, a compact readout appears directly below the native system time; tap it to scroll back up.
- **Reusable timers below:** add a timer, name it, pick its duration with the Digital Crown (up to 99:59) and optionally enable one haptic pre-alert, any number of seconds strictly between zero and the duration (for example 10 s or 1:30 before the end). Timers are saved locally on the watch (`UserDefaults`, key `zerotap.timer-presets.v1`); nothing is seeded.
- **One active timer at a time, alongside the stopwatch.** A running or paused timer holds the slot; other timers show *Attend · <name> en cours* and the engine refuses to start them. Reset returns the timer to its full duration. A running timer immediately counts down again and keeps the slot. Resetting a paused timer returns it to Ready and frees the slot. Pause freezes the remaining time and resume continues from it. At zero the timer shows *Terminé* and frees the slot; another timer can start at that exact moment.
- The watch labels are French, following the approved design; the iPhone screen is unchanged.

### Alerts: what runs where

- Timing comes from the monotonic clock in the shared engine ([timer board](sources/core/timer-board.swift)), not from display refreshes. One supervised task wakes at the next deadline.
- Pre-alert and end alerts are scheduled as local notifications (`UNTimeIntervalNotificationTrigger`) when a timer starts, resumes, or restarts after a reset, so watchOS delivers them while ZeroTap is in the background or suspended. The permission prompt appears at the first timer start. Pause and delete cancel the alerts. Reset replaces alerts for a running timer and clears them for a paused or finished timer. Resume schedules only alerts that are still ahead. To edit a running timer, pause it and then reset it. Each alert carries its run number, so one already on its way after a reset or restart is dropped.
- While ZeroTap is active, its own notification is not shown as a banner: the app plays the haptic (`WKInterfaceDevice`) and a VoiceOver announcement instead. With the wrist down (inactive) the system banner and haptic play. Without notification permission, or for an alert the system did not accept, the app plays the haptic itself only while active.
- Limits: running timer state is in memory, like the stopwatch. If watchOS terminates ZeroTap, pending alerts from that process are removed at the next launch and the timer shows *Prêt*. Time Sensitive notifications and extended runtime sessions are not used (they require an entitlement or a session type that does not fit). Notification delivery timing is decided by watchOS. The simulator accepts haptic calls but produces no vibration; physical haptics need a real watch.

## Run

Requires Xcode 16 or later, iOS 17+, and watchOS 10+.

Open `ZeroTap.xcodeproj`, choose **ZeroTap** for iPhone or **ZeroTapWatch** for Apple Watch, select a simulator, and run. To install on devices, choose your development team and unique bundle identifiers for both targets; update the watch companion identifier to match the iOS identifier.

In Xcode: open `ZeroTap.xcodeproj` (in this repository), select the **ZeroTapWatch** scheme and an Apple Watch simulator or a paired watch, then Run. Watch-only views live in [sources/watch](sources/watch); the shared engine in [sources/core](sources/core).

**Signing and physical install:** the project sets no development team (`CODE_SIGN_STYLE: Automatic`). To install on a watch, choose your team for both targets in Signing & Capabilities (or pass `DEVELOPMENT_TEAM`), keep or replace the bundle identifiers `app.zerotap.ios` / `app.zerotap.ios.watchkitapp` consistently, enable Developer Mode on the watch, and keep the iPhone and watch unlocked and connected so Xcode can reach the watch and mount its developer disk image. The watch app is embedded in the iOS app.

The checked-in project is generated from [project.yaml](project.yaml). After editing the project configuration:

```sh
brew install xcodegen
xcodegen generate --spec project.yaml
```

## Validate

The shared stopwatch engine has deterministic tests without sleeps:

```sh
swift test
xcodebuild -project ZeroTap.xcodeproj -scheme ZeroTap -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project ZeroTap.xcodeproj -scheme ZeroTapWatch -destination 'generic/platform=watchOS Simulator' CODE_SIGNING_ALLOWED=NO build
# Compile for watch hardware (arm64 / arm64_32) without signing
xcodebuild -project ZeroTap.xcodeproj -scheme ZeroTapWatch -destination 'generic/platform=watchOS' CODE_SIGNING_ALLOWED=NO build
```

The tests cover preset validation (pre-alert strictly inside the duration, no 60 s cap), the single active slot (running and paused block, reset while running retains the slot, reset while paused and expiry free it), pause/resume, deadline and pre-alert scheduling, obsolete alerts after reset/restart and display formatting.

To run on a dedicated simulator, build for `generic/platform=watchOS Simulator` and install the `.app` from the derived data with `xcrun simctl install <udid> <path>/ZeroTapWatch.app`, then `xcrun simctl launch <udid> app.zerotap.ios.watchkitapp`.

Elapsed time comes from Swift's continuous monotonic clock, rather than counting display ticks. Timing spans screen sleep and switching apps while the process remains alive. Display refresh is limited by the screen and OS; three decimal places do not imply a 1 kHz display.

## Current scope

Each device runs its own stopwatch. The Apple Watch also supports reusable countdowns, and sessions do not synchronize between devices. Stopwatch and running timer state are held in memory and reset if the app process is terminated. Timer configurations persist on the watch. The iPhone and Apple Watch targets share the [app icon catalog](resources/assets.xcassets). Device validation, distribution signing, and App Store submission are still pending.

Read [the stopwatch engine](sources/core/stopwatch.swift), [the timer engine](sources/core/timer-board.swift), [the iPhone screen](sources/app/zerotap-app.swift), [the watch screen](sources/watch/watch-home-view.swift), and the behavior tests in [tests](tests).
