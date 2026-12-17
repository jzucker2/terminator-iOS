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
        return parts
    }

    /// The settings it changes, as the server names them, for its key in the outbox.
    var fieldNames: String {
        let names: [(String, Bool)] = [
            ("units", units != nil), ("week_start", weekStart != nil), ("daily_step_goal", dailyStepGoal != nil),
            ("notify_new_activities", notifyNewActivities != nil), ("notify_always", notifyAlways != nil),
            ("notify_run_always", notifyRunAlways != nil), ("notify_run_shoes", notifyRunShoes != nil),
            ("notify_run_rename", notifyRunRename != nil), ("notify_workout", notifyWorkout != nil),
            ("notify_yoga", notifyYoga != nil), ("stretch_reminders", stretchReminders != nil),
            ("stretch_window_h", stretchWindowHours != nil)
        ]
        return names.filter(\.1).map(\.0).joined(separator: ",")
    }
}
