import OSLog
import TerminatorKit
import UIKit
import UserNotifications

/// Owns the ``AppModel``, so it exists from launch: HealthKit's background delivery and
/// notification actions can wake the app without any UI.
final class AppDelegate: NSObject, UIApplicationDelegate {
    let model = AppModel()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        if model.usesPush {
            UNUserNotificationCenter.current().delegate = self
            PushRegistrar.registerCategories()
        }
        Task { await LogArchive.shared.startLaunch() }
        Task { await model.start() }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await model.didReceivePushToken(deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        // Expected in the simulator without a push setup, and without the entitlement.
        Log.push.error("Push registration failed: \(error.localizedDescription, privacy: .public)")
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        // Read what's needed here: the response itself can't cross to the main actor.
        let action = response.actionIdentifier
        let text = (response as? UNTextInputNotificationResponse)?.userText
        guard let payload = PushPayload.from(userInfo: response.notification.request.content.userInfo) else { return }
        await model.handleNotification(payload, action: action, text: text)
    }
}
