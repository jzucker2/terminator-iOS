import Foundation

/// `GET /changes?since=`: each cursor stands for a snapshot of what the user had then, and the
/// answer is what differs from it now. So a test can change the state any way it likes (as Strava
/// or the web would) and the answer still says what changed.
extension FakeTerminatorServer {
    struct ChangesSnapshot: Sendable {
        var activities: [UUID: ActivityDTO]
        var measurements: [UUID: MeasurementDTO]
        var days: [DayKey: DayDTO]
        var gear: [GearDTO]
        /// Whole, with their check-ins: a check-in added or deleted changes `injuries`.
        var injuries: [InjuryDTO]
        var presets: [String]
        var defaultGear: Set<String>
        var library: [ExerciseDTO]
        /// The user's own, and their versions of the library's.
        var exercises: [UUID: ExerciseDTO]
        /// As they show: with their exercises' names.
        var workouts: [UUID: WorkoutDTO]
        var routines: [RoutineDTO]
    }

    func snapshot(_ state: State) -> ChangesSnapshot {
        ChangesSnapshot(
            activities: Dictionary(state.activities.map { ($0.id, Self.served($0, state: state)) }, uniquingKeysWith: { _, last in last }),
            measurements: Dictionary(state.measurements.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }),
            days: Dictionary(state.days.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last }),
            gear: state.gear, injuries: state.injuries, presets: state.presets,
            defaultGear: Set(state.gear.filter(\.isDefault).map(\.id)),
            library: state.exercises.library, exercises: state.exercises.theirs,
            workouts: Dictionary(state.workouts.map { ($0.id, named($0, state: state)) }, uniquingKeysWith: { _, last in last }),
            routines: listedRoutines(state)
        )
    }

    func routeChanges(url: URL, state: inout State) throws -> (Int, Data?) {
        let since = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "since" }?.value
        state.changesAsked.append(since)
        let now = snapshot(state)
        state.changesCount += 1
        let cursor = "cursor-\(state.changesCount)"
        state.changesSnapshots[cursor] = now
        guard let since, let then = state.changesSnapshots[since], !state.changesResetsAlways else {
            return (200, try encoder.encode(ChangesDTO(cursor: cursor, reset: true)))
        }
        let workouts = now.workouts.values.filter { then.workouts[$0.id] != $0 }
        let refetchesWorkouts = then.library != now.library || workouts.count > Self.maxChangedWorkouts
        let answer = ChangesDTO(
            cursor: cursor,
            refetchActivities: then.presets != now.presets || then.defaultGear != now.defaultGear,
            activities: now.activities.values.filter { then.activities[$0.id] != $0 },
            measurements: now.measurements.values.filter { then.measurements[$0.id] != $0 },
            days: now.days.values.filter { then.days[$0.day] != $0 },
            gear: then.gear == now.gear ? nil : now.gear,
            injuries: then.injuries == now.injuries ? nil : Self.injuryList(state),
            checkIns: Self.checkInsAdded(then: then.injuries, now: now.injuries),
            exercises: Self.exercisesChanged(then: then, now: now),
            refetchExercises: then.library != now.library,
            workouts: refetchesWorkouts ? [] : workouts,
            refetchWorkouts: refetchesWorkouts,
            routines: then.routines == now.routines ? nil : now.routines,
            deleted: ChangesDTO.Deleted(
                activities: then.activities.keys.filter { now.activities[$0] == nil },
                measurements: then.measurements.keys.filter { now.measurements[$0] == nil },
                days: then.days.keys.filter { now.days[$0] == nil },
                checkIns: Self.checkInsDeleted(then: then.injuries, now: now.injuries),
                exercises: then.exercises.values.filter { $0.source == ExerciseWords.own && now.exercises[$0.id] == nil }.map(\.id),
                workouts: then.workouts.keys.filter { now.workouts[$0] == nil }
            )
        )
        return (200, try encoder.encode(answer))
    }

    /// More than this many is `refetch_workouts` (the server's `MAX_WORKOUTS`).
    static let maxChangedWorkouts = 100

    /// Those of the user's that changed, and the library's as they came where the user's version went.
    static func exercisesChanged(then: ChangesSnapshot, now: ChangesSnapshot) -> [ExerciseDTO] {
        now.exercises.values.filter { then.exercises[$0.id] != $0 }
            + now.library.filter { then.exercises[$0.id] != nil && now.exercises[$0.id] == nil }
    }

    /// Check-ins there now that weren't then, newest first, as the server's 0.66.0 sends them.
    static func checkInsAdded(then: [InjuryDTO], now: [InjuryDTO]) -> [CheckInChangeDTO] {
        let before = Set(then.flatMap { $0.checkIns ?? [] }.map(\.id))
        return now.flatMap { injury in
            (injury.checkIns ?? []).filter { !before.contains($0.id) }.map { CheckInChangeDTO(injuryID: injury.id, checkIn: $0) }
        }.sorted { $0.checkIn.createdAt > $1.checkIn.createdAt }
    }

    /// Check-ins deleted on their own: those of an injury that's gone aren't listed.
    static func checkInsDeleted(then: [InjuryDTO], now: [InjuryDTO]) -> [UUID] {
        let injuries = Dictionary(now.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return then.flatMap { injury -> [UUID] in
            guard let still = injuries[injury.id] else { return [] }
            let kept = Set((still.checkIns ?? []).map(\.id))
            return (injury.checkIns ?? []).map(\.id).filter { !kept.contains($0) }
        }
    }
}
