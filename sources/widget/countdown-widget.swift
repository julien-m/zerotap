import RelevanceKit
import SwiftUI
import WidgetKit

@main
struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CountdownWidgetState.kind, provider: CountdownTimelineProvider()) { entry in
            CountdownWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(CountdownWidgetState.url)
        }
        .configurationDisplayName("ZeroTap")
        .description(Text("widget.countdown.description"))
        .supportedFamilies([.accessoryRectangular])
    }
}

private struct CountdownEntry: TimelineEntry {
    enum Clock {
        case countdown(name: String, state: CountdownWidgetState)
        /// The countdown reached its deadline; only its reset is offered until the stopwatch takes over.
        case finished(name: String, timerID: UUID?)
        case stopwatch(CountdownWidgetState.StopwatchReadout)
    }

    let date: Date
    let clock: Clock?
}

private struct CountdownTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> CountdownEntry {
        CountdownEntry(date: .now, clock: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CountdownEntry) -> Void) {
        let now = Date.now
        completion(entry(at: now, state: CountdownWidgetState.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CountdownEntry>) -> Void) {
        let now = Date.now
        let state = CountdownWidgetState.load()
        var entries = [entry(at: now, state: state)]
        if let deadline = state?.deadline, deadline > now {
            entries.append(entry(at: deadline, state: state))
        }
        // Hand over to the stopwatch, or the idle state, once the finished display ends.
        if let until = state?.finishedUntil, until > now {
            entries.append(entry(at: until, state: state))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    @available(watchOS 11, *)
    func relevance() async -> WidgetRelevance<Void> {
        let now = Date.now
        let state = CountdownWidgetState.load()
        let context: RelevantContext
        if let until = state?.finishedUntil, until > now {
            // Stay relevant through the finished display so the end does not drop out of the stack.
            if #available(watchOS 26, *) {
                context = .date(range: now...until, kind: .scheduled)
            } else {
                context = .date(from: now, to: until)
            }
        } else if case .running = state?.stopwatch {
            context = .date(now)
        } else {
            return WidgetRelevance([])
        }
        return WidgetRelevance([WidgetRelevanceAttribute(context: context)])
    }

    /// A running or paused countdown takes priority, then its finished display, then the stopwatch.
    private func entry(at date: Date, state: CountdownWidgetState?) -> CountdownEntry {
        if let state, let name = state.name,
           state.deadline.map({ $0 > date }) ?? (state.pausedSeconds != nil) {
            return CountdownEntry(date: date, clock: .countdown(name: name, state: state))
        }
        if let state, let name = state.name, let until = state.finishedUntil, date < until {
            return CountdownEntry(date: date, clock: .finished(name: name, timerID: state.timerID))
        }
        return CountdownEntry(date: date, clock: state?.stopwatch.map(CountdownEntry.Clock.stopwatch))
    }
}

private struct CountdownWidgetView: View {
    let entry: CountdownEntry

    var body: some View {
        HStack(spacing: 4) {
            switch entry.clock {
            case .countdown(let name, let timer):
                readout(Text(name), symbol: "timer") {
                    if let deadline = timer.deadline {
                        Text(timerInterval: entry.date...deadline, countsDown: true)
                    } else if let seconds = timer.pausedSeconds {
                        pausedDigits(seconds)
                    }
                }
                if let id = timer.timerID {
                    TimingControlButtons(timerID: id, isPaused: timer.pausedSeconds != nil)
                }
            case .finished(let name, let timerID):
                readout(Text(name), symbol: "checkmark.circle.fill") {
                    Text("widget.countdown.finished")
                }
                if let timerID {
                    // Reset starts this finished timer again; it never acts on the stopwatch.
                    TimingControlButtons(timerID: timerID, isPaused: false, canToggle: false)
                }
            case .stopwatch(.running(let start)):
                readout(Text("phone.chrono"), symbol: "stopwatch") {
                    Text(start, style: .timer)
                }
                TimingControlButtons(timerID: nil, isPaused: false)
            case .stopwatch(.paused(let seconds)):
                readout(Text("phone.chrono"), symbol: "stopwatch") {
                    pausedDigits(seconds)
                }
                TimingControlButtons(timerID: nil, isPaused: true)
            case nil:
                VStack(alignment: .leading, spacing: 2) {
                    Label("ZeroTap", systemImage: "timer")
                        .font(.caption.weight(.semibold))
                    Text("widget.countdown.idle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func readout<Digits: View>(_ title: Text, symbol: String, @ViewBuilder digits: () -> Digits) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label { title } icon: { Image(systemName: symbol) }
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            digits()
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .widgetAccentable()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pausedDigits(_ seconds: Int) -> Text {
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3_600 ? .hourMinuteSecond : .minuteSecond
        return Text(Duration.seconds(seconds).formatted(.time(pattern: pattern)))
    }
}
