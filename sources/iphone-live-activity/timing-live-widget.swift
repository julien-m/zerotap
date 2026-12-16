import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TimingLiveWidget: Widget {
    private let accent = Color(red: 200.0 / 255, green: 250.0 / 255, blue: 69.0 / 255)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimingActivityAttributes.self) { context in
            readout(Presentation(context), font: .largeTitle.weight(.semibold))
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
                    readout(presentation, font: .title.weight(.semibold))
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

    private func readout(_ presentation: Presentation, font: Font) -> some View {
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
    }

    private func digits(_ presentation: Presentation, font: Font) -> some View {
        Group {
            switch presentation {
            case .countdown(_, let interval):
                Text(timerInterval: interval, countsDown: true, showsHours: false)
            case .stopwatch(let start):
                Text(start, style: .timer)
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
    case countdown(String, ClosedRange<Date>)

    init(_ context: ActivityViewContext<TimingActivityAttributes>) {
        switch context.state {
        case .stopwatch(let start):
            self = .stopwatch(start)
        case .countdown(let name, let interval, let stopwatchStart):
            if let stopwatchStart, context.isStale || Date.now >= interval.upperBound {
                self = .stopwatch(stopwatchStart)
            } else {
                self = .countdown(name, interval)
            }
        }
    }

    var symbol: String {
        switch self {
        case .stopwatch: "stopwatch"
        case .countdown: "timer"
        }
    }

    var title: String {
        switch self {
        case .stopwatch: String(localized: "phone.chrono")
        case .countdown(let name, _): name
        }
    }
}
