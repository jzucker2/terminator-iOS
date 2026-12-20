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
        let arguments = ProcessInfo.processInfo.arguments
        if !arguments.contains(AppConfiguration.uiTestingArgument) {
            MetricKitReceiver.start(model: model)  // iOS's crash and performance reports
        }
        if arguments.contains(AppConfiguration.uiTestingArgument) {
            // UI tests wait for animations after every tap: without them each step is quicker,
            // and there's nothing half-drawn to look at.
            UIView.setAnimationsEnabled(false)
        }
        Task { [model] in
            await model.start()
            if arguments.contains(AppConfiguration.uiTestingArgument), arguments.contains(AppConfiguration.uiTestingLoggedInArgument) {
                // Through the login screen's own code, against the fake server: only the typing is skipped.
                try? await model.logIn(server: "http://localhost:8847", email: "ada@example.com", password: "password")
            }
        }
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
    // The completion-handler forms, not the async ones: an async one can finish on a background
    // thread, and UIKit asserts when its answer reaches it there ("Call must be made on main
    // thread"), as a notification arriving while the app was open showed. These answer on the
    // thread iOS called on, and do the app's work on the main actor.

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Read what's needed here: the response itself can't cross to the main actor.
        let action = response.actionIdentifier
        let text = (response as? UNTextInputNotificationResponse)?.userText
        guard let payload = PushPayload.from(userInfo: response.notification.request.content.userInfo) else {
            completionHandler()
            return
        }
        let done = UncheckedCompletion(completionHandler)
        Task { @MainActor in
            await model.handleNotification(payload, action: action, text: text)
            done.call()  // on the main thread, where UIKit wants it
        }
    }
}

/// iOS's completion handler, carried to the main actor and called there once. It isn't marked
/// Sendable by the SDK, but calling it on the main thread is what UIKit asks.
private struct UncheckedCompletion: @unchecked Sendable {
    let call: () -> Void
    init(_ call: @escaping () -> Void) { self.call = call }
}
