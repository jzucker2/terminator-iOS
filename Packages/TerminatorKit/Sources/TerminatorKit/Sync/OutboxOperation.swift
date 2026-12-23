import Foundation

/// A change made in the app that the server hasn't seen yet. Queued as a ``PendingOperation``
/// and sent by ``SyncEngine`` when the server can be reached.
public enum OutboxOperation: Codable, Sendable, Equatable {
    /// `preset`: `name` is one of the user's name presets (from a notification). Optional so
    /// renames queued before it existed still decode.
    case renameActivity(activityID: UUID, name: String, onStrava: Bool, preset: Bool? = nil)
    /// Sport type, gear, description, commute or trainer, changed on Strava. Two edits queued
    /// for one activity are merged into one (``ActivityEdit/merged(with:)``), not replaced.
    case editActivity(activityID: UUID, edit: ActivityEdit)
    /// One typed in. Its local id is its client id, so it's safe to send again.
    case addMeasurement(localID: UUID, measurement: NewMeasurement)
    /// `remoteID`: nil for one deleted while its add was being sent; it's looked up once it's
    /// this one's turn.
    case deleteMeasurement(localID: UUID, remoteID: UUID?)
    case deleteDay(day: DayKey)
    /// One of the user's settings for an item of gear: one queued per setting.
    case updateGear(gearID: String, change: GearChange)
    /// Injuries and check-ins go by their local ids: one made offline has no server id until
    /// it's sent, and what's queued after it (a check-in) finds it when that's sent in turn.
    case addInjury(localID: UUID, fields: InjuryFields)
    case updateInjury(localID: UUID, fields: InjuryFields)
    case deleteInjury(localID: UUID)
    case addCheckIn(injuryLocalID: UUID, localID: UUID, fields: CheckInFields)
    case deleteCheckIn(injuryLocalID: UUID, localID: UUID)
    /// The workout rotation's rules, whole: a newer change replaces one queued before.
    case setRotation(rules: RotationRules)
    /// One of the user's preferences (units, a notification switch…): one queued per setting
    /// (``PreferencesUpdate/parts``), so a newer change to it replaces one queued before.
    case updatePreferences(PreferencesUpdate)
    /// One sport type's name presets: one queued per sport, so a newer change to it replaces one
    /// queued before.
    case changeNamePresets(NamePresetChange)
    /// Exercises and poses go by their local ids, as injuries do. Changes queued for one are merged.
    case addExercise(localID: UUID, kind: String, fields: ExerciseFields)
    case updateExercise(localID: UUID, change: ExerciseChange)
    /// `undoes`: the user's changes to one of the library's, which stays.
    case deleteExercise(localID: UUID, undoes: Bool)
    /// Workouts likewise. `routineID`: the local id of the routine to copy it from, when one of its
    /// exercises has been deleted.
    case addWorkout(localID: UUID, fields: WorkoutFields, routineID: UUID? = nil)
    case updateWorkout(localID: UUID, change: WorkoutChange)
    case deleteWorkout(localID: UUID)
    /// Routines likewise, `workoutID` being the workout's to copy.
    case addRoutine(localID: UUID, fields: RoutineFields, workoutID: UUID? = nil)
    case updateRoutine(localID: UUID, change: RoutineChange)
    case deleteRoutine(localID: UUID)

    /// What it changes. A later change to the same thing replaces (or cancels) it.
    public var entityKey: String {
        switch self {
        case let .renameActivity(id, _, _, _):
            Self.renameKey(activityID: id)
        case let .editActivity(id, _):
            Self.editKey(activityID: id)
        case let .addMeasurement(localID, _):
            Self.addMeasurementKey(localID: localID)
        case let .deleteMeasurement(localID, _):
            Self.measurementKey(localID: localID)
        case let .deleteDay(day):
            "day:\(day.rawValue)"
        case let .updateGear(id, change):
            "gear:\(id):\(change.field)"
        case let .addInjury(id, _):
            Self.injuryKey(id) + "add"
        case let .updateInjury(id, _):
            Self.injuryKey(id) + "update"
        case let .deleteInjury(id):
            Self.injuryKey(id) + "delete"
        case let .addCheckIn(injury, id, _):
            Self.checkInKey(injury: injury, id) + "add"
        case let .deleteCheckIn(injury, id):
            Self.checkInKey(injury: injury, id) + "delete"
        case .setRotation:
            "rotation:rules"
        case let .updatePreferences(update):
            PreferenceGroup.keyPrefix + update.fieldNames
        case let .changeNamePresets(change):
            Self.namePresetsKeyPrefix + change.sport
        case let .addExercise(id, _, _):
            Self.exerciseKey(id) + "add"
        case let .updateExercise(id, _):
            Self.exerciseKey(id) + "update"
        case let .deleteExercise(id, _):
            Self.exerciseKey(id) + "delete"
        case let .addWorkout(id, _, _):
            Self.workoutKey(id) + "add"
        case let .updateWorkout(id, _):
            Self.workoutKey(id) + "update"
        case let .deleteWorkout(id):
            Self.workoutKey(id) + "delete"
        case let .addRoutine(id, _, _):
            Self.routineKey(id) + "add"
        case let .updateRoutine(id, _):
            Self.routineKey(id) + "update"
        case let .deleteRoutine(id):
            Self.routineKey(id) + "delete"
        }
    }

    /// What kind of change it is, for a bug report: never what it's about.
    var kind: String {
        switch self {
        case .renameActivity: "rename an activity"
        case .editActivity: "change an activity"
        case .addMeasurement: "add a measurement"
        case .deleteMeasurement: "delete a measurement"
        case .deleteDay: "delete a day's totals"
        case .updateGear: "change gear"
        case .addInjury: "add an injury"
        case .updateInjury: "change an injury"
        case .deleteInjury: "delete an injury"
        case .addCheckIn: "add a check-in"
        case .deleteCheckIn: "delete a check-in"
        case .setRotation: "change the workout rotation"
        case .updatePreferences: "change a setting"
        case .changeNamePresets: "change name presets"
        case .addExercise: "add an exercise"
        case .updateExercise: "change an exercise"
        case let .deleteExercise(_, undoes): undoes ? "undo changes to an exercise" : "delete an exercise"
        case .addWorkout: "add a workout"
        case .updateWorkout: "change a workout"
        case .deleteWorkout: "delete a workout"
        case .addRoutine: "add a routine"
        case .updateRoutine: "change a routine"
        case .deleteRoutine: "delete a routine"
        }
    }

    /// What every operation on an injury (its check-ins' too) starts its key with.
    static func injuryKey(_ id: UUID) -> String { "injury:\(id.uuidString):" }
    /// What every operation on a check-in starts its key with.
    static func checkInKey(injury: UUID, _ id: UUID) -> String { injuryKey(injury) + "checkin:\(id.uuidString):" }

    /// What every operation on an exercise starts its key with.
    static func exerciseKey(_ id: UUID) -> String { "exercise:\(id.uuidString):" }

    /// What every operation on a workout starts its key with.
    static func workoutKey(_ id: UUID) -> String { "workout:\(id.uuidString):" }

    /// What every operation on a routine starts its key with.
    static func routineKey(_ id: UUID) -> String { "routine:\(id.uuidString):" }

    /// What every name preset change starts its key with.
    static let namePresetsKeyPrefix = "namePresets:"

    static func renameKey(activityID: UUID) -> String { "activity:\(activityID.uuidString):rename" }
    static func editKey(activityID: UUID) -> String { "activity:\(activityID.uuidString):edit" }
    static func measurementKey(localID: UUID) -> String { "measurement:\(localID.uuidString)" }
    static func addMeasurementKey(localID: UUID) -> String { measurementKey(localID: localID) + ":add" }

    /// The local id of what it adds.
    var adds: UUID? {
        switch self {
        case let .addMeasurement(id, _), let .addInjury(id, _), let .addCheckIn(_, id, _), let .addExercise(id, _, _),
             let .addWorkout(id, _, _), let .addRoutine(id, _, _): id
        default: nil
        }
    }

    /// The local id of what it deletes, of what can be added here.
    var deletes: UUID? {
        switch self {
        case let .deleteMeasurement(id, _), let .deleteInjury(id), let .deleteCheckIn(_, id), let .deleteExercise(id, _),
             let .deleteWorkout(id), let .deleteRoutine(id): id
        default: nil
        }
    }

    var isExercise: Bool {
        switch self {
        case .addExercise, .updateExercise, .deleteExercise: true
        default: false
        }
    }

    var isWorkout: Bool {
        switch self {
        case .addWorkout, .updateWorkout, .deleteWorkout: true
        default: false
        }
    }

    var isRoutine: Bool {
        switch self {
        case .addRoutine, .updateRoutine, .deleteRoutine: true
        default: false
        }
    }

    var isTraining: Bool { isExercise || isWorkout || isRoutine }

    var isMeasurement: Bool {
        switch self {
        case .addMeasurement, .deleteMeasurement: true
        default: false
        }
    }
}

/// A queued operation, as read for sending (the model objects themselves stay on their actor).
public struct QueuedOperation: Sendable, Equatable {
    public var id: UUID
    public var operation: OutboxOperation
    public var attempts: Int
    /// Not to be tried before then (it failed last time), unless the user asks (pull to refresh).
    public var nextAttemptAt: Date?

    public init(id: UUID, operation: OutboxOperation, attempts: Int, nextAttemptAt: Date? = nil) {
        self.id = id
        self.operation = operation
        self.attempts = attempts
        self.nextAttemptAt = nextAttemptAt
    }
}

/// What the server said to a queued operation that worked.
public enum OperationOutcome: Sendable {
    case renamed(ActivityDTO)
    case edited(ActivityDTO)
    case measurementAdded(localID: UUID, MeasurementDTO)
    case deletedMeasurement(localID: UUID)
    case deletedDay(DayKey)
    case gearUpdated(GearDTO)
    case injuryAdded(localID: UUID, InjuryDTO)
    case injuryUpdated(localID: UUID, InjuryDTO)
    case injuryDeleted(localID: UUID)
    case checkInAdded(localID: UUID, CheckInDTO)
    case checkInDeleted(localID: UUID)
    case rotationSet(RotationRules)
    case preferencesUpdated(UserDTO)
    case namePresetsChanged(NamePresets)
    /// Added, changed, or back to the library's.
    case exerciseSaved(localID: UUID, ExerciseDTO)
    case exerciseDeleted(localID: UUID)
    case workoutSaved(localID: UUID, WorkoutDTO)
    case workoutDeleted(localID: UUID)
    case routineSaved(localID: UUID, RoutineDTO)
    case routineDeleted(localID: UUID)
    /// Nothing to send any more (a change to an injury that was never added): just drop it.
    case skipped
}
