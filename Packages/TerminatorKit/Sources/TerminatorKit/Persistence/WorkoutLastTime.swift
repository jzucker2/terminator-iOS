import Foundation
import SwiftData

/// The sets an exercise was last done with.
public struct LastSets: Equatable, Sendable {
    public var day: DayKey
    public var sets: [WorkoutSet]
}

/// What a lookup found, for the day it was asked for: another day's may be later than the day now chosen.
public struct LastSetsFound: Equatable, Sendable {
    var day: DayKey
    var sets: [UUID: LastSets]

    public init(day: DayKey, sets: [UUID: LastSets]) { (self.day, self.sets) = (day, sets) }

    /// None till that day's have been found.
    public func offered(on day: DayKey) -> [UUID: LastSets] { day == self.day ? sets : [:] }
}

/// A new workout's start from a past one.
public struct WorkoutAgain: Equatable, Sendable {
    /// The past one, as it is now.
    public var fields: WorkoutFields
    public var entries: [WorkoutEntry]
    /// Its exercises that can't be logged any more.
    public var leftOut: [String]
}

/// A workout to start another from.
public struct PastWorkout: Identifiable, Equatable, Sendable {
    /// Its local id.
    public var id: UUID
    public var fields: WorkoutFields
}

/// Starting a workout from one done before, from what's cached. Looking through them can take a while
/// (each is JSON to read), so views use those that take a container, which work off the main thread.
public enum WorkoutLastTime {
    /// How far back it looks: each workout is JSON to read, and the older one is, the less it says.
    static let workoutsLookedAt = 200

    /// The latest of each name, latest first, with an exercise that can be logged still.
    @concurrent public static func startable(in container: ModelContainer) async throws -> [PastWorkout] {
        try startable(in: ModelContext(container))
    }

    /// The latest sets of each of these exercises, by the ids given (local or the server's), done by
    /// `day` in another workout than `workoutID`. One done with no sets isn't told of.
    @concurrent public static func sets(
        of exerciseIDs: Set<UUID>, by day: DayKey, except workoutID: UUID? = nil, in container: ModelContainer
    ) async throws -> [UUID: LastSets] {
        try sets(of: exerciseIDs, by: day, except: workoutID, in: ModelContext(container))
    }

    static func startable(limit: Int = 10, in context: ModelContext) throws -> [PastWorkout] {
        let isThere = try exercisesThere(in: context)
        var latest = CachedWorkout.latestFirst
        latest.fetchLimit = workoutsLookedAt
        var titles: Set<String> = [], found: [PastWorkout] = []
        for workout in try context.fetch(latest) where found.count < limit {
            try Task.checkCancellation()
            let fields = workout.fields
            guard fields.entries.contains(where: isThere), titles.insert(fields.title.lowercased()).inserted else { continue }
            found.append(PastWorkout(id: workout.localID, fields: fields))
        }
        return found
    }

    /// From a workout as it is now, by its local id: a sync may have changed it since it was offered. Nil:
    /// it's gone.
    public static func again(_ id: UUID, in container: ModelContainer) throws -> WorkoutAgain? {
        let context = ModelContext(container)  // a view's may not have what was just saved yet
        let deleted = SyncState.pendingDelete.rawValue
        let found = try context.fetch(FetchDescriptor<CachedWorkout>(
            predicate: #Predicate { $0.localID == id && $0.syncStateRaw != deleted }
        ))
        guard let fields = found.first?.fields else { return nil }
        let (entries, leftOut) = try again(fields, in: context)
        return WorkoutAgain(fields: fields, entries: entries, leftOut: leftOut)
    }

    /// Its exercises and sets for a new workout, without their notes, which were about that day, and
    /// the names of those left out: deleted since, so the server takes them in no new one.
    static func again(_ fields: WorkoutFields, in context: ModelContext) throws -> (entries: [WorkoutEntry], leftOut: [String]) {
        let isThere = try exercisesThere(in: context)
        let entries = fields.entries.filter(isThere).map {
            WorkoutEntry(exerciseID: $0.exerciseID, name: $0.name, kind: $0.kind, attribution: $0.attribution, sets: $0.sets)
        }
        return (entries, fields.entries.filter { !isThere($0) }.map(\.name))
    }

    static func sets(
        of exerciseIDs: Set<UUID>, by day: DayKey, except workoutID: UUID? = nil, in context: ModelContext
    ) throws -> [UUID: LastSets] {
        guard !exerciseIDs.isEmpty else { return [:] }
        let wanted = try idsAsked(for: exerciseIDs, in: context)
        let last = day.rawValue, deleted = SyncState.pendingDelete.rawValue
        var latest = FetchDescriptor<CachedWorkout>(
            predicate: #Predicate { $0.dayKey <= last && $0.syncStateRaw != deleted },
            sortBy: CachedWorkout.latestFirst.sortBy
        )
        latest.fetchLimit = workoutsLookedAt
        var found: [UUID: LastSets] = [:]
        for workout in try context.fetch(latest) where workout.localID != workoutID {
            if found.count == exerciseIDs.count { break }
            try Task.checkCancellation()  // others are asked for by now
            let fields = workout.fields
            for entry in fields.entries where !entry.sets.isEmpty {
                for id in wanted[entry.exerciseID] ?? [] where found[id] == nil {
                    found[id] = LastSets(day: fields.doneOn, sets: entry.sets)
                }
            }
        }
        return found
    }

    /// Each id a workout may name one of these by, with those asked for that it stands for: it has
    /// whichever was known when it was saved.
    private static func idsAsked(for exerciseIDs: Set<UUID>, in context: ModelContext) throws -> [UUID: Set<UUID>] {
        var wanted: [UUID: Set<UUID>] = [:]
        for id in exerciseIDs { wanted[id, default: []].insert(id) }
        let rows = try context.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate { exerciseIDs.contains($0.localID) }))
            + context.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate {
                if let remote = $0.remoteID { exerciseIDs.contains(remote) } else { false }
            }))
        for row in rows {
            guard let remote = row.remoteID else { continue }
            if exerciseIDs.contains(row.localID) { wanted[remote, default: []].insert(row.localID) }
            if exerciseIDs.contains(remote) { wanted[row.localID, default: []].insert(remote) }
        }
        return wanted
    }

    /// Whether an entry's exercise can go in a new workout: not one deleted, on the server or here with
    /// that still to be sent. One that isn't on this phone can: the exercises may have been read before
    /// the workout was, and the workout says when one's been deleted (``SyncStore/forget(_:)``).
    private static func exercisesThere(in context: ModelContext) throws -> (WorkoutEntry) -> Bool {
        let deleted = SyncState.pendingDelete.rawValue
        let going = try context.fetch(FetchDescriptor<CachedExercise>(predicate: #Predicate { $0.syncStateRaw == deleted }))
        let ids = Set(going.flatMap { [$0.localID, $0.remoteID].compactMap(\.self) })
        return { !$0.exerciseDeleted && !ids.contains($0.exerciseID) }
    }
}

public extension CachedWorkout {
    /// Those of a day that aren't any activity's, in the order they were logged.
    static func withoutActivity(on day: DayKey) -> FetchDescriptor<CachedWorkout> {
        let key = day.rawValue, deleted = SyncState.pendingDelete.rawValue
        return FetchDescriptor(
            predicate: #Predicate { $0.dayKey == key && $0.activityID == nil && $0.syncStateRaw != deleted },
            sortBy: [SortDescriptor(\.createdAt)]
        )
    }
}

public extension WorkoutEntryDraft {
    /// Whether nothing's been typed in its sets yet.
    var isBlank: Bool { sets.allSatisfy { [$0.reps, $0.weight, $0.seconds].allSatisfy(\.isEmpty) } }

    /// With the sets of the last time, unless some have been typed since they were offered.
    mutating func fill(with last: LastSets, units: UnitSystem, locale: Locale = .current) {
        if isBlank { sets = last.sets.map { WorkoutSetDraft($0, units: units, locale: locale) } }
    }
}
