import Foundation

/// A kind of follow-up notification, each with its own switch on the server, under
/// `notify_new_activities`. Turning one off stops only that kind: a run with its shoes off still
/// gets its name one. Samples ignore the switches. The stretch reminder's switch is
/// ``StretchSettings``, in a section of its own: it also decides whether runs miss a stretch.
public enum NotificationKind: String, CaseIterable, Sendable, Identifiable {
    case runShoes, runRename, workout, yoga

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .runShoes: "A run's shoes"
        case .runRename: "A run's name"
        case .workout: "A workout's preset"
        case .yoga: "A yoga session's name"
        }
    }
}

/// One kind's switch, and when one of that kind was last sent (when Apple took it for one of
/// the user's phones; nil until one has been).
public struct NotificationKindSetting: Sendable, Equatable, Identifiable {
    public var kind: NotificationKind
    public var isOn: Bool
    public var lastSent: Date?

    public var id: NotificationKind { kind }
}

public extension UserDTO {
    /// Each kind's switch and when one was last sent.
    var notificationKinds: [NotificationKindSetting] {
        [
            NotificationKindSetting(kind: .runShoes, isOn: notifyRunShoes, lastSent: runShoesNotifiedAt),
            NotificationKindSetting(kind: .runRename, isOn: notifyRunRename, lastSent: runRenameNotifiedAt),
            NotificationKindSetting(kind: .workout, isOn: notifyWorkout, lastSent: workoutNotifiedAt),
            NotificationKindSetting(kind: .yoga, isOn: notifyYoga, lastSent: yogaNotifiedAt)
        ]
    }

    /// What Settings › Notifications reads live: each kind's switch, and runs' "for every run".
    var notificationSwitches: NotificationSwitches {
        NotificationSwitches(kinds: notificationKinds, everyRun: notifyRunAlways)
    }

    var stretch: StretchSettings {
        StretchSettings(isOn: stretchReminders, windowHours: stretchWindowHours, lastSent: runStretchNotifiedAt)
    }
}

/// The notification switches Settings reads from the server rather than the cache.
public struct NotificationSwitches: Sendable, Equatable {
    public var kinds: [NotificationKindSetting]
    /// `notify_run_always`: a run's notifications for every run, not only when something's missing.
    public var everyRun: Bool

    public init(kinds: [NotificationKindSetting], everyRun: Bool) {
        self.kinds = kinds
        self.everyRun = everyRun
    }
}

/// The post-run stretch (the server's 0.56.0): on, a run with no workout named with "stretch"
/// starting within `windowHours` of its end is missing one, and gets a reminder about an hour
/// after it ends. Off, no run misses one and no reminders go.
public struct StretchSettings: Sendable, Equatable {
    /// The reminder's name, as the server words it (its "Wording" table): Settings' switch.
    public static let title = "Stretch after a run"

    public var isOn: Bool
    /// 1 to 12 (``UserDTO/stretchWindowRange``).
    public var windowHours: Int
    /// When the last reminder went (nil: never).
    public var lastSent: Date?

    public init(isOn: Bool, windowHours: Int, lastSent: Date?) {
        self.isOn = isOn
        self.windowHours = windowHours
        self.lastSent = lastSent
    }
}
