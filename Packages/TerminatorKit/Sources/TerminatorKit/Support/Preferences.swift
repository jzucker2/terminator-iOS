import Foundation

/// The user's preferences as the server last had them: kept on the cached profile
/// (``CachedProfile/serverPreferences``, SchemaV9) so a refused change can show them again without
/// the network. Stored as JSON, never sent: the server's names are ``UserDTO``'s.
public struct Preferences: Codable, Sendable, Equatable {
    public var units: String
    public var weekStart: String
    public var dailyStepGoal: Int?
    public var notifyNewActivities: Bool
    public var notifyAlways: Bool
    public var notifyRunAlways: Bool
    public var notifyRunShoes: Bool
    public var notifyRunRename: Bool
    public var notifyWorkout: Bool
    public var notifyYoga: Bool
    public var stretchReminders: Bool
    public var stretchWindowHours: Int
    // The server's 0.68.0's (SchemaV10, 0.23.0). Optional, so a copy stored by 0.22.0, which
    // hasn't them, still reads; the next pull fills them in.
    public var notifySyncDone: Bool?
    public var checkInReminders: Bool?
    public var checkInReminderHour: Int?
    /// The server's 0.69.0's (SchemaV11, 0.24.0): the account's time zone, `""` while it uses the
    /// server's (as the server's `PATCH` spells it). Nil in a copy stored before 0.24.0.
    public var timeZone: String?
    /// The server's 0.71.0's (SchemaV12, 0.27.0): each kind's measurement goal, by the server's
    /// names. Nil in a copy stored before 0.27.0.
    public var measurementGoals: [String: String]?
    /// The server's 0.84.0's (SchemaV14, 0.40.0): the weather and air quality switches. Nil in a
    /// copy stored before 0.40.0.
    public var lookUpWeather: Bool?
    public var lookUpAirQuality: Bool?
    public var lookUpOpenMeteo: Bool?

    public init(_ user: UserDTO) {
        units = user.units
        weekStart = user.weekStart
        dailyStepGoal = user.dailyStepGoal
        notifyNewActivities = user.notifyNewActivities
        notifyAlways = user.notifyAlways
        notifyRunAlways = user.notifyRunAlways
        notifyRunShoes = user.notifyRunShoes
        notifyRunRename = user.notifyRunRename
        notifyWorkout = user.notifyWorkout
        notifyYoga = user.notifyYoga
        stretchReminders = user.stretchReminders
        stretchWindowHours = user.stretchWindowHours
        notifySyncDone = user.notifySyncDone
        checkInReminders = user.checkInReminders
        checkInReminderHour = user.checkInReminderHour
        timeZone = user.timeZone ?? ""
        measurementGoals = user.measurementGoals
        lookUpWeather = user.lookUpWeather
        lookUpAirQuality = user.lookUpAirQuality
        lookUpOpenMeteo = user.lookUpOpenMeteo
    }
}

public extension PreferencesUpdate {
    /// One update per setting it changes, in a fixed order: each is queued on its own
    /// (``OutboxOperation/updatePreferences(_:)``), so a later change to the same setting replaces
    /// it and a refused one undoes only itself.
    var parts: [PreferencesUpdate] {
        var parts: [PreferencesUpdate] = []
        func part(_ set: (inout PreferencesUpdate) -> Void) {
            var one = PreferencesUpdate()
            set(&one)
            parts.append(one)
        }
        if let units { part { $0.units = units } }
        if let weekStart { part { $0.weekStart = weekStart } }
        if let timeZone { part { $0.timeZone = timeZone } }
        if let dailyStepGoal { part { $0.dailyStepGoal = dailyStepGoal } }
        if let notifyNewActivities { part { $0.notifyNewActivities = notifyNewActivities } }
        if let notifyAlways { part { $0.notifyAlways = notifyAlways } }
        if let notifyRunAlways { part { $0.notifyRunAlways = notifyRunAlways } }
        if let notifyRunShoes { part { $0.notifyRunShoes = notifyRunShoes } }
        if let notifyRunRename { part { $0.notifyRunRename = notifyRunRename } }
        if let notifyWorkout { part { $0.notifyWorkout = notifyWorkout } }
        if let notifyYoga { part { $0.notifyYoga = notifyYoga } }
        if let stretchReminders { part { $0.stretchReminders = stretchReminders } }
        if let stretchWindowHours { part { $0.stretchWindowHours = stretchWindowHours } }
        if let notifySyncDone { part { $0.notifySyncDone = notifySyncDone } }
        if let checkInReminders { part { $0.checkInReminders = checkInReminders } }
        if let checkInReminderHour { part { $0.checkInReminderHour = checkInReminderHour } }
        if let lookUpWeather { part { $0.lookUpWeather = lookUpWeather } }
        if let lookUpAirQuality { part { $0.lookUpAirQuality = lookUpAirQuality } }
        if let lookUpOpenMeteo { part { $0.lookUpOpenMeteo = lookUpOpenMeteo } }
        // A goal a kind, so changing one kind's again replaces only its own.
        if let measurementGoals {
            for kind in measurementGoals.kinds {
                part { $0.measurementGoals = MeasurementGoalChanges([kind: measurementGoals.goal(for: kind)]) }
            }
        }
        return parts
    }

    /// The settings it changes, as the server names them, for its key in the outbox.
    var fieldNames: String {
        let names: [(String, Bool)] = [
            ("units", units != nil), ("week_start", weekStart != nil), ("time_zone", timeZone != nil),
            ("daily_step_goal", dailyStepGoal != nil),
            ("notify_new_activities", notifyNewActivities != nil), ("notify_always", notifyAlways != nil),
            ("notify_run_always", notifyRunAlways != nil), ("notify_run_shoes", notifyRunShoes != nil),
            ("notify_run_rename", notifyRunRename != nil), ("notify_workout", notifyWorkout != nil),
            ("notify_yoga", notifyYoga != nil), ("stretch_reminders", stretchReminders != nil),
            ("stretch_window_h", stretchWindowHours != nil), ("notify_sync_done", notifySyncDone != nil),
            ("check_in_reminders", checkInReminders != nil), ("check_in_reminder_hour", checkInReminderHour != nil),
            (ConditionsChoice.weather.rawValue, lookUpWeather != nil),
            (ConditionsChoice.airQuality.rawValue, lookUpAirQuality != nil),
            (ConditionsChoice.openMeteo.rawValue, lookUpOpenMeteo != nil)
        ]
        let goals = (measurementGoals?.kinds ?? []).map(PreferenceGroup.goalFieldName)
        return (names.filter(\.1).map(\.0) + goals).joined(separator: ",")
    }
}

/// Settings' sections of preferences, each with its own "not sent yet" note.
public enum PreferenceGroup: Sendable, CaseIterable {
    /// Units, the week's first day, the time zone and the daily step goal.
    case general
    case notifications
    case stretch
    /// Each kind's measurement goal.
    case measurementGoals
    /// Weather and air quality lookups.
    case conditions

    /// How the outbox's key for a change to preferences starts (``OutboxOperation/updatePreferences(_:)``):
    /// `preferences:` and the settings it changes, as ``PreferencesUpdate/fieldNames`` names them.
    public static let keyPrefix = "preferences:"

    /// Its settings, as the server names them.
    public var fieldNames: Set<String> {
        switch self {
        case .general: ["units", "week_start", "time_zone", "daily_step_goal"]
        case .notifications:
            ["notify_new_activities", "notify_always", "notify_run_always", "notify_run_shoes", "notify_run_rename",
             "notify_workout", "notify_yoga", "notify_sync_done", "check_in_reminders", "check_in_reminder_hour"]
        case .stretch: ["stretch_reminders", "stretch_window_h"]
        case .measurementGoals: Set(HealthMeasurementKind.allCases.map(Self.goalFieldName))
        case .conditions: Set(ConditionsChoice.allCases.map(\.rawValue))
        }
    }

    /// A kind's goal in an outbox key: `measurement_goals.weight`.
    static func goalFieldName(_ kind: HealthMeasurementKind) -> String {
        "measurement_goals.\(kind.rawValue)"
    }

    /// Whether a change to one of its settings waits in the outbox, from the queued operations'
    /// keys. Read from the outbox rather than by comparing with the server's copy, which is empty
    /// until the first pull after updating to 0.22.0 while changes can already be queued.
    public func waits(amongKeys keys: some Sequence<String>) -> Bool {
        keys.contains { key in
            key.hasPrefix(Self.keyPrefix)
                && key.dropFirst(Self.keyPrefix.count).split(separator: ",").contains { fieldNames.contains(String($0)) }
        }
    }
}
