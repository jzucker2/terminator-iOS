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
    /// SchemaV10 (0.23.0): when the server last fetched its full details from Strava; nil when
    /// it has only Strava's summary, and until the first pull after 0.23.0.
    public var detailsFetchedAt: Date?
    // SchemaV11 (0.24.0): what its full details add. The three values come with every sync once
    // the server has them; laps, splits and best efforts only from the activity's own endpoints
    // (``ActivityDetails``), stored as JSON with the `detailsFetchedAt` they came with, so a newer
    // fetch (the server's own, or "Get again") is noticed and they're fetched again.
    public var caloriesKcal: Double?
    public var averageTempC: Double?
    /// The athlete's own rating, 1 (easy) to 10.
    public var perceivedExertion: Double?
    public var detailsData: Data?
    public var detailsDataFetchedAt: Date?
    /// SchemaV14 (0.40.0): the server's last answer about its weather and air quality at the start
    /// (``ActivityConditions``, as JSON), so its page shows them offline. Not in a pull's answers:
    /// the page reads them each time it opens (``SyncStore/applyConditions(_:to:)``).
    public var conditionsData: Data?
    /// SchemaV15 (0.41.0): Strava's route as an encoded polyline (``RoutePolyline``); nil without one.
    public var summaryPolyline: String?

    public var syncState: SyncState {
        get { SyncState(rawValue: syncStateRaw) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    /// Laps, splits and best efforts, once fetched; nil before.
    public var details: ActivityDetails? {
        detailsData.flatMap { try? JSONCoding.makeDecoder().decode(ActivityDetails.self, from: $0) }
    }

    /// Whether the server has full details the cache hasn't: none stored, or ones from an older
    /// fetch. The activity's page then fetches them when it can.
    public var needsDetails: Bool {
        guard let detailsFetchedAt else { return false }
        guard detailsData != nil, let stored = detailsDataFetchedAt else { return true }
        return stored < detailsFetchedAt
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
        detailsFetchedAt = dto.detailsFetchedAt
        caloriesKcal = dto.caloriesKcal
        averageTempC = dto.averageTempC
        perceivedExertion = dto.perceivedExertion
        summaryPolyline = dto.summaryPolyline
        // Only the activity's own endpoints send them: a page or `/changes` keeps what's stored.
        if let details = dto.details {
            detailsData = try? JSONCoding.makeEncoder().encode(details)
            detailsDataFetchedAt = dto.detailsFetchedAt
        }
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

    /// Where it goes in its kind's list, for ``MeasurementChange/listOrder(_:_:)``.
    public var place: MeasurementChange.Place {
        MeasurementChange.Place(date: measuredAt, remoteID: remoteID, localID: localID)
    }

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

    // SchemaV9 (0.22.0): the rest of the preferences, so Settings works offline. Nil until the
    // first pull after 0.22.0. Like the fields above, what's shown: the server's, with any change
    // still queued on top (``SyncStore/showQueuedPreferences()``).
    public var notifyRunAlways: Bool?
    public var notifyRunShoes: Bool?
    public var notifyRunRename: Bool?
    public var notifyWorkout: Bool?
    public var notifyYoga: Bool?
    public var stretchReminders: Bool?
    public var stretchWindowHours: Int?
    /// When each kind's last notification went (the server's; nil: never).
    public var runShoesNotifiedAt: Date?
    public var runRenameNotifiedAt: Date?
    public var workoutNotifiedAt: Date?
    public var yogaNotifiedAt: Date?
    public var runStretchNotifiedAt: Date?
    // SchemaV10 (0.23.0): the server's 0.68.0's two kinds of notification. Nil until the first
    // pull after 0.23.0, and shown as the fields above are.
    public var notifySyncDone: Bool?
    public var checkInReminders: Bool?
    /// 0 to 23, in the account's time zone on the server (else the server's).
    public var checkInReminderHour: Int?
    public var syncDoneNotifiedAt: Date?
    public var checkInNotifiedAt: Date?
    /// SchemaV11 (0.24.0): the account's time zone (the server's 0.69.0), an IANA name, or `""`
    /// while it uses the server's. Nil until the first pull after 0.24.0; shown as the fields
    /// above are.
    public var timeZone: String?
    // SchemaV12 (0.27.0): the server's 0.71.0. Nil until the first pull after 0.27.0.
    /// Each kind's measurement goal, as JSON (`{"weight": "lose"}`, the server's names); shown as
    /// the fields above are. Read it through ``measurementGoals``.
    public var measurementGoalsJSON: String?
    /// One of the server's admins, who may ask for a full Strava sync. The server's, never queued.
    public var isSuperuser: Bool?
    // SchemaV14 (0.40.0): the server's 0.84.0's weather and air quality switches. Nil until the
    // first pull after 0.40.0; shown as the preferences above are.
    public var lookUpWeather: Bool?
    public var lookUpAirQuality: Bool?
    public var lookUpOpenMeteo: Bool?
    /// ``Preferences`` as JSON: the server's, as last pulled or answered, shown again when a
    /// queued change is refused. Nil until the first pull after 0.22.0.
    public var serverPreferencesData: Data?
    /// Nil (synced) until a change is queued.
    public var syncStateRaw: String?

    public var syncState: SyncState {
        get { syncStateRaw.flatMap(SyncState.init(rawValue:)) ?? .synced }
        set { syncStateRaw = newValue.rawValue }
    }

    public var serverPreferences: Preferences? {
        get { serverPreferencesData.flatMap { try? JSONCoding.makeDecoder().decode(Preferences.self, from: $0) } }
        set { serverPreferencesData = newValue.flatMap { try? JSONCoding.makeEncoder().encode($0) } }
    }

    public var unitSystem: UnitSystem { UnitSystem(rawValue: units) ?? .metric }

    /// Each kind's goal, by the server's names; empty until the first pull after 0.27.0.
    public var measurementGoalNames: [String: String] {
        get { measurementGoalsJSON.flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) } ?? [:] }
        set {
            let data = try? JSONCoding.makeEncoder().encode(newValue)
            measurementGoalsJSON = data.flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    /// Each kind's goal; a kind without one is left out.
    public var measurementGoals: [HealthMeasurementKind: MeasurementGoal] { MeasurementGoal.byKind(measurementGoalNames) }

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

    /// The server's answer: who the user is, when each kind was last sent, and the server's
    /// preferences, shown. What's still queued goes on top after (``SyncStore``).
    func update(from dto: UserDTO) {
        email = dto.email
        fullName = dto.fullName
        runShoesNotifiedAt = dto.runShoesNotifiedAt
        runRenameNotifiedAt = dto.runRenameNotifiedAt
        workoutNotifiedAt = dto.workoutNotifiedAt
        yogaNotifiedAt = dto.yogaNotifiedAt
        runStretchNotifiedAt = dto.runStretchNotifiedAt
        syncDoneNotifiedAt = dto.syncDoneNotifiedAt
        checkInNotifiedAt = dto.checkInNotifiedAt
        isSuperuser = dto.isSuperuser
        let server = Preferences(dto)
        serverPreferences = server
        show(server)
    }

    /// Shows the preferences as they are, before any queued change goes on top.
    func show(_ preferences: Preferences) {
        units = preferences.units
        weekStart = preferences.weekStart
        dailyStepGoal = preferences.dailyStepGoal
        notifyNewActivities = preferences.notifyNewActivities
        notifyAlways = preferences.notifyAlways
        notifyRunAlways = preferences.notifyRunAlways
        notifyRunShoes = preferences.notifyRunShoes
        notifyRunRename = preferences.notifyRunRename
        notifyWorkout = preferences.notifyWorkout
        notifyYoga = preferences.notifyYoga
        stretchReminders = preferences.stretchReminders
        stretchWindowHours = preferences.stretchWindowHours
        // A copy stored by 0.22.0 hasn't these: what's shown stays until the next pull.
        setShown(\.notifySyncDone, to: preferences.notifySyncDone)
        setShown(\.checkInReminders, to: preferences.checkInReminders)
        setShown(\.checkInReminderHour, to: preferences.checkInReminderHour)
        setShown(\.timeZone, to: preferences.timeZone)
        if let goals = preferences.measurementGoals { measurementGoalNames = goals }
        setShown(\.lookUpWeather, to: preferences.lookUpWeather)
        setShown(\.lookUpAirQuality, to: preferences.lookUpAirQuality)
        setShown(\.lookUpOpenMeteo, to: preferences.lookUpOpenMeteo)
    }

    /// Shows a change: each setting it sets. A step goal of 0 is none, as the server stores it.
    func apply(_ update: PreferencesUpdate) {
        set(\.units, to: update.units)
        set(\.notifyNewActivities, to: update.notifyNewActivities)
        set(\.notifyAlways, to: update.notifyAlways)
        setShown(\.weekStart, to: update.weekStart)
        if let goal = update.dailyStepGoal { dailyStepGoal = goal == 0 ? nil : goal }  // 0: none, as the server stores it
        setShown(\.notifyRunAlways, to: update.notifyRunAlways)
        setShown(\.notifyRunShoes, to: update.notifyRunShoes)
        setShown(\.notifyRunRename, to: update.notifyRunRename)
        setShown(\.notifyWorkout, to: update.notifyWorkout)
        setShown(\.notifyYoga, to: update.notifyYoga)
        setShown(\.stretchReminders, to: update.stretchReminders)
        setShown(\.stretchWindowHours, to: update.stretchWindowHours)
        setShown(\.notifySyncDone, to: update.notifySyncDone)
        setShown(\.checkInReminders, to: update.checkInReminders)
        setShown(\.checkInReminderHour, to: update.checkInReminderHour)
        setShown(\.timeZone, to: update.timeZone)
        setShown(\.lookUpWeather, to: update.lookUpWeather)
        setShown(\.lookUpAirQuality, to: update.lookUpAirQuality)
        setShown(\.lookUpOpenMeteo, to: update.lookUpOpenMeteo)
        if let changes = update.measurementGoals {
            var goals = measurementGoalNames
            for kind in changes.kinds {
                goals[kind.rawValue] = changes.goal(for: kind)?.rawValue  // nil removes it, as the server merges
            }
            measurementGoalNames = goals
        }
    }

    /// Sets a setting the change sets; nil leaves it as it is.
    private func set<Value>(_ path: ReferenceWritableKeyPath<CachedProfile, Value>, to value: Value?) {
        if let value { self[keyPath: path] = value }
    }

    /// The same, for a setting that's nil until pulled: a value the change sets replaces it.
    private func setShown<Value>(_ path: ReferenceWritableKeyPath<CachedProfile, Value?>, to value: Value?) {
        if let value { self[keyPath: path] = value }
    }
}

public extension CachedProfile {
    /// Each kind's switch and when one was last sent; nil until the first pull after 0.22.0.
    var notificationKinds: [NotificationKindSetting]? {
        guard let notifyRunShoes, let notifyRunRename, let notifyWorkout, let notifyYoga else { return nil }
        return [
            NotificationKindSetting(kind: .runShoes, isOn: notifyRunShoes, lastSent: runShoesNotifiedAt),
            NotificationKindSetting(kind: .runRename, isOn: notifyRunRename, lastSent: runRenameNotifiedAt),
            NotificationKindSetting(kind: .workout, isOn: notifyWorkout, lastSent: workoutNotifiedAt),
            NotificationKindSetting(kind: .yoga, isOn: notifyYoga, lastSent: yogaNotifiedAt)
        ]
    }

    /// The post-run stretch; nil until the first pull after 0.22.0.
    var stretch: StretchSettings? {
        guard let stretchReminders, let stretchWindowHours else { return nil }
        return StretchSettings(isOn: stretchReminders, windowHours: stretchWindowHours, lastSent: runStretchNotifiedAt)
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
