import Foundation

/// Reasons a reusable timer configuration is rejected before it reaches the board or storage.
enum TimerPresetError: Error, Equatable, Sendable {
    /// The name is empty after trimming whitespace.
    case emptyName
    /// The trimmed name is longer than `TimerPreset.maximumNameLength` characters.
    case nameTooLong(maximum: Int)
    /// The duration is outside `TimerPreset.durationRange` seconds.
    case durationOutOfRange(seconds: Int)
    /// The optional advance alert must be strictly between zero and the duration.
    case advanceOutOfRange(seconds: Int, durationSeconds: Int)
}

/// A reusable countdown, stored as a local preference on the device that created it.
///
/// Construction always validates, including when decoding stored data, so an invalid
/// combination (for example an advance alert at or after the end) cannot exist.
struct TimerPreset: Codable, Equatable, Identifiable, Sendable {
    static let maximumNameLength = 32
    /// One second up to 99:59, the largest value the two-digit minute picker can show.
    static let durationRange: ClosedRange<Int> = 1...5_999

    let id: UUID
    let name: String
    let durationSeconds: Int
    /// Seconds before the end at which an optional haptic pre-alert fires; `nil` disables it.
    let advanceAlertSeconds: Int?

    init(id: UUID = UUID(), name: String, durationSeconds: Int, advanceAlertSeconds: Int?) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TimerPresetError.emptyName }
        guard trimmed.count <= Self.maximumNameLength else {
            throw TimerPresetError.nameTooLong(maximum: Self.maximumNameLength)
        }
        guard Self.durationRange.contains(durationSeconds) else {
            throw TimerPresetError.durationOutOfRange(seconds: durationSeconds)
        }
        if let advance = advanceAlertSeconds, !(advance > 0 && advance < durationSeconds) {
            throw TimerPresetError.advanceOutOfRange(seconds: advance, durationSeconds: durationSeconds)
        }
        self.id = id
        self.name = trimmed
        self.durationSeconds = durationSeconds
        self.advanceAlertSeconds = advanceAlertSeconds
    }

    var duration: Duration { .seconds(durationSeconds) }
    var advanceAlert: Duration? { advanceAlertSeconds.map { .seconds($0) } }

    private enum CodingKeys: String, CodingKey {
        case id, name, durationSeconds, advanceAlertSeconds
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            durationSeconds: container.decode(Int.self, forKey: .durationSeconds),
            advanceAlertSeconds: container.decodeIfPresent(Int.self, forKey: .advanceAlertSeconds)
        )
    }

    /// Countdown text in whole seconds, rounded up so the display reaches 00:00 only at the end.
    static func display(_ remaining: Duration) -> String {
        let components = max(remaining, .zero).components
        let total = components.seconds + (components.attoseconds > 0 ? 1 : 0)
        let hours = total / 3_600
        let minutes = (total / 60) % 60
        let seconds = total % 60
        let short = String(format: "%02lld:%02lld", minutes, seconds)
        return hours > 0 ? String(format: "%lld:", hours) + short : short
    }

    /// Compact text for a configured length, such as "1:30" or "10 s".
    static func shortDuration(seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
