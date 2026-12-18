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
    }
}
