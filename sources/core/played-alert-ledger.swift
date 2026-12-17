import Foundation

/// Alerts already presented in the app, so a late system notification for the same run stays hidden.
///
/// Only alerts that the board still treats as current are kept. An obsolete alert is hidden by
/// its run number anyway, so the ledger holds at most the active run and one end per finished timer.
struct PlayedAlertLedger: Sendable {
    private struct Entry: Hashable, Sendable {
        let presetID: UUID
        let run: Int
        let isExpiry: Bool

        var kind: TimerAlertKind { isExpiry ? .expiry : .advance(seconds: 0) }
    }

    private var entries: Set<Entry> = []

    var count: Int { entries.count }

    func contains(presetID: UUID, run: Int, kind: TimerAlertKind) -> Bool {
        entries.contains(Entry(presetID: presetID, run: run, isExpiry: kind == .expiry))
    }

    /// Records an alert presented now; returns false if it was already presented.
    mutating func record(presetID: UUID, run: Int, kind: TimerAlertKind, on board: TimerBoard) -> Bool {
        prune(keepingCurrentOn: board)
        return entries.insert(Entry(presetID: presetID, run: run, isExpiry: kind == .expiry)).inserted
    }

    /// Drops alerts the board no longer treats as current; run numbers never become current again.
    mutating func prune(keepingCurrentOn board: TimerBoard) {
        entries = entries.filter { board.isCurrent(presetID: $0.presetID, run: $0.run, kind: $0.kind) }
    }
}
