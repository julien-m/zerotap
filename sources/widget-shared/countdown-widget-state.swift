import Foundation

/// A read-only countdown snapshot for the watch app's WidgetKit extension.
struct CountdownWidgetState: Codable {
    static let group = "group.app.zerotap.ios"
    static let kind = "ZeroTapCountdown"
    static let url = URL(string: "zerotap-watch://timers")
    private static let key = "zerotap.widget-countdown.v1"

    let timerID: UUID?
    let name: String
    let deadline: Date?
    let pausedSeconds: Int?

    static func load(from defaults: UserDefaults? = UserDefaults(suiteName: group)) -> Self? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    /// Returns true only when the widget needs to reload its timeline.
    static func update(_ state: Self?, in defaults: UserDefaults) throws -> Bool {
        let previous = load(from: defaults)
        if let state {
            // Converting the monotonic deadline to wall time on each save introduces tiny rounding differences.
            if let previous, state.timerID == previous.timerID, state.name == previous.name,
               state.pausedSeconds == previous.pausedSeconds {
                if state.deadline == previous.deadline { return false }
                if let deadline = state.deadline, let previousDeadline = previous.deadline,
                   abs(deadline.timeIntervalSince(previousDeadline)) < 0.1 {
                    return false
                }
            }
            defaults.set(try JSONEncoder().encode(state), forKey: key)
        } else {
            guard defaults.object(forKey: key) != nil else { return false }
            defaults.removeObject(forKey: key)
        }
        return true
    }
}
