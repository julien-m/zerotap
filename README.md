# ZeroTap

A minimal stopwatch for iPhone and Apple Watch. Stop when you need to. Reset instantly when you want to start a fresh interval.

## One screen. Two buttons.

- Black background, large white monospaced digits, and dark circular controls.
- **Left — Start / Stop:** start, freeze the elapsed time, then resume from it.
- **Right — Reset:** immediately return to zero with one tap. While running, timing continues from zero. While stopped, the stopwatch stays stopped.
- Minutes, seconds, and three-digit milliseconds; hours appear automatically after one hour.
- No laps, analog dials, tabs, settings, accounts, ads, or network services.

The digital stopwatches in [Apple Clock for iPhone](https://support.apple.com/guide/iphone/iph96b1e460/ios) and [Apple Watch Stopwatch](https://support.apple.com/guide/watch/apd0d5883fca/watchos) are the visual references. ZeroTap uses its own SwiftUI layout, keeps Stop on the left and Reset on the right, and adds reset during timing. It is not a pixel-for-pixel copy or an Apple product.

## Run

Requires Xcode 16 or later, iOS 17+, and watchOS 10+.

Open `ZeroTap.xcodeproj`, choose **ZeroTap** for iPhone or **ZeroTapWatch** for Apple Watch, select a simulator, and run. To install on devices, choose your development team and unique bundle identifiers for both targets; update the watch companion identifier to match the iOS identifier.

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
```

Elapsed time comes from Swift's continuous monotonic clock, rather than counting display ticks. Timing spans screen sleep and switching apps while the process remains alive. Display refresh is limited by the screen and OS; three decimal places do not imply a 1 kHz display.

## Current scope

This is an initial native implementation. Each device runs its own stopwatch; iPhone and Apple Watch sessions do not synchronize. State is held in memory and resets if the app process is terminated. App icons, device validation, distribution signing, and App Store submission are still pending.

Read [the shared engine](sources/core/stopwatch.swift), [the SwiftUI screen](sources/app/zerotap-app.swift), and [the behavior tests](tests/stopwatch-tests.swift).
