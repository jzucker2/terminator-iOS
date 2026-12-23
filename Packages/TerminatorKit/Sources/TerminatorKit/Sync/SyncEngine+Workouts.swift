import Foundation

// Workouts: the latest are read as their screen opens and older ones as it scrolls (`/changes`
// doesn't list them), and they're changed through the outbox.
extension SyncEngine {
    @discardableResult
    public func addWorkout(_ fields: WorkoutFields, localID: UUID = UUID()) async throws -> UUID {
        let id = try await store.addWorkout(fields, localID: localID)
        kick()
        return id
    }

    /// `old`: what the form opened with, so only what was edited in it changes.
    public func updateWorkout(_ localID: UUID, from old: WorkoutFields, to new: WorkoutFields) async throws {
        try await store.updateWorkout(localID, from: old, to: new)
        kick()
    }

    public func deleteWorkout(_ localID: UUID) async throws {
        try await store.deleteWorkout(localID)
        kick()
    }

    /// Reads the latest page; returns whether there are older ones to read.
    @discardableResult
    public func refreshWorkouts() async throws -> Bool {
        try await startRead(.latestWorkouts).value
        return screenReads.workoutsReadTo != nil
    }

    /// Reads the page after what's been read; returns whether there are more.
    @discardableResult
    public func loadOlderWorkouts() async throws -> Bool {
        try await startRead(.olderWorkouts).value
        return screenReads.workoutsReadTo != nil
    }

    public func refreshWorkout(ofActivity id: UUID) async throws {
        try await startRead(.workoutOfActivity(id)).value
    }

    func pullLatestWorkouts() async throws {
        let page = try await api.send(API.workouts(limit: limits.workoutPageSize))
        try await keepWorkouts(page.items, upTo: nil, total: page.total)
    }

    /// By day, so one added or deleted meanwhile doesn't move the rest: from the last day read
    /// back, that day again since it may not have been whole.
    func pullOlderWorkouts() async throws {
        guard let day = screenReads.workoutsReadTo else { return }
        var items: [WorkoutDTO] = []
        var total = 0
        repeat {  // more than a page in one day: on to the end of it
            let page = try await api.send(API.workouts(last: day, limit: limits.workoutPageSize, offset: items.count))
            try Task.checkCancellation()
            total = page.total
            items += page.items
            if page.items.isEmpty { break }
        } while items.count < total && items.last?.fields.doneOn == day
        try await keepWorkouts(items, upTo: day, total: total)
    }

    private func keepWorkouts(_ items: [WorkoutDTO], upTo day: DayKey?, total: Int) async throws {
        try Task.checkCancellation()
        let isLast = items.isEmpty || items.count >= total
        try await store.applyWorkouts(items, upTo: day, isLast: isLast)
        screenReads.workoutsReadTo = isLast ? nil : items.last?.fields.doneOn
    }

    func pullWorkout(ofActivity activityID: UUID) async throws {
        let page = try await api.send(API.workouts(activityID: activityID, limit: 1))
        try Task.checkCancellation()
        for id in try await store.applyWorkouts(page.items, ofActivity: activityID) {
            var item: WorkoutDTO?
            do { item = try await api.send(API.workout(id)) } catch APIError.http(status: 404, _) {}
            try Task.checkCancellation()
            try await store.applyWorkout(id, item)
        }
    }

    func sendWorkout(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .addWorkout(localID, fields):
            let sent = try await store.workoutToSend(fields)
            return .workoutSaved(localID: localID, try await api.send(API.addWorkout(sent, clientID: localID)))
        case let .updateWorkout(localID, change):
            guard let remote = try await store.workoutRemoteID(localID) else { return .skipped }
            var sent = change
            sent.fields = try await store.workoutToSend(change.fields)
            return .workoutSaved(localID: localID, try await api.send(API.updateWorkout(remote, sent)))
        case let .deleteWorkout(localID):
            if let remote = try await store.workoutRemoteID(localID) {
                do { _ = try await api.send(API.deleteWorkout(remote)) } catch APIError.http(status: 404, _) {}
            }
            return .workoutDeleted(localID: localID)
        default:
            return .skipped  // not a workout: `send` passes only these here
        }
    }
}
