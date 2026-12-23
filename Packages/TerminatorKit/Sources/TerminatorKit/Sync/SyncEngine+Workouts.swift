import Foundation

// Workouts: the latest are read as their screen opens and older ones as it scrolls (`/changes`
// doesn't list them), and they're changed through the outbox.
extension SyncEngine {
    /// `fromRoutine`: the local id of the routine it's logged from.
    @discardableResult
    public func addWorkout(_ fields: WorkoutFields, localID: UUID = UUID(), fromRoutine routineID: UUID? = nil) async throws -> UUID {
        let id = try await store.addWorkout(
            fields, localID: localID, fromRoutine: routineID, serverTimeZone: try await serverTimeZone()
        )
        kick()
        return id
    }

    /// `old`: what the form opened with, so only what was edited in it changes.
    public func updateWorkout(_ localID: UUID, from old: WorkoutFields, to new: WorkoutFields) async throws {
        try await store.updateWorkout(localID, from: old, to: new, serverTimeZone: try await serverTimeZone())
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
        try await readServerTimeZone()
    }

    /// By day, so one added or deleted meanwhile doesn't move the rest: from the last day read
    /// back, that day again since it may not have been whole.
    func pullOlderWorkouts() async throws {
        guard let day = screenReads.workoutsReadTo else { return }
        for _ in 0..<3 {
            if let read = try await workoutsReadOnce(from: day) {
                return try await keepWorkouts(read.items, upTo: day, total: read.total)
            }
        }
        throw APIError.transport("The workouts changed while they were being read. Try again.")
    }

    /// More than a page in one day is read on to the end of it, by number: one added or deleted
    /// meanwhile moves the rest, and one missed would be deleted here. So, as for exercises, each
    /// page begins with the last of the one before. Nil when they moved.
    private func workoutsReadOnce(from day: DayKey) async throws -> WorkoutListDTO? {
        var read = try await api.send(API.workouts(last: day, limit: limits.workoutPageSize))
        while read.items.count < read.total, let last = read.items.last, last.fields.doneOn == day {
            try Task.checkCancellation()
            let page = try await api.send(
                API.workouts(last: day, limit: max(limits.workoutPageSize, 2), offset: read.items.count - 1)
            )
            guard page.total == read.total, page.items.first == last, page.items.count > 1 else { return nil }
            read.items += page.items.dropFirst()
        }
        return Set(read.items.map(\.id)).count == read.items.count ? read : nil
    }

    private func keepWorkouts(_ items: [WorkoutDTO], upTo day: DayKey?, total: Int) async throws {
        try Task.checkCancellation()
        let isLast = items.isEmpty || items.count >= total
        try await store.applyWorkouts(items, upTo: day, isLast: isLast)
        screenReads.workoutsReadTo = isLast ? nil : items.last?.fields.doneOn
        try await sendWhatReadingQueued()
    }

    /// Reading can queue a change (one given up on turns out to be stored), and this sync has
    /// sent its queue already.
    private func sendWhatReadingQueued() async throws {
        if try await store.pendingCount() > 0 { kick() }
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
        try await sendWhatReadingQueued()
        if try await serverTimeZone() == nil { try await readServerTimeZone() }
    }

    // MARK: Today

    /// The server's own time zone as last read, which an account without one goes by; nil: not
    /// read yet. Kept beside the `/changes` cursor, and forgotten with it.
    nonisolated public func serverTimeZone(server: URL, user: UUID) -> String? {
        cursors.cursor(ChangesCursors.serverTimeZoneName, server: server, user: user)
    }

    func serverTimeZone() async throws -> String? {
        try await account().flatMap { serverTimeZone(server: $0.0, user: $0.1) }
    }

    /// `GET /home` without a `tz` answers in it. Only for an account that needs it, and quietly:
    /// the workouts have been read, and until it's known the phone's is used.
    private func readServerTimeZone() async throws {
        guard try await store.accountTimeZone() == nil, let (server, user) = try await account() else { return }
        let home = try? await api.send(API.home(timeZone: nil))
        try Task.checkCancellation()
        if let home { cursors.set(home.timeZone, name: ChangesCursors.serverTimeZoneName, server: server, user: user) }
    }

    func sendWorkout(_ operation: OutboxOperation) async throws -> OperationOutcome {
        switch operation {
        case let .addWorkout(localID, fields, routine):
            let sent = try await store.workoutToSend(fields)
            var routineID: UUID?
            if let routine { routineID = try await store.routineRemoteID(routine) }
            return .workoutSaved(
                localID: localID, try await api.send(API.addWorkout(sent, routineID: routineID, clientID: localID))
            )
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
