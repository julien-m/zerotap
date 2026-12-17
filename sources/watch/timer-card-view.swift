import SwiftUI

/// One reusable timer: remaining time, status, independent reset and start/pause.
///
/// Starting another timer replaces the current run. Accent text and a border mark the running timer.
struct TimerCard: View {
    let preset: TimerPreset
    let store: TimerStore
    let isLuminanceReduced: Bool
    let onEdit: () -> Void

    var body: some View {
        let alert = store.visibleAlert.flatMap { $0.presetID == preset.id ? $0.kind : nil }
        if case .running(let endsAt) = store.board.status(of: preset.id) {
            let wallTime = Date.now
            let deadline = wallTime.addingTimeInterval(seconds(ContinuousClock.now.duration(to: endsAt)))
            if isLuminanceReduced {
                let schedule = ExplicitTimelineSchedule(CountdownFrames.alwaysOnDates(from: wallTime, to: deadline))
                countdown(schedule, endsAt: endsAt, deadline: deadline, alert: alert)
            } else {
                countdown(.periodic(from: wallTime, by: 0.25), endsAt: endsAt, deadline: deadline, alert: alert)
            }
        } else {
            card(at: .now, alert: alert, showsSeconds: true)
        }
    }

    private func countdown(
        _ schedule: some TimelineSchedule,
        endsAt: ContinuousClock.Instant,
        deadline: Date,
        alert: TimerAlertKind?
    ) -> some View {
        TimelineView(schedule) { context in
            // watchOS can render future frames while the screen is dimmed and ZeroTap is suspended;
            // the frame at the deadline must already show the finished timer.
            let instant = CountdownFrames.instant(for: context.date, deadline: deadline, endsAt: endsAt)
            card(at: instant, alert: alert, showsSeconds: !isLuminanceReduced || context.cadence <= .seconds)
        }
    }

    private func card(at now: ContinuousClock.Instant, alert: TimerAlertKind?, showsSeconds: Bool) -> some View {
        let status = store.board.status(of: preset.id, at: now)
        let remaining = store.board.remaining(of: preset.id, at: now)
        let running = isRunning(status)
        let active = isActive(status)
        let outline = RoundedRectangle(cornerRadius: WatchTheme.cardRadius)
        return VStack(alignment: .leading, spacing: Spacing.xsmall) {
            HStack(alignment: .center, spacing: Spacing.small) {
                readout(status, remaining: remaining, showsSeconds: showsSeconds)
                HStack(spacing: Spacing.xsmall) {
                    toggleButton(status)
                    resetButton(status)
                }
            }
            statusLine(status, alert: alert)
            if active {
                Capsule()
                    .fill(WatchTheme.control)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(WatchTheme.accent)
                            .scaleEffect(x: progress(remaining), anchor: .leading)
                    }
                    .frame(height: Spacing.xxs)
                    .accessibilityHidden(true)
            }
        }
        .padding(Spacing.medium)
        .background {
            outline.fill(WatchTheme.surface)
            if case .advance? = alert { outline.fill(WatchTheme.advanceAlertFill) }
        }
        .overlay {
            if running {
                outline.strokeBorder(WatchTheme.accent, lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func readout(_ status: TimerStatus, remaining: Duration, showsSeconds: Bool) -> some View {
        let active = isActive(status)
        let running = isRunning(status)
        let time = TimerPreset.display(remaining)
        let value: Text
        if running && !showsSeconds {
            let minutes = Int(ceil(seconds(remaining) / 60))
            value = minutes <= 1 ? Text("timer.remaining.under-minute") : Text("timer.remaining.minutes \(minutes)")
        } else {
            value = Text(time)
        }
        return Group {
            if active {
                // A static readout keeps its contrast when editing is unavailable.
                digits(value, isRunning: running)
            } else {
                Button(action: onEdit) {
                    digits(value, isRunning: false)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Modifier le minuteur")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preset.name)
        .accessibilityValue(value + Text(", \(statusText(status))"))
        .accessibilityIdentifier("timer-card-\(preset.id.uuidString)")
    }

    private func digits(_ value: Text, isRunning: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(preset.name)
                .font(.footnote)
                .foregroundStyle(WatchTheme.secondaryText)
                .lineLimit(2)
            value
                .font(.system(size: 32, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isRunning && !isLuminanceReduced ? WatchTheme.accent : .white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func isActive(_ status: TimerStatus) -> Bool {
        switch status {
        case .running, .paused: return true
        case .ready, .finished: return false
        }
    }

    private func isRunning(_ status: TimerStatus) -> Bool {
        if case .running = status { return true }
        return false
    }

    private func resetButton(_ status: TimerStatus) -> some View {
        let active = isActive(status)
        let duration = TimerPreset.shortDuration(seconds: preset.durationSeconds)
        return Button {
            store.reset(preset.id)
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.body.weight(.semibold))
                .foregroundStyle(active ? .black : WatchTheme.accent)
                .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                .background(active ? WatchTheme.accent : WatchTheme.accentFill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isRunning(status) ? Text("timer.restart \(preset.name) \(duration)") : Text("Réinitialiser \(preset.name)")
        )
        .accessibilityHint("Rétablit la durée initiale. Un minuteur en cours continue de décompter.")
        .accessibilityIdentifier("timer-reset-\(preset.id.uuidString)")
    }

    private func toggleButton(_ status: TimerStatus) -> some View {
        let (title, symbol) = toggleAppearance(status)
        return Button {
            store.toggle(preset.id)
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: WatchTheme.compactControl, height: WatchTheme.compactControl)
                .background(WatchTheme.control, in: Circle())
                .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(preset.name)")
        .accessibilityIdentifier("timer-toggle-\(preset.id.uuidString)")
    }

    private func toggleAppearance(_ status: TimerStatus) -> (String, String) {
        switch status {
        case .running: return ("Mettre en pause", "pause.fill")
        case .paused: return ("Reprendre", "play.fill")
        case .ready, .finished: return ("Démarrer", "play.fill")
        }
    }

    private func statusText(_ status: TimerStatus) -> String {
        let length = TimerPreset.shortDuration(seconds: preset.durationSeconds)
        switch status {
        case .ready: return "Prêt · \(length)"
        case .finished: return String(localized: "timer.alert.finished") + " · \(length)"
        case .running: return "En cours · \(length)"
        case .paused: return "En pause · \(length)"
        }
    }

    private func statusLine(_ status: TimerStatus, alert: TimerAlertKind?) -> some View {
        Group {
            switch alert {
            case .advance(let seconds):
                Label {
                    Text("timer.alert.advance \(TimerPreset.shortDuration(seconds: seconds))")
                } icon: {
                    Image(systemName: "applewatch.radiowaves.left.and.right")
                }
                .foregroundStyle(WatchTheme.accent)
                .fontWeight(.semibold)
            case .expiry:
                Text("timer.alert.finished")
                    .foregroundStyle(WatchTheme.accent)
            case nil where status == .finished:
                // Kept until reset or restart, so a dimmed or reopened screen still shows the end.
                Label {
                    Text("timer.alert.finished")
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .foregroundStyle(WatchTheme.accent)
                .fontWeight(.semibold)
            case nil:
                HStack(spacing: Spacing.xsmall) {
                    Text(statusText(status))
                        .foregroundStyle(isRunning(status) ? WatchTheme.accent : WatchTheme.secondaryText)
                        .lineLimit(2)
                    if let advance = preset.advanceAlertSeconds {
                        Label(TimerPreset.shortDuration(seconds: advance),
                              systemImage: "applewatch.radiowaves.left.and.right")
                            .foregroundStyle(WatchTheme.secondaryText)
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                            .accessibilityLabel("Préalerte \(TimerPreset.shortDuration(seconds: advance)) avant la fin")
                    }
                }
            }
        }
        .font(.caption2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timer-status-\(preset.id.uuidString)")
    }

    private func progress(_ remaining: Duration) -> Double {
        let total = Double(preset.durationSeconds)
        return min(max((total - seconds(remaining)) / total, 0), 1)
    }

    private func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
