import Foundation

public struct UserDTO: Codable, Sendable, Equatable {
    public var id: UUID
    public var email: String
    public var fullName: String?
    public var units: String
    public var weekStart: String
    public var timeFormat: String
    public var notifyNewActivities: Bool
    public var notifyAlways: Bool
    /// The same for runs only (the server's 0.61.0): every run gets its notifications, even
    /// with nothing missing.
    public var notifyRunAlways: Bool
    public var dailyStepGoal: Int?
    // Each kind of notification on its own, and when one was last sent (nil: never).
    public var notifyRunShoes: Bool
    public var notifyRunRename: Bool
    public var notifyWorkout: Bool
    public var notifyYoga: Bool
    /// The post-run stretch (the server's 0.56.0): off, no run misses one and no reminders go.
    public var stretchReminders: Bool
    /// How many hours after a run's end a stretch can start and still count, 1 to 12.
    public var stretchWindowHours: Int
    public var runShoesNotifiedAt: Date?
    public var runRenameNotifiedAt: Date?
    public var workoutNotifiedAt: Date?
    public var yogaNotifiedAt: Date?
    public var runStretchNotifiedAt: Date?
    /// A notification when a Strava sync the user started finishes (the server's 0.68.0), and
    /// when the last went. Off by default, and not under `notify_new_activities`.
    public var notifySyncDone: Bool
    public var syncDoneNotifiedAt: Date?
    /// A daily reminder to check in on a current injury with no check-in that day (the server's
    /// 0.68.0), at `checkInReminderHour` in the account's time zone, and when the last went. Off
    /// by default, and not under `notify_new_activities`.
    public var checkInReminders: Bool
    public var checkInReminderHour: Int
    public var checkInNotifiedAt: Date?
    /// The account's own time zone (the server's 0.69.0), an IANA name such as
    /// `America/New_York`; nil while it uses the server's. Totals' periods, injuries' dates and the
    /// check-in reminder's hour follow it; Home and the rotation follow the phone's `tz`.
    public var timeZone: String?
    /// One of the server's admins (the server's 0.71.0): only they may ask for a full Strava sync.
    public var isSuperuser: Bool = false
    /// The user's goal for each kind of measurement (the server's 0.71.0), by the server's names:
    /// `{"weight": "lose"}`. A kind left out has none. See ``MeasurementGoal/byKind(_:)``.
    public var measurementGoals: [String: String] = [:]
    /// Look up the weather (the National Weather Service) and the air quality (AirNow) at the
    /// start of new outdoor activities, and also from Open-Meteo for whichever of those is on (the
    /// server's 0.84.0). Each is off until turned on: it sends the start's location to that service.
    public var lookUpWeather = false
    public var lookUpAirQuality = false
    public var lookUpOpenMeteo = false

    public static let stretchWindowRange = 1...12
    /// The hours a check-in reminder can go at (the server's 0 to 23).
    public static let checkInReminderHours = 0...23
    /// The most a daily step goal can be (the server's `STEP_GOAL_MAX`).
    public static let stepGoalMax = 100_000

    private enum CodingKeys: String, CodingKey {
        case id, email, units
        case fullName = "full_name"
        case weekStart = "week_start"
        case timeFormat = "time_format"
        case notifyNewActivities = "notify_new_activities"
        case notifyAlways = "notify_always"
        case notifyRunAlways = "notify_run_always"
        case dailyStepGoal = "daily_step_goal"
        case notifyRunShoes = "notify_run_shoes"
        case notifyRunRename = "notify_run_rename"
        case notifyWorkout = "notify_workout"
        case notifyYoga = "notify_yoga"
        case stretchReminders = "stretch_reminders"
        case stretchWindowHours = "stretch_window_h"
        case runShoesNotifiedAt = "run_shoes_notified_at"
        case runRenameNotifiedAt = "run_rename_notified_at"
        case workoutNotifiedAt = "workout_notified_at"
        case yogaNotifiedAt = "yoga_notified_at"
        case runStretchNotifiedAt = "run_stretch_notified_at"
        case notifySyncDone = "notify_sync_done"
        case syncDoneNotifiedAt = "sync_done_notified_at"
        case checkInReminders = "check_in_reminders"
        case checkInReminderHour = "check_in_reminder_hour"
        case checkInNotifiedAt = "check_in_notified_at"
        case timeZone = "time_zone"
        case isSuperuser = "is_superuser"
        case measurementGoals = "measurement_goals"
        case lookUpWeather = "look_up_weather"
        case lookUpAirQuality = "look_up_air_quality"
        case lookUpOpenMeteo = "look_up_open_meteo"
    }
}

/// `PATCH /users/me/preferences`: only the fields set are sent.
public struct PreferencesUpdate: Codable, Sendable, Equatable {
    /// `metric` or `imperial`.
    public var units: String?
    /// `monday` or `sunday`: the first day of a week, for weekly totals.
    public var weekStart: String?
    public var notifyNewActivities: Bool?
    public var notifyAlways: Bool?
    public var notifyRunAlways: Bool?
    /// `0` removes the goal.
    public var dailyStepGoal: Int?
    public var notifyRunShoes: Bool?
    public var notifyRunRename: Bool?
    public var notifyWorkout: Bool?
    public var notifyYoga: Bool?
    public var stretchReminders: Bool?
    public var stretchWindowHours: Int?
    public var notifySyncDone: Bool?
    public var checkInReminders: Bool?
    /// 0 to 23 (``UserDTO/checkInReminderHours``), in the account's time zone (its `time_zone`
    /// on the server since its 0.69.0, else the server's).
    public var checkInReminderHour: Int?
    /// An IANA name, or `""` to go back to the server's (the server's 0.69.0); an unknown name is
    /// a `422`.
    public var timeZone: String?
    /// Goals to set or remove, by kind (the server's 0.71.0), merged into the user's.
    public var measurementGoals: MeasurementGoalChanges?
    public var lookUpWeather: Bool?
    public var lookUpAirQuality: Bool?
    public var lookUpOpenMeteo: Bool?

    public init(
        units: String? = nil, weekStart: String? = nil, notifyNewActivities: Bool? = nil, notifyAlways: Bool? = nil,
        dailyStepGoal: Int? = nil
    ) {
        self.units = units
        self.weekStart = weekStart
        self.notifyNewActivities = notifyNewActivities
        self.notifyAlways = notifyAlways
        self.dailyStepGoal = dailyStepGoal
    }

    /// One kind of notification on or off; the rest stay as they are.
    public static func notifications(_ kind: NotificationKind, on: Bool) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        switch kind {
        case .runShoes: update.notifyRunShoes = on
        case .runRename: update.notifyRunRename = on
        case .workout: update.notifyWorkout = on
        case .yoga: update.notifyYoga = on
        }
        return update
    }

    /// A run's notifications for every run, not only when something's missing (`notify_run_always`).
    public static func everyRun(_ on: Bool) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.notifyRunAlways = on
        return update
    }

    /// The post-run stretch on or off (``StretchSettings``): off, no run misses one either.
    public static func stretch(on: Bool) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.stretchReminders = on
        return update
    }

    /// How long after a run a stretch can wait, in hours (``UserDTO/stretchWindowRange``).
    public static func stretchWindow(hours: Int) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.stretchWindowHours = hours
        return update
    }

    /// A notification when a Strava sync the user started finishes, on or off.
    public static func syncDone(_ on: Bool) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.notifySyncDone = on
        return update
    }

    /// The daily injury check-in reminder on or off.
    public static func checkInReminders(_ on: Bool) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.checkInReminders = on
        return update
    }

    /// The hour the check-in reminder goes at (``UserDTO/checkInReminderHours``).
    public static func checkInReminder(hour: Int) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.checkInReminderHour = hour
        return update
    }

    /// The account's time zone, by its IANA name; nil goes back to the server's.
    public static func timeZone(_ name: String?) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.timeZone = name ?? ""
        return update
    }

    /// One kind's measurement goal; nil removes it. The others stay as they are.
    public static func measurementGoal(_ goal: MeasurementGoal?, for kind: HealthMeasurementKind) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        update.measurementGoals = MeasurementGoalChanges([kind: goal])
        return update
    }

    /// One weather or air quality source's lookups on or off.
    public static func lookUp(_ source: ConditionsChoice, on: Bool) -> PreferencesUpdate {
        var update = PreferencesUpdate()
        switch source {
        case .weather: update.lookUpWeather = on
        case .airQuality: update.lookUpAirQuality = on
        case .openMeteo: update.lookUpOpenMeteo = on
        }
        return update
    }

    private enum CodingKeys: String, CodingKey {
        case units
        case weekStart = "week_start"
        case notifyNewActivities = "notify_new_activities"
        case notifyAlways = "notify_always"
        case notifyRunAlways = "notify_run_always"
        case dailyStepGoal = "daily_step_goal"
        case notifyRunShoes = "notify_run_shoes"
        case notifyRunRename = "notify_run_rename"
        case notifyWorkout = "notify_workout"
        case notifyYoga = "notify_yoga"
        case stretchReminders = "stretch_reminders"
        case stretchWindowHours = "stretch_window_h"
        case notifySyncDone = "notify_sync_done"
        case checkInReminders = "check_in_reminders"
        case checkInReminderHour = "check_in_reminder_hour"
        case timeZone = "time_zone"
        case measurementGoals = "measurement_goals"
        case lookUpWeather = "look_up_weather"
        case lookUpAirQuality = "look_up_air_quality"
        case lookUpOpenMeteo = "look_up_open_meteo"
    }
}

/// `measurement_goals` in `PATCH /users/me/preferences`: each kind's new goal, or `null` to
/// remove it, as `{"weight": "lose", "waist": null}`. The server merges it into the user's.
public struct MeasurementGoalChanges: Codable, Sendable, Equatable {
    /// A kind's new goal; nil removes it.
    public var goals: [HealthMeasurementKind: MeasurementGoal?]

    public init(_ goals: [HealthMeasurementKind: MeasurementGoal?]) {
        self.goals = goals
    }

    /// The kind's new goal; nil when it's removed, or not in the change.
    public func goal(for kind: HealthMeasurementKind) -> MeasurementGoal? {
        goals[kind].flatMap { $0 }
    }

    /// Its kinds in a fixed order (the kinds' own), for a body and an outbox key that don't vary.
    public var kinds: [HealthMeasurementKind] {
        HealthMeasurementKind.allCases.filter { goals.keys.contains($0) }
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        var goals: [HealthMeasurementKind: MeasurementGoal?] = [:]
        for key in container.allKeys {
            guard let kind = HealthMeasurementKind(rawValue: key.stringValue) else { continue }
            // updateValue, not a subscript: setting nil through one would drop the removal.
            goals.updateValue(try container.decodeIfPresent(MeasurementGoal.self, forKey: key), forKey: kind)
        }
        self.goals = goals
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for kind in kinds {
            let key = Key(stringValue: kind.rawValue)
            if let goal = goal(for: kind) {
                try container.encode(goal, forKey: key)
            } else {
                try container.encodeNil(forKey: key)  // removes it, as the server reads null
            }
        }
    }
}
