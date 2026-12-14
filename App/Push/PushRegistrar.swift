import Foundation
import OSLog
import TerminatorKit
import UIKit
import UserNotifications

/// Asking for permission, registering with APNs, and the notification categories. The device
/// token itself arrives in ``AppDelegate``.
@MainActor
enum PushRegistrar {
    private static let tokenKey = "pushToken"

    /// Development builds get their tokens from APNs' sandbox; the server needs to know which.
    static var isSandbox: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    /// The last token APNs gave, as hex. Sent at login and whenever it changes.
    static var lastToken: String? {
        get { UserDefaults.standard.string(forKey: tokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: tokenKey) }
    }

    static func requestAuthorization() async throws -> Bool {
        let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        if granted {
            UIApplication.shared.registerForRemoteNotifications()
        }
        return granted
    }

    /// On each launch: APNs may hand out a new token, so register again if allowed.
    static func registerIfAuthorized() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    /// The server's categories. Runs and yoga can be renamed from the notification by typing a
    /// name. The Notification Content Extension replaces these actions with the payload's own
    /// (shoes, presets, renaming), since those differ per notification; these are what shows
    /// if it doesn't run.
    static func registerCategories() {
        let rename = UNTextInputNotificationAction(
            identifier: PushCategory.renameAction, title: "Rename", options: [],
            textInputButtonTitle: "Rename", textInputPlaceholder: "New name"
        )
        let actionsOn = FeatureFlag.notificationActions.isEnabled()
        let renaming = actionsOn ? [rename] : []
        var categories: Set<UNNotificationCategory> = [
            UNNotificationCategory(identifier: PushCategory.run, actions: renaming, intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.yoga, actions: renaming, intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.workout, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.test, actions: [], intentIdentifiers: [])
        ]
        if !actionsOn {
            categories.insert(UNNotificationCategory(identifier: PushCategory.actionsOff, actions: [], intentIdentifiers: []))
        }
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }
}
