import Foundation

/// A change made in the app that the server hasn't seen yet. Queued as a ``PendingOperation``
/// and sent by ``SyncEngine`` when the server can be reached.
public enum OutboxOperation: Codable, Sendable, Equatable {
    case renameActivity(activityID: UUID, name: String, onStrava: Bool)
    case createMeasurement(localID: UUID, body: MeasurementCreate)
    case deleteMeasurement(localID: UUID, remoteID: UUID)
    case deleteDay(day: DayKey)

    /// What it changes. A later change to the same thing replaces (or cancels) it.
    public var entityKey: String {
        switch self {
        case let .renameActivity(id, _, _):
            Self.renameKey(activityID: id)
        case let .createMeasurement(localID, _), let .deleteMeasurement(localID, _):
            Self.measurementKey(localID: localID)
        case let .deleteDay(day):
            "day:\(day.rawValue)"
        }
    }

    static func renameKey(activityID: UUID) -> String { "activity:\(activityID.uuidString):rename" }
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
    case created(localID: UUID, MeasurementDTO)
    case deletedMeasurement(localID: UUID)
    case deletedDay(DayKey)
}
