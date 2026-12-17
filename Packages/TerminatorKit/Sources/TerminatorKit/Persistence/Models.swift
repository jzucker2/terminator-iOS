import Foundation
import SwiftData

/// Where a cached row stands with the server. Stored as its raw value (`syncStateRaw`), since
/// SwiftData predicates can compare strings but not enums.
public enum SyncState: String, Codable, Sendable {
    /// The same as the server's, as of the last pull.
    case synced
    /// Made here and not on the server yet.
    case pendingCreate
    /// Changed here; the change is queued.
    case pendingUpdate
    /// Deleted here; hidden from the UI until the server confirms, then removed.
    case pendingDelete
}

/// An activity, as the server last sent it, plus any rename or edit not sent yet.
///
/// Its shape is ``SchemaV4``'s; ``SchemaV3/CachedActivity`` is the shape before (without what
/// it's missing), and ``SchemaV1/CachedActivity`` the one before that (without the description,
/// commute and trainer).
@Model
public final class CachedActivity {
    #Index<CachedActivity>([\.startDate])

    @Attribute(.unique) public var remoteID: UUID
    public var stravaID: Int64
    public var displayName: String
    public var sportType: String?
    public var startDate: Date?
    public var distanceMeters: Double?
    public var movingTimeSeconds: Int?
    public var elapsedTimeSeconds: Int?
    public var elevationGainMeters: Double?
    public var averageHeartrate: Double?
    public var gearID: String?
    public var presetName: String?
    /// Strava's description: `nil` until the server has the activity's full details.
    /// (Not `description`, which would read as `CustomStringConvertible`'s.)
    public var activityDescription: String?
    public var commute: Bool?
    public var trainer: Bool?
    /// "Garmin Forerunner 265": Garmin asks for it to be shown with the data.
    public var attribution: String?
    public var isGenericName: Bool
    public var syncStateRaw: String
    /// What it's missing (``ActivityGap``), comma-separated as predicates need plain values;
    /// nil when it's missing nothing.
    public var missingRaw: String?

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    /// What it's missing, in the server's order; what the app doesn't know is left out.
    public var missing: [ActivityGap] {
        get { (missingRaw ?? "").split(separator: ",").compactMap { ActivityGap(rawValue: String($0)) } }
        set { missingRaw = newValue.isEmpty ? nil : newValue.map(\.rawValue).joined(separator: ",") }
    }

    init(dto: ActivityDTO) {
        remoteID = dto.id
        stravaID = dto.stravaID
        displayName = dto.displayName
        isGenericName = dto.genericName ?? false
        syncStateRaw = SyncState.synced.rawValue
        update(from: dto)
    }

    func update(from dto: ActivityDTO) {
        stravaID = dto.stravaID
        displayName = dto.displayName
        sportType = dto.sportType
        startDate = dto.startDate
        distanceMeters = dto.distanceMeters
        movingTimeSeconds = dto.movingTimeSeconds
        elapsedTimeSeconds = dto.elapsedTimeSeconds
        elevationGainMeters = dto.elevationGainMeters
        averageHeartrate = dto.averageHeartrate
        gearID = dto.gearID
        presetName = dto.presetName
        activityDescription = dto.description
        commute = dto.commute
        trainer = dto.trainer
        attribution = dto.attribution
        isGenericName = dto.genericName ?? false
        missingRaw = dto.missing.isEmpty ? nil : dto.missing.joined(separator: ",")
    }

    /// Shows a rename before the server has it: a preset's name links it, any other name clears
    /// the link, as the server does. What the rename gives it is no longer missing (a name; a
    /// preset, when it's one), so Home stops asking at once.
    func applyRename(_ name: String, preset: Bool) {
        displayName = name
        isGenericName = false
        presetName = preset ? name : nil
        missing.removeAll { $0 == .name || (preset && $0 == .preset) }
    }

    /// Shows an edit before the server has it.
    func apply(_ edit: ActivityEdit) {
        if let sport = edit.sportType { sportType = sport }
        // Shoes picked don't clear `shoes` here: the default ones still count as missing, and
        // only the server knows which those are. Its answer to the edit says.
        if let gear = edit.gearID { gearID = gear }
        if edit.removeGear { gearID = nil }
        if let text = edit.description { activityDescription = text }
        if let commute = edit.commute { self.commute = commute }
        if let trainer = edit.trainer { self.trainer = trainer }
    }
}

/// A body measurement (weight, waist, ...), from Apple Health or added by hand.
@Model
public final class CachedMeasurement {
    #Index<CachedMeasurement>([\.measuredAt])

    /// This row's own id: a measurement made offline has no server id yet.
    @Attribute(.unique) public var localID: UUID
    public var remoteID: UUID?
    /// The server's kind: `weight`, `waist`, `body_fat`, ... (see ``HealthMeasurementKind``).
    public var kind: String
    /// In `unit`, the kind's stored unit (kg, m, fraction, count).
    public var value: Double
    public var unit: String
    public var measuredAt: Date
    public var source: String
    public var sourceName: String?
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var measurementKind: HealthMeasurementKind? { HealthMeasurementKind(rawValue: kind) }

    init(
        localID: UUID = UUID(), remoteID: UUID?, kind: String, value: Double, unit: String, measuredAt: Date,
        source: String, sourceName: String?, syncState: SyncState
    ) {
        self.localID = localID
        self.remoteID = remoteID
        self.kind = kind
        self.value = value
        self.unit = unit
        self.measuredAt = measuredAt
        self.source = source
        self.sourceName = sourceName
        syncStateRaw = syncState.rawValue
    }

    convenience init(dto: MeasurementDTO) {
        self.init(
            remoteID: dto.id, kind: dto.kind, value: dto.value, unit: dto.unit, measuredAt: dto.measuredAt,
            source: dto.source, sourceName: dto.sourceName, syncState: .synced
        )
    }

    func update(from dto: MeasurementDTO) {
        remoteID = dto.id
        kind = dto.kind
        value = dto.value
        unit = dto.unit
        measuredAt = dto.measuredAt
        source = dto.source
        sourceName = dto.sourceName
    }
}

/// One day's totals from Apple Health (steps, distance, ...).
@Model
public final class CachedDay {
    #Index<CachedDay>([\.date])

    /// `yyyy-MM-dd`, the phone's calendar day.
    @Attribute(.unique) public var dayKey: String
    public var date: Date
    public var steps: Int?
    public var runningSteps: Int?
    public var walkingSteps: Int?
    public var distanceMeters: Double?
    public var flightsClimbed: Int?
    public var activeEnergyKcal: Double?
    public var syncStateRaw: String

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    init(dto: DayDTO, calendar: Calendar) {
        dayKey = dto.day.rawValue
        date = dto.day.date(calendar: calendar) ?? .distantPast
        syncStateRaw = SyncState.synced.rawValue
        update(from: dto)
    }

    func update(from dto: DayDTO) {
        steps = dto.steps
        runningSteps = dto.runningSteps
        walkingSteps = dto.walkingSteps
        distanceMeters = dto.walkingRunningDistanceMeters
        flightsClimbed = dto.flightsClimbed
        activeEnergyKcal = dto.activeEnergyKcal
    }
}

/// The logged-in user, so the app can show who it is and use their units offline.
@Model
public final class CachedProfile {
    @Attribute(.unique) public var userID: UUID
    public var email: String
    public var fullName: String?
    /// `metric` or `imperial`.
    public var units: String
    public var notifyNewActivities: Bool
    public var notifyAlways: Bool
    public var dailyStepGoal: Int?
    public var lastSyncedAt: Date?
    /// `monday` or `sunday`: the day the user's weeks start (nil until the first pull after 0.5.0).
    public var weekStart: String?

    public var unitSystem: UnitSystem { UnitSystem(rawValue: units) ?? .metric }

    /// The first day of the user's week, as `Calendar.firstWeekday` numbers it (Sunday 1,
    /// Monday 2). Monday, as on the server, until it has said.
    public var firstWeekday: Int { weekStart == "sunday" ? 1 : 2 }

    init(dto: UserDTO) {
        userID = dto.id
        email = dto.email
        units = dto.units
        notifyNewActivities = dto.notifyNewActivities
        notifyAlways = dto.notifyAlways
        update(from: dto)
    }

    func update(from dto: UserDTO) {
        email = dto.email
        fullName = dto.fullName
        units = dto.units
        notifyNewActivities = dto.notifyNewActivities
        notifyAlways = dto.notifyAlways
        dailyStepGoal = dto.dailyStepGoal
        weekStart = dto.weekStart
    }
}

/// A change made here, waiting to be sent to the server (the outbox). Sent oldest first.
@Model
public final class PendingOperation {
    @Attribute(.unique) public var id: UUID
    public var createdAt: Date
    /// What it changes (`measurement:<id>`, `activity:<id>:rename`), so later changes to the
    /// same thing can replace or cancel it.
    public var entityKey: String
    /// The ``OutboxOperation``, as JSON.
    public var payload: Data
    /// Tries the server failed (a 5xx, a 429), without refusing it for good.
    public var attempts: Int
    public var lastError: String?
    /// After a failed try, when it may be tried again (``SyncEngine/Limits/retryWaits``); nil
    /// until one fails. Stored, so a restart doesn't try a struggling server again at once.
    public var nextAttemptAt: Date?

    init(operation: OutboxOperation, createdAt: Date = .now) throws {
        id = UUID()
        self.createdAt = createdAt
        entityKey = operation.entityKey
        payload = try JSONCoding.makeEncoder().encode(operation)
        attempts = 0
    }

    var operation: OutboxOperation? {
        try? JSONCoding.makeDecoder().decode(OutboxOperation.self, from: payload)
    }
}

/// A queued change the server refused for good (a `422`, say). Shown in the app until
/// dismissed, rather than as a notification.
@Model
public final class SyncIssue {
    @Attribute(.unique) public var id: UUID
    public var createdAt: Date
    public var message: String

    init(message: String, createdAt: Date = .now) {
        id = UUID()
        self.createdAt = createdAt
        self.message = message
    }
}
