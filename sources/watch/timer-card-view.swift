import SwiftUI

/// One reusable timer: remaining time, status, independent reset and start/pause.
///
/// When another timer holds the single active slot, the start control is disabled and the
/// status names the timer in progress; the board refuses the start as well.
struct TimerCard: View {
    let preset: TimerPreset
    let store: TimerStore
    let isLive: Bool
    let isLuminanceReduced: Bool
    let onEdit: () -> Void

    var body: some View {
        let status = store.board.status(of: preset.id)
        // Locked rows refresh too, so the slot frees on screen at the exact end of the other timer.
        TimelineView(.animation(
            minimumInterval: isLuminanceReduced ? 1 : 0.25,
            // Keep counting at 1 Hz in Always On (inactive, reduced luminance).
            paused: !(isRunning(status) || isWaitingForRunningTimer) || (!isLive && !isLuminanceReduced)
        )) { _ in
            let now = ContinuousClock.now
            let remaining = store.board.remaining(of: preset.id, at: now)
            let isLocked = !store.board.canStart(preset.id, at: now)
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
                                .foregroundStyle(isLocked ? WatchTheme.disabledText : .white)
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
                    .accessibilityValue("\(TimerPreset.display(remaining)), \(statusText(status, isLocked: isLocked))")
                    .accessibilityHint(isActive ? "Réinitialisez pour modifier" : "Modifier le minuteur")
                    .accessibilityIdentifier("timer-card-\(preset.id.uuidString)")

                    HStack(spacing: Spacing.xs) {
                        resetButton
                        toggleButton(status, isLocked: isLocked)
                    }
                }
                statusLine(status, isLocked: isLocked)
                if isActive {
                    ProgressView(value: progress(remaining))
                        .tint(WatchTheme.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(Spacing.md)
            .background(WatchTheme.surface, in: RoundedRectangle(cornerRadius: WatchTheme.cardRadius))
        }
    }

    private var isActive: Bool { store.board.activePresetID == preset.id }

    private var isWaitingForRunningTimer: Bool {
        guard let otherID = store.board.activePresetID, otherID != preset.id else { return false }
        return isRunning(store.board.status(of: otherID))
    }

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

    private func toggleButton(_ status: TimerStatus, isLocked: Bool) -> some View {
        let (title, symbol) = toggleAppearance(status)
        return Button {
            store.toggle(preset.id)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.bold))
                .foregroundStyle(isLocked ? WatchTheme.disabledText : WatchTheme.accent)
                .frame(width: WatchTheme.minimumTarget, height: WatchTheme.minimumTarget)
                .background(isLocked ? WatchTheme.control : WatchTheme.accentFill, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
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

    private func statusText(_ status: TimerStatus, isLocked: Bool) -> String {
        if isLocked, let otherID = store.board.activePresetID, let other = store.board.preset(otherID) {
            return "Attend · \(other.name) en cours"
        }
        let length = TimerPreset.shortDuration(seconds: preset.durationSeconds)
        switch status {
        case .ready: return "Prêt · \(length)"
        case .running: return "En cours · \(length)"
        case .paused: return "En pause · \(length)"
        case .finished: return "Terminé"
        }
    }

    private func statusLine(_ status: TimerStatus, isLocked: Bool) -> some View {
        HStack(spacing: Spacing.xs) {
            Text(statusText(status, isLocked: isLocked))
                .foregroundStyle(status == .finished ? WatchTheme.accent : WatchTheme.secondaryText)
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
