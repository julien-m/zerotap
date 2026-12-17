import Foundation

/// Marks which pending hand-over to the notification center is still wanted.
///
/// ZeroTap has one timer slot, so one ticket is current at a time. Replace and cancel update it
/// when they are called, before any wait. A hand-over that waited (for instance on the permission
/// prompt) submits only if its ticket is still current, so an alert of a run cancelled or replaced
/// meanwhile never reaches the system.
struct AlertSubmissionSlot: Sendable {
    struct Ticket: Equatable, Sendable {
        let presetID: UUID
        let revision: Int
    }

    private var current: Ticket?
    private var revision = 0

    /// A new run of `presetID` supersedes every earlier hand-over, whatever its timer.
    mutating func replace(presetID: UUID) -> Ticket {
        issue(for: presetID)
    }

    /// Only a cancel of the same timer invalidates its hand-over; another timer keeps its alerts.
    mutating func cancel(presetID: UUID) {
        if current?.presetID == presetID { current = nil }
    }

    /// Reconciliation keeps the ticket of a replace of the active timer, so it never supersedes
    /// that replace or its pending authorization. A restored run gets its own ticket, which a
    /// later cancel of that timer can invalidate.
    mutating func reconcile(activePresetID: UUID?) -> Ticket? {
        guard let activePresetID else { return nil }
        if let current, current.presetID == activePresetID { return current }
        return issue(for: activePresetID)
    }

    func allowsSubmission(_ ticket: Ticket?) -> Bool {
        ticket != nil && ticket == current
    }

    private mutating func issue(for presetID: UUID) -> Ticket {
        revision &+= 1
        let ticket = Ticket(presetID: presetID, revision: revision)
        current = ticket
        return ticket
    }
}
