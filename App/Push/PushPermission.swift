import UserNotifications

/// What iOS lets the app do with notifications, as Settings › Notifications needs it: ask,
/// send the user to iOS Settings, or show the server's switches.
enum PushPermission: Equatable {
    /// Not asked yet: the app can show iOS's prompt.
    case notAsked
    /// Refused (or turned off in iOS Settings): iOS won't ask again, only Settings can change it.
    case denied
    /// Allowed, fully or quietly (provisional, ephemeral): the switches do something.
    case allowed

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notAsked
        case .denied: self = .denied
        default: self = .allowed  // authorized, provisional, ephemeral, and any later kind of yes
        }
    }

    static func current() async -> PushPermission {
        PushPermission(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
    }
}
