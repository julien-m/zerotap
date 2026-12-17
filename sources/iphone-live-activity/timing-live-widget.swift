import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TimingLiveWidget: Widget {
    private let accent = Color(red: 200.0 / 255, green: 250.0 / 255, blue: 69.0 / 255)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimingActivityAttributes.self) { context in
            card(Presentation(context), font: .largeTitle.weight(.semibold))
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(accent)
        } dynamicIsland: { context in
            let presentation = Presentation(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: presentation.symbol)
                        .foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    card(presentation, font: .title.weight(.semibold))
                }
            } compactLeading: {
                Image(systemName: presentation.symbol)
                    .foregroundStyle(accent)
            } compactTrailing: {
                digits(presentation, font: .caption.weight(.semibold))
                    .frame(maxWidth: 60, alignment: .trailing)
            } minimal: {
                digits(presentation, font: .caption2.weight(.semibold))
                    .frame(maxWidth: 38)
            }
            .keylineTint(accent)
        }
    }

    private func card(_ presentation: Presentation, font: Font) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label {
                    Text(presentation.title)
                        .lineLimit(1)
                } icon: {
                    Image(systemName: presentation.symbol)
                        .foregroundStyle(accent)
                }
                .font(.subheadline.weight(.semibold))
                digits(presentation, font: font)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            if presentation.hasControls {
                TimingControlButtons(timerID: presentation.timerID, isPaused: presentation.isPaused,
                                     canToggle: presentation.canToggle)
            }
        }
    }

    private func digits(_ presentation: Presentation, font: Font) -> some View {
        Group {
            switch presentation {
            case .countdown(_, _, let interval):
                Text(timerInterval: interval, countsDown: true, showsHours: false)
            case .stopwatch(let start):
                Text(start, style: .timer)
            case .pausedStopwatch(let seconds), .pausedCountdown(_, _, let seconds):
                Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
            case .finishedCountdown:
                Text(Duration.zero.formatted(.time(pattern: .minuteSecond)))
            }
        }
        .font(font)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private enum Presentation {
    case stopwatch(Date)
    case countdown(UUID?, String, ClosedRange<Date>)
    case finishedCountdown(UUID, String)
    case pausedStopwatch(Int)
    case pausedCountdown(UUID, String, Int)

    init(_ context: ActivityViewContext<TimingActivityAttributes>) {
        switch context.state {
        case .stopwatch(let start):
            self = .stopwatch(start)
        case .countdown(let name, let interval, let stopwatchStart):
            if (context.isStale || Date.now >= interval.upperBound), let stopwatchStart {
                self = .stopwatch(stopwatchStart)
            } else {
                self = .countdown(nil, name, interval)
            }
        case .controlledCountdown(let id, let name, let interval, _):
            self = context.isStale || Date.now >= interval.upperBound
                ? .finishedCountdown(id, name) : .countdown(id, name, interval)
        case .pausedStopwatch(let seconds):
            self = .pausedStopwatch(seconds)
        case .pausedCountdown(let id, let name, let seconds):
            self = .pausedCountdown(id, name, seconds)
        case .finishedCountdown(let id, let name):
            self = .finishedCountdown(id, name)
        }
    }

    var timerID: UUID? {
        switch self {
        case .countdown(let id, _, _): id
        case .pausedCountdown(let id, _, _), .finishedCountdown(let id, _): id
        case .stopwatch, .pausedStopwatch: nil
        }
    }

    var hasControls: Bool {
        if case .countdown(let id, _, _) = self { return id != nil }
        return true
    }

    var canToggle: Bool {
        if case .finishedCountdown = self { return false }
        return true
    }

    var isPaused: Bool {
        switch self {
        case .pausedCountdown, .pausedStopwatch: true
        case .stopwatch, .countdown, .finishedCountdown: false
        }
    }

    var symbol: String {
        switch self {
        case .stopwatch, .pausedStopwatch: "stopwatch"
        case .countdown, .pausedCountdown, .finishedCountdown: "timer"
        }
    }

    var title: String {
        switch self {
        case .stopwatch, .pausedStopwatch: String(localized: "phone.chrono")
        case .countdown(_, let name, _), .pausedCountdown(_, let name, _), .finishedCountdown(_, let name): name
        }
    }
}
