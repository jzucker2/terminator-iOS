import Foundation

/// Adds that keep failing whose delete is queued: the push passes over them, with what can't be
/// sent before them, and sends the rest.
///
/// What waits is refused if it's sent out of order, and then undone here. So whatever comes later
/// waits too when it's about the same thing, needs something that's waiting, or could take away
/// what something waiting needs. When that isn't certain, it waits: only later, not lost.
struct SetAside {
    /// The local ids of what's waiting.
    private var ids: Set<UUID> = []
    /// Of the workouts and routines that what's waiting is copied from.
    private var sources: Set<UUID> = []
    /// A workout is waiting, and may have an activity on the server until it's sent.
    private var hasWorkout = false
    private var hasRoutine = false
    private var hasRotation = false
    /// Exercises are named in what's waiting: by their local ids or the server's, so not told apart.
    private var hasEntries = false
    private(set) var next: Date?

    /// Its delete is queued too, but a copy of it may be waiting, so what it needs must stay.
    mutating func add(_ operation: OutboxOperation, until next: Date) {
        if let id = operation.adds { hold(id, operation) }
        if let source = operation.source { sources.insert(source) }
        if !operation.entries.isEmpty { hasEntries = true }
        self.next = earliest(with: next)
    }

    /// Whether this one waits too; asked of each in the order they're queued in.
    mutating func holds(_ operation: OutboxOperation) -> Bool {
        guard isBehind(operation) else { return false }
        if let id = operation.trainingID ?? operation.deletes { hold(id, operation) }
        if let source = operation.source { sources.insert(source) }
        if !operation.entries.isEmpty { hasEntries = true }
        if case .setRotation = operation { hasRotation = true }
        return true
    }

    func earliest(with date: Date) -> Date { next.map { min($0, date) } ?? date }

    private func isBehind(_ operation: OutboxOperation) -> Bool {
        if let id = operation.trainingID ?? operation.deletes, ids.contains(id) || sources.contains(id) { return true }
        if let source = operation.source, ids.contains(source) { return true }
        if operation.entries.contains(where: { ids.contains($0.exerciseID) }) { return true }
        return switch operation {
        // Which activity the server has a waiting workout at isn't known for sure: any may be taken.
        case let .addWorkout(_, fields, _): hasWorkout && fields.activityID != nil
        case let .updateWorkout(_, change): hasWorkout && change.changed.contains(.activityID) && change.fields.activityID != nil
        case let .deleteExercise(_, undoes): hasEntries && !undoes
        case .deleteRoutine: hasRotation
        case .setRotation: hasRoutine  // it may name one
        default: false
        }
    }

    private mutating func hold(_ id: UUID, _ operation: OutboxOperation) {
        ids.insert(id)
        hasWorkout = hasWorkout || operation.isWorkout
        hasRoutine = hasRoutine || operation.isRoutine
    }
}

extension OutboxOperation {
    /// The local id of the exercise, workout or routine it's about.
    fileprivate var trainingID: UUID? {
        switch self {
        case let .addExercise(id, _, _), let .updateExercise(id, _), let .deleteExercise(id, _),
             let .addWorkout(id, _, _), let .updateWorkout(id, _), let .deleteWorkout(id),
             let .addRoutine(id, _, _), let .updateRoutine(id, _), let .deleteRoutine(id): id
        default: nil
        }
    }

    /// The local id of what the server copies it from.
    var source: UUID? {
        switch self {
        case let .addWorkout(_, _, routine): routine
        case let .addRoutine(_, _, workout): workout
        default: nil
        }
    }

    /// The exercises it sends.
    fileprivate var entries: [WorkoutEntry] {
        switch self {
        case let .addWorkout(_, fields, _): fields.entries
        case let .updateWorkout(_, change): change.changed.contains(.entries) ? change.fields.entries : []
        case let .addRoutine(_, fields, _): fields.entries
        case let .updateRoutine(_, change): change.changed.contains(.entries) ? change.fields.entries : []
        default: []
        }
    }
}
