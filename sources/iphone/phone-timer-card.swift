import SwiftUI

struct PhoneTimerCard: View {
    let preset: TimerPreset
    let store: TimerStore
    let edit: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let phase = store.board.status(of: preset.id)
        TimelineView(.animation(
            minimumInterval: 0.1,
            paused: !isRunning(phase) || scenePhase != .active
        )) { _ in
            let now = ContinuousClock.now
            let status = store.board.status(of: preset.id, at: now)
            let remaining = store.board.remaining(of: preset.id, at: now)
            let alert = store.visibleAlert.flatMap { $0.presetID == preset.id ? $0.kind : nil }
            card(status: status, remaining: remaining, alert: alert)
        }
    }

    private func card(status: TimerStatus, remaining: Duration, alert: TimerAlertKind?) -> some View {
        let running = isRunning(status)
        let accented = running || alert != nil
        let shape = RoundedRectangle(cornerRadius: 22)
        let countdown = TimerPreset.display(remaining)
        let contentLayout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 8))

        return VStack(spacing: 0) {
            contentLayout {
                if store.board.activePresetID == preset.id {
                    // A locked preset must keep the same contrast as an editable one.
                    readout(countdown, status: status, alert: alert)
                } else {
                    Button(action: edit) {
                        readout(countdown, status: status, alert: alert)
                    }
                    .accessibilityLabel(preset.name)
                    .accessibilityValue(countdown)
                    .accessibilityHint("phone.timer.edit.hint")
                    .accessibilityIdentifier("timer-readout-\(preset.id.uuidString)")
                }

                HStack(spacing: 8) {
                    playbackButton(status)
                    resetButton(status)
                }
                .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : nil, alignment: .trailing)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .frame(minHeight: 109)

            progressBar(remaining: remaining)
        }
        .buttonStyle(.plain)
        .background {
            PhoneTheme.card
            if alert != nil { PhoneTheme.accent.opacity(0.12) }
        }
        .clipShape(shape)
        .overlay {
            if accented {
                shape.strokeBorder(PhoneTheme.accent, lineWidth: alert == nil ? 1 : 2)
                    .allowsHitTesting(false)
            }
        }
    }

    private func progressBar(remaining: Duration) -> some View {
        GeometryReader { proxy in
            let components = remaining.components
            let secondsLeft = Double(components.seconds) + Double(components.attoseconds) / 1e18
            let progress = min(max(1 - secondsLeft / Double(preset.durationSeconds), 0), 1)
            ZStack(alignment: .leading) {
                PhoneTheme.progressTrack
                PhoneTheme.accent.frame(width: proxy.size.width * progress)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func readout(_ countdown: String, status: TimerStatus, alert: TimerAlertKind?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(preset.name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(PhoneTheme.supportingText)
                .lineLimit(textSize.isAccessibilitySize ? nil : 1)
            Text(countdown)
                .font(.system(size: 44, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(isRunning(status) ? PhoneTheme.accent : .white)
            statusLine(status, alert: alert)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func playbackButton(_ status: TimerStatus) -> some View {
        let running = isRunning(status)
        return Button {
            store.toggle(preset.id)
        } label: {
            Image(systemName: running ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(PhoneTheme.control, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(playbackLabel(status))
        .accessibilityIdentifier("timer-toggle-\(preset.id.uuidString)")
    }

    private func resetButton(_ status: TimerStatus) -> some View {
        let active = store.board.activePresetID == preset.id
        return Button {
            store.reset(preset.id)
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(active ? .black : PhoneTheme.accent)
                .frame(width: 52, height: 52)
                .background(PhoneTheme.accent.opacity(active ? 1 : 0.18), in: Circle())
        }
        .accessibilityLabel(isRunning(status)
            ? Text("phone.timer.restart \(preset.name)")
            : Text("phone.timer.reset \(preset.name)"))
        .accessibilityIdentifier("timer-reset-\(preset.id.uuidString)")
    }

    private func statusLine(_ status: TimerStatus, alert: TimerAlertKind?) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            switch alert {
            case .advance(let seconds):
                Text("timer.alert.advance \(TimerPreset.shortDuration(seconds: seconds))")
                    .foregroundStyle(PhoneTheme.accent)
            case .expiry:
                Text("timer.alert.finished")
                    .foregroundStyle(PhoneTheme.accent)
            case nil:
                Text(statusTitle(status))
                    .foregroundStyle(isRunning(status) ? PhoneTheme.accent : PhoneTheme.supportingText)
                if let lead = preset.advanceAlertSeconds {
                    Label(TimerPreset.shortDuration(seconds: lead), systemImage: "iphone.radiowaves.left.and.right")
                        .foregroundStyle(PhoneTheme.supportingText)
                }
            }
        }
        .font(.footnote.weight(.medium))
        .lineLimit(textSize.isAccessibilitySize ? nil : 1)
    }

    private func statusTitle(_ status: TimerStatus) -> LocalizedStringKey {
        let duration = TimerPreset.shortDuration(seconds: preset.durationSeconds)
        switch status {
        case .running: return "phone.timer.running \(duration)"
        case .paused: return "phone.timer.paused \(duration)"
        case .ready, .finished: return "phone.timer.ready \(duration)"
        }
    }

    private func playbackLabel(_ status: TimerStatus) -> Text {
        switch status {
        case .running: Text("phone.timer.pause \(preset.name)")
        case .paused: Text("phone.timer.resume \(preset.name)")
        case .ready, .finished: Text("phone.timer.start \(preset.name)")
        }
    }

    private func isRunning(_ status: TimerStatus) -> Bool {
        if case .running = status { return true }
        return false
    }
}
