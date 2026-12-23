import Foundation

/// Adds that keep failing whose delete is queued: the push passes over them, with what can't be
/// sent before them, and sends the rest.
struct SetAside {
    /// The local ids of what's waiting: every change to one of these waits, in order.
    private var ids: Set<UUID> = []
    /// A workout is among them, and may hold an activity on the server until it's deleted.
    private var hasWorkout = false
    private var hasRoutine = false
    private(set) var next: Date?

    mutating func add(_ operation: OutboxOperation, until next: Date) {
        if let id = operation.adds { hold(id, operation) }
        self.next = earliest(with: next)
    }

    /// Whether this one waits too; what comes after and needs it then does as well.
    mutating func holds(_ operation: OutboxOperation) -> Bool {
        if let id = operation.deletes, ids.contains(id) { return true }
        switch operation {
        case let .addWorkout(id, fields, routine):
            guard (hasWorkout && fields.activityID != nil) || (routine.map(ids.contains) ?? false) else { return false }
            hold(id, operation)
            return true
        case let .updateWorkout(id, change):
            // Attached to an activity that may not be free yet. Which one the server has it at isn't
            // known for sure, so any waits: sent out of order it's refused, and undone.
            let attaches = change.changed.contains(.activityID) && change.fields.activityID != nil
            guard ids.contains(id) || (hasWorkout && attaches) else { return false }
            hold(id, operation)
            return true
        case let .addRoutine(id, _, workout):
            guard let workout, ids.contains(workout) else { return false }
            hold(id, operation)
            return true
        case let .updateRoutine(id, _):
            return ids.contains(id)
        case .setRotation:
            return hasRoutine  // it may name one
        default:
            return false
        }
    }

    func earliest(with date: Date) -> Date { next.map { min($0, date) } ?? date }

    private mutating func hold(_ id: UUID, _ operation: OutboxOperation) {
        ids.insert(id)
        hasWorkout = hasWorkout || operation.isWorkout
        hasRoutine = hasRoutine || operation.isRoutine
    }
}
