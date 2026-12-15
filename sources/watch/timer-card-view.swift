import SwiftUI

/// One reusable timer: remaining time, status, independent reset and start/pause.
///
/// Starting another timer replaces the current run. Accent text and a border mark the running timer.
struct TimerCard: View {
    let preset: TimerPreset
    let store: TimerStore
    let isLive: Bool
    let isLuminanceReduced: Bool
    let onEdit: () -> Void

    var body: some View {
        let status = store.board.status(of: preset.id)
        let running = isRunning(status)
        TimelineView(.animation(
            minimumInterval: isLuminanceReduced ? 1 : 0.25,
            // Keep counting at 1 Hz in Always On (inactive, reduced luminance).
            paused: !running || (!isLive && !isLuminanceReduced)
        )) { _ in
            let now = ContinuousClock.now
            let remaining = store.board.remaining(of: preset.id, at: now)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    Button(action: onEdit) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(preset.name)
                                .font(.footnote)
                                .foregroundStyle(WatchTheme.secondaryText)
                                .lineLimit(2)
                            Text(TimerPreset.display(remaining))
                                .font(.system(size: 32, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(running ? WatchTheme.accent : .white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .layoutPriority(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isActive)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(preset.name)
                    .accessibilityValue("\(TimerPreset.display(remaining)), \(statusText(status))")
                    .accessibilityHint(isActive ? "Réinitialisez pour modifier" : "Modifier le minuteur")
                    .accessibilityIdentifier("timer-card-\(preset.id.uuidString)")

                    HStack(spacing: Spacing.xs) {
                        resetButton
                        toggleButton(status)
                    }
                }
                statusLine(status)
                if isActive {
                    ProgressView(value: progress(remaining))
                        .tint(WatchTheme.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(Spacing.md)
            .background(WatchTheme.surface, in: RoundedRectangle(cornerRadius: WatchTheme.cardRadius))
            .overlay {
                if running {
                    RoundedRectangle(cornerRadius: WatchTheme.cardRadius)
                        .strokeBorder(WatchTheme.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private var isActive: Bool { store.board.activePresetID == preset.id }

    private func isRunning(_ status: TimerStatus) -> Bool {
        if case .running = status { return true }
        return false
    }

    private var resetButton: some View {
        Button {
            store.reset(preset.id)
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.footnote.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(WatchTheme.control, in: Circle())
                .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Réinitialiser \(preset.name)")
        .accessibilityHint("Rétablit la durée initiale. Un minuteur en cours continue de décompter.")
        .accessibilityIdentifier("timer-reset-\(preset.id.uuidString)")
    }

    private func toggleButton(_ status: TimerStatus) -> some View {
        let (title, symbol) = toggleAppearance(status)
        return Button {
            store.toggle(preset.id)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.bold))
                .foregroundStyle(isRunning(status) ? .black : WatchTheme.accent)
                .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                .background(isRunning(status) ? WatchTheme.accent : WatchTheme.accentFill, in: Circle())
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
        case .running: return "En cours · \(length)"
        case .paused: return "En pause · \(length)"
        case .finished: return "Terminé"
        }
    }

    private func statusLine(_ status: TimerStatus) -> some View {
        HStack(spacing: Spacing.xs) {
            Text(statusText(status))
                .foregroundStyle(status == .finished || isRunning(status) ? WatchTheme.accent : WatchTheme.secondaryText)
                .lineLimit(2)
            if let advance = preset.advanceAlertSeconds {
                Label(TimerPreset.shortDuration(seconds: advance), systemImage: "applewatch.radiowaves.left.and.right")
                    .foregroundStyle(WatchTheme.secondaryText)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .accessibilityLabel("Préalerte \(TimerPreset.shortDuration(seconds: advance)) avant la fin")
            }
        }
        .font(.caption2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timer-status-\(preset.id.uuidString)")
    }

    private func progress(_ remaining: Duration) -> Double {
        let total = Double(preset.durationSeconds)
        let left = Double(remaining.components.seconds) + Double(remaining.components.attoseconds) / 1e18
        return min(max((total - left) / total, 0), 1)
    }
}
