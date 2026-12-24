import Foundation

/// How far back the workouts have been read. Those kept from before that (an activity's, one a
/// sync brought) may have others around them that haven't been.
enum WorkoutsRead: Equatable, Sendable {
    /// Every one after this day, and maybe not all of its own.
    case backTo(DayKey)
    case all

    init?(kept: String) {
        if kept == Self.all.kept { self = .all } else if let day = DayKey(rawValue: kept) { self = .backTo(day) } else { return nil }
    }

    var kept: String {
        switch self {
        case let .backTo(day): day.rawValue
        case .all: "all"
        }
    }
}

// Workouts: a sync brings the latest and then what changed (`/changes`), older ones are read as
// their list scrolls, and they're changed through the outbox.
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

    /// Reads the latest page again; returns whether there are older ones to read.
    @discardableResult
    public func refreshWorkouts() async throws -> Bool {
        try await startRead(.latestWorkouts).value
        return try await hasOlderWorkouts()
    }

    /// Reads the latest page if no sync has yet; returns whether there are older ones to read.
    public func readWorkoutsIfMissing() async throws -> Bool {
        if try await workoutsRead() == nil { return try await refreshWorkouts() }
        return try await hasOlderWorkouts()
    }

    /// Has a screen look at what's cached, and again once the workouts are first read, if they weren't
    /// before it looked: by this, or by another screen meanwhile.
    public func lookAtWorkouts(_ look: @MainActor @Sendable () async -> Void) async {
        let wereRead = (try? await workoutsRead()) != nil
        await look()
        if wereRead { return }
        _ = try? await readWorkoutsIfMissing()
        if (try? await workoutsRead()) != nil { await look() }
    }

    /// Reads the page after what's been read; returns whether there are more.
    @discardableResult
    public func loadOlderWorkouts() async throws -> Bool {
        try await startRead(.olderWorkouts).value
        return try await hasOlderWorkouts()
    }

    public func refreshWorkout(ofActivity id: UUID) async throws {
        try await startRead(.workoutOfActivity(id)).value
    }

    /// Reads an activity's, unless every workout has been read: a sync keeps those up to date.
    public func readWorkoutIfMissing(ofActivity id: UUID) async throws {
        if try await workoutsRead() != .all { try await refreshWorkout(ofActivity: id) }
    }

    func hasOlderWorkouts() async throws -> Bool {
        if case .backTo = try await workoutsRead() { true } else { false }
    }

    static let workoutsReadName = "workoutsRead"

    /// Kept beside the `/changes` cursor, and forgotten with it; nil: none have been read.
    func workoutsRead() async throws -> WorkoutsRead? {
        guard let (server, user) = try await account() else { return screenReads.workoutsRead }
        return cursors.cursor(Self.workoutsReadName, server: server, user: user).flatMap(WorkoutsRead.init(kept:))
    }

    private func keepWorkoutsRead(_ read: WorkoutsRead?) async throws {
        guard let (server, user) = try await account() else { return screenReads.workoutsRead = read }
        cursors.set(read?.kept, name: Self.workoutsReadName, server: server, user: user)
    }

    /// Returns the ids of those read, as the next one does.
    @discardableResult
    func pullLatestWorkouts(keepsMissing: Bool = false) async throws -> Set<UUID> {
        let page = try await api.send(API.workouts(limit: limits.workoutPageSize))
        try await keepWorkouts(page.items, upTo: nil, isLast: page.nextCursor == nil, keepsMissing: keepsMissing)
        try await readServerTimeZone()
        return Set(page.items.map(\.id))
    }

    /// From the last day read back, that day again and to its end, since it may not have been whole.
    @discardableResult
    func pullOlderWorkouts(keepsMissing: Bool = false) async throws -> Set<UUID> {
        // Forgotten since the list asked (a refused change): from the start again.
        guard let read = try await workoutsRead() else { return try await pullLatestWorkouts(keepsMissing: keepsMissing) }
        guard case let .backTo(day) = read else { return [] }
        var page = try await api.send(API.workouts(last: day, limit: limits.workoutPageSize))
        var items = page.items
        while let cursor = page.nextCursor, items.last?.fields.doneOn == day {
            try Task.checkCancellation()
            page = try await api.send(API.workouts(last: day, limit: limits.workoutPageSize, cursor: cursor))
            items += page.items
        }
        try await keepWorkouts(items.keepingLast(), upTo: day, isLast: page.nextCursor == nil, keepsMissing: keepsMissing)
        return Set(items.map(\.id))
    }

    /// After a `reset`, or when `/changes` says more changed than it sends: neither says which of
    /// those kept here were deleted or changed. So the latest, then on past the oldest one kept that
    /// hasn't been read again, also one a sync or an activity's page brought from before the rest.
    /// No further, or each time would keep a page more.
    ///
    /// One that wasn't where it was may have been deleted, or moved to a day further back, long
    /// ago too: `/changes` won't say, so each is asked for. When that's many, the rest of the list
    /// is read instead, and tells. One moved while this reads is in the next `/changes`, as its
    /// cursor is from before this.
    func pullWorkoutsAgain() async throws {
        var unseen = try await store.syncedWorkoutIDs()
        unseen.subtract(try await pullLatestWorkouts(keepsMissing: true))
        while case let .backTo(day) = try await workoutsRead() {
            let older = try await store.syncedWorkoutIDs(upTo: day)
            if unseen.isDisjoint(with: older), unseen.count <= Self.mostWorkoutsAskedFor { break }
            try Task.checkCancellation()
            unseen.subtract(try await pullOlderWorkouts(keepsMissing: true))
        }
        let isWhole = try await !hasOlderWorkouts()
        for id in unseen {
            var item: WorkoutDTO?
            if !isWhole {
                do { item = try await api.send(API.workout(id)) } catch APIError.http(status: 404, _) {}
            }
            try Task.checkCancellation()
            try await store.applyWorkout(id, item)
        }
    }

    static let mostWorkoutsAskedFor = 20

    private func keepWorkouts(_ items: [WorkoutDTO], upTo day: DayKey?, isLast: Bool, keepsMissing: Bool) async throws {
        try Task.checkCancellation()
        try await sendingWhatItQueues {
            try await store.applyWorkouts(items, upTo: day, isLast: isLast, keepsMissing: keepsMissing)
        }
        try await keepWorkoutsRead(isLast ? .all : items.last.map { .backTo($0.fields.doneOn) })
    }

    /// Storing can queue a change (one given up on turns out to be on the server), and this sync
    /// has sent its queue already.
    func sendingWhatItQueues<Result: Sendable>(_ storing: () async throws -> Result) async throws -> Result {
        let before = try await store.pendingCount()
        let result = try await storing()
        if try await store.pendingCount() > before { kick() }
        return result
    }

    func pullWorkout(ofActivity activityID: UUID) async throws {
        let page = try await api.send(API.workouts(activityID: activityID, limit: 1))
        try Task.checkCancellation()
        for id in try await sendingWhatItQueues({ try await store.applyWorkouts(page.items, ofActivity: activityID) }) {
            var item: WorkoutDTO?
            do { item = try await api.send(API.workout(id)) } catch APIError.http(status: 404, _) {}
            try Task.checkCancellation()
            try await store.applyWorkout(id, item)
        }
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
