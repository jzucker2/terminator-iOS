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

    /// The server's categories (payload version 2). A run's name notification and yoga's have
    /// the one Rename text action, the same every time. A run's shoes notification and a
    /// workout's have buttons that differ per notification, so they're registered without any:
    /// the Notification Content Extension adds them from the payload.
    /// Whether actions were on when the categories were last registered (nil: not yet).
    private(set) static var registeredWithActions: Bool?

    /// Registers the categories again if the notification actions switch has changed since
    /// (from the server, or forgotten at log out).
    static func registerCategoriesIfChanged() {
        guard registeredWithActions != FeatureFlag.notificationActions.isEnabled() else { return }
        registerCategories()
    }

    static func registerCategories() {
        let rename = UNTextInputNotificationAction(
            identifier: PushCategory.renameAction, title: "Rename", options: [],
            textInputButtonTitle: "Rename", textInputPlaceholder: "New name"
        )
        let actionsOn = FeatureFlag.notificationActions.isEnabled()
        registeredWithActions = actionsOn
        let renaming = actionsOn ? [rename] : []
        var categories: Set<UNNotificationCategory> = [
            UNNotificationCategory(identifier: PushCategory.runRename, actions: renaming, intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.yoga, actions: renaming, intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.runShoes, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.workout, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.runStretch, actions: [], intentIdentifiers: []),
            // The server's 0.68.0's: no actions; a tap opens Activities, or the injuries named.
            UNNotificationCategory(identifier: PushCategory.syncDone, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.checkIn, actions: [], intentIdentifiers: []),
            UNNotificationCategory(identifier: PushCategory.test, actions: [], intentIdentifiers: [])
        ]
        if !actionsOn {
            categories.insert(UNNotificationCategory(identifier: PushCategory.actionsOff, actions: [], intentIdentifiers: []))
        }
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }
}
