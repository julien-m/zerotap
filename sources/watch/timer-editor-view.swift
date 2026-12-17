import SwiftUI

/// Creates or edits a reusable timer: name, duration and one optional haptic pre-alert.
///
/// The pre-alert must fall strictly between zero and the duration; Save stays disabled
/// and the reason is shown next to the setting while that is not the case.
struct TimerEditorView: View {
    private static let defaultAdvanceSeconds = 10

    let store: TimerStore
    let target: TimerEditorTarget

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var minutes: Int
    @State private var seconds: Int
    @State private var isAdvanceEnabled: Bool
    @State private var advanceMinutes: Int
    @State private var advanceSeconds: Int
    @State private var saveError: String?
    @State private var pickerField: PickerField?

    /// The time value a dedicated picker page edits, so Crown wheels never sit in the form's scroll view.
    private enum PickerField: Hashable, Identifiable {
        case duration
        case advance

        var id: Self { self }
    }

    init(store: TimerStore, target: TimerEditorTarget) {
        self.store = store
        self.target = target
        let existing: TimerPreset? = if case .existing(let id) = target { store.board.preset(id) } else { nil }
        let duration = existing?.durationSeconds ?? 60
        let advance = existing?.advanceAlertSeconds ?? min(Self.defaultAdvanceSeconds, max(duration - 1, 1))
        _name = State(initialValue: existing?.name ?? "Minuteur \(store.presets.count + 1)")
        _minutes = State(initialValue: duration / 60)
        _seconds = State(initialValue: duration % 60)
        _isAdvanceEnabled = State(initialValue: existing?.advanceAlertSeconds != nil)
        _advanceMinutes = State(initialValue: advance / 60)
        _advanceSeconds = State(initialValue: advance % 60)
    }

    private var presetID: UUID? {
        if case .existing(let id) = target { return id }
        return nil
    }

    private var candidate: Result<TimerPreset, TimerPresetError> {
        Result {
            try TimerPreset(
                id: presetID ?? UUID(),
                name: name,
                durationSeconds: minutes * 60 + seconds,
                advanceAlertSeconds: isAdvanceEnabled ? advanceMinutes * 60 + advanceSeconds : nil
            )
        }.mapError { $0 as? TimerPresetError ?? .emptyName }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.base) {
                nameSection
                durationSection
                advanceSection
                actionsSection
            }
        }
        .navigationTitle(presetID == nil ? "Nouveau" : "Modifier")
        .navigationDestination(item: $pickerField) { field in
            switch field {
            case .duration:
                MinuteSecondPicker(title: "Durée", minutes: $minutes, seconds: $seconds, identifier: "editor-duration")
            case .advance:
                MinuteSecondPicker(title: "Avant la fin", minutes: $advanceMinutes, seconds: $advanceSeconds,
                                   identifier: "editor-advance")
            }
        }
    }

    private var nameSection: some View {
        TextField("Nom", text: $name)
            .textContentType(nil)
            .accessibilityLabel("Nom du minuteur")
            .accessibilityIdentifier("editor-name-field")
    }

    private var durationSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xsmall) {
            ValueRow(title: "Durée", value: minutes * 60 + seconds, identifier: "editor-duration-row") {
                pickerField = .duration
            }
            if case .failure(.durationOutOfRange) = candidate {
                validationText("Choisissez une durée d’au moins 1 s.")
            }
        }
    }

    private var advanceSection: some View {
        VStack(alignment: .leading, spacing: Spacing.xsmall) {
            Toggle("Préalerte par vibration", isOn: $isAdvanceEnabled)
                .accessibilityIdentifier("editor-advance-toggle")
            if isAdvanceEnabled {
                ValueRow(title: "Avant la fin", value: advanceMinutes * 60 + advanceSeconds,
                         identifier: "editor-advance-row") {
                    pickerField = .advance
                }
                if case .failure(.advanceOutOfRange) = candidate {
                    validationText("La préalerte doit être plus courte que la durée et supérieure à 0 s.")
                } else {
                    Text("Entre 1 s et la durée moins 1 s.")
                        .font(.caption2)
                        .foregroundStyle(WatchTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var actionsSection: some View {
        VStack(spacing: Spacing.small) {
            if case .failure(.emptyName) = candidate {
                validationText("Donnez un nom au minuteur.")
            }
            if case .failure(.nameTooLong(let maximum)) = candidate {
                validationText("Nom trop long : \(maximum) caractères maximum.")
            }
            if let saveError {
                validationText(saveError)
            }
            Button(action: save) {
                Label("Enregistrer", systemImage: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: WatchTheme.minimumTarget)
                    .background(isValid ? WatchTheme.accent : WatchTheme.control, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!isValid)
            .accessibilityIdentifier("editor-save-btn")

            if let presetID {
                Button(role: .destructive) {
                    store.delete(presetID)
                    dismiss()
                } label: {
                    Label("Supprimer", systemImage: "trash")
                        .frame(maxWidth: .infinity, minHeight: WatchTheme.minimumTarget)
                }
                .accessibilityIdentifier("editor-delete-btn")
            }
        }
    }

    private var isValid: Bool {
        if case .success = candidate { return true }
        return false
    }

    private func validationText(_ message: String) -> some View {
        Text(message)
            .font(.caption2)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("editor-validation-label")
    }

    private func save() {
        guard case .success(let preset) = candidate else { return }
        do {
            try store.save(preset)
            dismiss()
        } catch {
            saveError = "Réinitialisez ce minuteur avant de le modifier."
        }
    }
}

/// A tappable form row showing a configured time; opens its dedicated picker page.
private struct ValueRow: View {
    let title: String
    let value: Int
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.small) {
                Text(title)
                    .foregroundStyle(WatchTheme.secondaryText)
                Spacer(minLength: Spacing.xsmall)
                Text(TimerPreset.shortDuration(seconds: value))
                    .monospacedDigit()
                    .fontWeight(.semibold)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WatchTheme.secondaryText)
                    .accessibilityHidden(true)
            }
            .font(.footnote)
            .padding(.horizontal, Spacing.medium)
            .frame(maxWidth: .infinity, minHeight: WatchTheme.minimumTarget)
            .background(WatchTheme.surface, in: RoundedRectangle(cornerRadius: WatchTheme.cardRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(TimerPreset.shortDuration(seconds: value))
        .accessibilityHint("Ouvre le sélecteur minutes et secondes")
        .accessibilityIdentifier(identifier)
    }
}

/// Dedicated page with two Digital Crown wheels for minutes (0–99) and seconds (0–59).
/// Values apply as they change; Back or OK returns to the form.
private struct MinuteSecondPicker: View {
    let title: String
    @Binding var minutes: Int
    @Binding var seconds: Int
    let identifier: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: Spacing.small) {
            HStack(alignment: .center, spacing: Spacing.xsmall) {
                Picker("min", selection: $minutes) {
                    ForEach(0..<100, id: \.self) { Text(String(format: "%02d", $0)).monospacedDigit().tag($0) }
                }
                .accessibilityLabel("Minutes")
                .accessibilityIdentifier("\(identifier)-minutes")
                Text(":").font(.title3.weight(.semibold)).accessibilityHidden(true)
                Picker("s", selection: $seconds) {
                    ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).monospacedDigit().tag($0) }
                }
                .accessibilityLabel("Secondes")
                .accessibilityIdentifier("\(identifier)-seconds")
            }
            .pickerStyle(.wheel)
            .frame(maxHeight: .infinity)

            Button {
                dismiss()
            } label: {
                Label("OK", systemImage: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, Spacing.base)
                    .frame(minHeight: WatchTheme.compactControl)
                    .background(WatchTheme.accent, in: Capsule())
                    .frame(minHeight: WatchTheme.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(identifier)-done-btn")
        }
        .navigationTitle(title)
    }
}
