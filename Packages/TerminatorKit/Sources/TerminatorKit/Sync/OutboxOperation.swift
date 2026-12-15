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
    case deleteMeasurement(localID: UUID, remoteID: UUID)
    case deleteDay(day: DayKey)

    /// What it changes. A later change to the same thing replaces (or cancels) it.
    public var entityKey: String {
        switch self {
        case let .renameActivity(id, _, _, _):
            Self.renameKey(activityID: id)
        case let .editActivity(id, _):
            Self.editKey(activityID: id)
        case let .deleteMeasurement(localID, _):
            Self.measurementKey(localID: localID)
        case let .deleteDay(day):
            "day:\(day.rawValue)"
        }
    }

    static func renameKey(activityID: UUID) -> String { "activity:\(activityID.uuidString):rename" }
    static func editKey(activityID: UUID) -> String { "activity:\(activityID.uuidString):edit" }
    static func measurementKey(localID: UUID) -> String { "measurement:\(localID.uuidString)" }
}

/// A queued operation, as read for sending (the model objects themselves stay on their actor).
public struct QueuedOperation: Sendable, Equatable {
    public var id: UUID
    public var operation: OutboxOperation
    public var attempts: Int
}

/// What the server said to a queued operation that worked.
public enum OperationOutcome: Sendable {
    case renamed(ActivityDTO)
    case edited(ActivityDTO)
    case deletedMeasurement(localID: UUID)
    case deletedDay(DayKey)
}
