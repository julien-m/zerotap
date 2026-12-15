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
    let date: Date
    let timer: CountdownWidgetState?
}

private struct CountdownTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> CountdownEntry {
        CountdownEntry(date: .now, timer: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (CountdownEntry) -> Void) {
        let now = Date.now
        completion(CountdownEntry(date: now, timer: activeTimer(at: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CountdownEntry>) -> Void) {
        let now = Date.now
        let timer = activeTimer(at: now)
        var entries = [CountdownEntry(date: now, timer: timer)]
        if let timer {
            entries.append(CountdownEntry(date: timer.deadline, timer: nil))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    @available(watchOS 11, *)
    func relevance() async -> WidgetRelevance<Void> {
        let now = Date.now
        guard let timer = activeTimer(at: now) else { return WidgetRelevance([]) }
        let context: RelevantContext
        if #available(watchOS 26, *) {
            context = .date(range: now...timer.deadline, kind: .scheduled)
        } else {
            context = .date(from: now, to: timer.deadline)
        }
        return WidgetRelevance([WidgetRelevanceAttribute(context: context)])
    }

    private func activeTimer(at date: Date) -> CountdownWidgetState? {
        guard let timer = CountdownWidgetState.load(), timer.deadline > date else { return nil }
        return timer
    }
}

private struct CountdownWidgetView: View {
    let entry: CountdownEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let timer = entry.timer {
                Label(timer.name, systemImage: "timer")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(timerInterval: entry.date...timer.deadline, countsDown: true)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .widgetAccentable()
            } else {
                Label("ZeroTap", systemImage: "timer")
                    .font(.caption.weight(.semibold))
                Text("widget.countdown.idle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
