# ZeroTap

A minimal stopwatch with reusable countdown timers for iPhone and Apple Watch. Reset instantly when you want to start a fresh interval.

## iPhone: stopwatch and timers

- One scrolling screen keeps the stopwatch above the timers. A compact stopwatch appears beneath the status bar when its running time scrolls offscreen. Tap it to return to the top.
- Tap the centered plus button to create a named timer, choose its duration and set an optional vibrating pre-alert. Tap a timer's readout to edit it after clearing its active run.
- Each card has play/pause on the left and a prominent reset on the right. Reset starts a ready timer or a stopped stopwatch at zero. Resetting a running timer restarts it from the configured duration. Starting another timer resets and stops the previous one. At expiry the timer stops and returns to its configured duration.
- At pre-alert and expiry, the iPhone app plays a short beep and haptics and highlights the card. Allow ZeroTap notifications to receive the alerts while the app is in the background. iOS controls delivery, sound and haptics on the lock screen. The countdown and stopwatch recover on reopening ZeroTap.
- Allow Live Activities to see ZeroTap on the Lock Screen and on iPhones with a Dynamic Island. The countdown takes priority over the stopwatch. At `0:00`, the card keeps Reset attached to the finished timer so you can run it again while the stopwatch keeps its own time.
- Pause, resume or reset the displayed timer or stopwatch from the Lock Screen card or expanded Dynamic Island. Reset on a countdown card starts a fresh run from the configured duration. iOS may require device authentication to use the controls.

## Apple Watch: stopwatch and timers

The watch app is one scrolling screen, without tabs or a mode switch:

- **Stopwatch on top:** large white monospaced digits with a secondary hundredths fraction, a compact play/pause button on the left and a lime reset button on the right, as on iPhone. Reset starts a stopped stopwatch at zero. While it runs and the large digits scroll out of view, a compact readout appears directly below the native system time; tap it to scroll back up.
- **Reusable timers below:** tap the centered plus button, name the timer, pick its duration with the Digital Crown (up to 99:59) and optionally enable one haptic pre-alert before the end. Timers are saved locally on the watch (`UserDefaults`, key `zerotap.timer-presets.v1`).
- **One countdown at a time, alongside the stopwatch.** The lime outline and digits show which timer is running. Playback is on the left of the card actions, with the primary reset on the right. Starting a different timer returns the previous timer to its configured duration and cancels its alerts. Resetting a running timer immediately restarts its countdown at full duration. Pause freezes the remaining time and resume continues from it. At the deadline the timer stops, shows its configured duration and stays marked “Terminé · prêt” until you reset, restart or edit it, including on the dimmed Always On screen.
- **Smart Stack:** open the widget stack from the watch face and add or pin ZeroTap. The watch’s timer takes priority while it has a running or paused countdown. Otherwise, the card shows the watch’s stopwatch if it has started. You can pause, resume or reset the displayed clock, or tap the readout to open ZeroTap. At the deadline the card shows the timer as finished for one minute with only its reset, which starts that timer again; then it hands over to the running stopwatch, if any. The system decides when to suggest the card automatically.
- The watch interface uses French for existing labels and ships English and French translations for the new timer controls and alert states.

### Timing and Apple Watch alerts

- Timing comes from the monotonic clock in the shared engine ([timer board](sources/core/timer-board.swift)), not from display refreshes. One supervised task wakes at the next deadline.
- Pre-alert and end alerts are scheduled as local notifications (`UNTimeIntervalNotificationTrigger`) when a timer starts, resumes, or restarts after a reset, so watchOS delivers them while ZeroTap is in the background or suspended. The permission prompt appears at the first timer start. Pause and delete cancel the alerts. Reset replaces alerts for a running timer and clears them for a paused or finished timer. Resume schedules only alerts that are still ahead. To edit a running timer, pause it and then reset it. Each alert carries its run number, so one already on its way after a reset or restart is dropped.
- While ZeroTap is visible, including in its dimmed Always On scene, the deadline drives feedback. The pre-alert briefly highlights the screen border and timer card while the countdown continues. Both pre-alert and expiry use the same WatchKit notification pattern up to twice and are announced to VoiceOver. When you return to the watch face or switch apps, watchOS handles scheduled alerts and controls their sound and vibration. The in-app alert works without notification permission.
- ZeroTap restores the running timer and stopwatch when the app is reopened. WatchOS controls system notification timing, including its vibration strength and duration. The simulator does not produce physical haptics.

## Run

Requires Xcode 16 or later, iOS 17+, and watchOS 10+.

Open `ZeroTap.xcodeproj`, choose **ZeroTap** for iPhone or **ZeroTapWatch** for Apple Watch, select a simulator, and run. To install on devices, choose your development team and unique bundle identifiers for both targets; update the watch companion identifier to match the iOS identifier.

In Xcode: open `ZeroTap.xcodeproj` (in this repository), select the **ZeroTapWatch** scheme and an Apple Watch simulator or a paired watch, then Run. Watch-only views live in [sources/watch](sources/watch); the shared engine in [sources/core](sources/core).

**Signing and physical install:** choose a development team for all app and extension targets in Signing & Capabilities (or pass `DEVELOPMENT_TEAM`). The watch app and watch widget extension require the same App Group (`group.app.zerotap.ios`) and matching signed entitlements. Keep the companion, watch and extension bundle identifiers consistent if you change them. Enable Developer Mode and keep both devices unlocked and connected during setup. The iOS app embeds its Live Activity extension and the watch app, which embeds its own widget extension.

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

The tests cover preset validation, switching the active timer, reset, pause and resume, restoring a timing session, expiry and pre-alert scheduling, obsolete alerts, and display formatting.

To run on a dedicated simulator, build for `generic/platform=watchOS Simulator` and install the `.app` from the derived data with `xcrun simctl install <udid> <path>/ZeroTapWatch.app`, then `xcrun simctl launch <udid> app.zerotap.ios.watchkitapp`.

For UI checks, use the [iPhone SimSlim profile](resources/simulator-profiles/zerotap-ios-simulator.json) or [Watch SimSlim profile](resources/simulator-profiles/zerotap-watch-simulator.json) on the dedicated simulator. These profiles preserve notifications, widgets, App Intents, accessibility services and Watch connectivity. Use the matching profile to apply and verify the overrides.

```sh
simslim on <udid> --profile resources/simulator-profiles/zerotap-ios-simulator.json --preserve-boot-state
simslim verify <udid> --profile resources/simulator-profiles/zerotap-ios-simulator.json
simslim doctor <udid> --requires push,widgets,siri,game-center
```

For interactive Watch widget testing, install an app and extension signed with the same local Apple Development identity and App Group. The App Group gives the widget access to the countdown, and watchOS uses the signing team to resolve the widget’s App Intents.

Elapsed time comes from Swift's continuous monotonic clock, rather than counting display ticks. Timing spans screen sleep and switching apps while the process remains alive. Display refresh is limited by the screen and OS; hundredths are display precision and do not determine the screen refresh rate.

## Current scope

The stopwatch, timer presets and active countdown are local to each device. The two apps share timing rules and restore their own recent session on reopening. Allow ZeroTap notifications to receive timer alerts while using the watch face or another app. The iPhone and Apple Watch targets share the [app icon catalog](resources/assets.xcassets). Device validation, distribution signing, and App Store submission are still pending.

Read [the stopwatch engine](sources/core/stopwatch.swift), [the timer engine](sources/core/timer-board.swift), [the iPhone screen](sources/iphone/phone-home-view.swift), [the watch screen](sources/watch/watch-home-view.swift), and the behavior tests in [tests](tests).
