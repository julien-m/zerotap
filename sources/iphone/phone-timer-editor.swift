import SwiftUI

enum PhoneTimerEditorTarget: Identifiable {
    case new
    case edit(TimerPreset)

    var id: UUID? {
        if case .edit(let preset) = self { return preset.id }
        return nil
    }
}

struct PhoneTimerEditor: View {
    private static let defaultDuration = 60
    private static let defaultLead = 10

    let store: TimerStore
    let target: PhoneTimerEditorTarget

    @Environment(\.dismiss) private var dismiss
    @State private var draftID: UUID
    @State private var name: String
    @State private var minutes: Int
    @State private var seconds: Int
    @State private var preAlertEnabled: Bool
    @State private var leadMinutes: Int
    @State private var leadSeconds: Int
    @State private var showsLeadPicker = false
    @State private var saveFailed = false

    init(store: TimerStore, target: PhoneTimerEditorTarget) {
        self.store = store
        self.target = target
        let existing: TimerPreset? = if case .edit(let preset) = target { preset } else { nil }
        let duration = existing?.durationSeconds ?? Self.defaultDuration
        let lead = existing?.advanceAlertSeconds ?? min(Self.defaultLead, max(duration - 1, 1))
        _draftID = State(initialValue: existing?.id ?? UUID())
        let defaultName = String(localized: "phone.editor.default_name \(store.presets.count + 1)")
        _name = State(initialValue: existing?.name ?? defaultName)
        _minutes = State(initialValue: duration / 60)
        _seconds = State(initialValue: duration % 60)
        _preAlertEnabled = State(initialValue: existing?.advanceAlertSeconds != nil)
        _leadMinutes = State(initialValue: lead / 60)
        _leadSeconds = State(initialValue: lead % 60)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("phone.editor.name") {
                    TextField("phone.editor.name", text: $name)
                        .accessibilityIdentifier("editor-name-field")
                }
                Section("phone.editor.duration") {
                    TimeWheels(minutes: $minutes, seconds: $seconds, identifier: "editor-duration")
                }
                Section("phone.editor.alert") {
                    Toggle("phone.editor.vibrate", isOn: $preAlertEnabled)
                        .tint(PhoneTheme.accent)
                        .accessibilityIdentifier("editor-advance-toggle")
                    if preAlertEnabled {
                        DisclosureGroup(isExpanded: $showsLeadPicker) {
                            TimeWheels(minutes: $leadMinutes, seconds: $leadSeconds, identifier: "editor-advance")
                        } label: {
                            LabeledContent("phone.editor.lead") {
                                Text(TimerPreset.shortDuration(seconds: leadMinutes * 60 + leadSeconds))
                                    .monospacedDigit()
                            }
                        }
                        .accessibilityIdentifier("editor-advance-row")
                    }
                }
                if let validationMessage {
                    Section {
                        Text(validationMessage)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("editor-validation-label")
                    }
                }
                if let id = target.id {
                    Section {
                        Button(role: .destructive) {
                            store.delete(id)
                            dismiss()
                        } label: {
                            Label("phone.editor.delete", systemImage: "trash")
                        }
                        .accessibilityIdentifier("editor-delete-btn")
                    }
                }
            }
            .navigationTitle(target.id == nil ? Text("phone.editor.new") : Text("phone.editor.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("phone.editor.cancel", action: { dismiss() })
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("phone.editor.save", action: save)
                        .fontWeight(.semibold)
                        .disabled(readyToSave == nil)
                        .accessibilityIdentifier("editor-save-btn")
                }
            }
        }
        .tint(PhoneTheme.accent)
    }

    private var candidate: Result<TimerPreset, any Error> {
        Result {
            try TimerPreset(
                id: draftID,
                name: name,
                durationSeconds: minutes * 60 + seconds,
                advanceAlertSeconds: preAlertEnabled ? leadMinutes * 60 + leadSeconds : nil
            )
        }
    }

    private var readyToSave: TimerPreset? {
        try? candidate.get()
    }

    private var validationMessage: LocalizedStringKey? {
        if saveFailed { return "phone.editor.active_error" }
        guard case .failure(let error) = candidate else { return nil }
        switch error as? TimerPresetError {
        case .emptyName: return "phone.editor.name_required"
        case .nameTooLong(let maximum): return "phone.editor.name_limit \(maximum)"
        case .durationOutOfRange: return "phone.editor.duration_error"
        case .advanceOutOfRange: return "phone.editor.lead_error"
        case nil: return "phone.editor.active_error"
        }
    }

    private func save() {
        guard let preset = readyToSave else { return }
        do {
            try store.save(preset)
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}

private struct TimeWheels: View {
    @Binding var minutes: Int
    @Binding var seconds: Int
    let identifier: String

    var body: some View {
        HStack(spacing: 8) {
            wheel("phone.editor.minutes", value: $minutes, values: 0...TimerPreset.durationRange.upperBound / 60)
                .accessibilityIdentifier("\(identifier)-minutes")
            wheel("phone.editor.seconds", value: $seconds, values: 0...59)
                .accessibilityIdentifier("\(identifier)-seconds")
        }
        .frame(height: 144)
    }

    private func wheel(
        _ title: LocalizedStringKey,
        value: Binding<Int>,
        values: ClosedRange<Int>
    ) -> some View {
        VStack(spacing: 4) {
            Picker(title, selection: value) {
                ForEach(values, id: \.self) { number in
                    Text(number.formatted(.number.precision(.integerLength(2)))).tag(number)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .clipped()
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(PhoneTheme.supportingText)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }
}
