import Foundation

/// A kind of follow-up notification, each with its own switch on the server (its 0.51.0), under
/// `notify_new_activities`. Turning one off stops only that kind: a run with its shoes off still
/// gets its name one. Samples ignore the switches.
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
    /// Each kind's switch and last time, or nil from a server older than 0.51.0, which sends none.
    var notificationKinds: [NotificationKindSetting]? {
        guard let shoes = notifyRunShoes, let rename = notifyRunRename, let workout = notifyWorkout, let yoga = notifyYoga
        else { return nil }
        return [
            NotificationKindSetting(kind: .runShoes, isOn: shoes, lastSent: runShoesNotifiedAt),
            NotificationKindSetting(kind: .runRename, isOn: rename, lastSent: runRenameNotifiedAt),
            NotificationKindSetting(kind: .workout, isOn: workout, lastSent: workoutNotifiedAt),
            NotificationKindSetting(kind: .yoga, isOn: yoga, lastSent: yogaNotifiedAt)
        ]
    }
}
