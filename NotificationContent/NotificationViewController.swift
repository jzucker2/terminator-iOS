import TerminatorKit
import UIKit
import UserNotifications
import UserNotificationsUI

/// Shows the buttons of a run's shoes notification (`terminator.run.shoes`) or a workout's
/// (`terminator.workout`), built from the payload: the shoes, or the name presets. Those differ
/// for each notification, so the categories the app registers can't list them. (A run's name
/// notification and yoga's have a fixed Rename action instead, and don't come here.)
///
/// Tapping one wakes the app in the background (the actions have no `.foreground`), and the app
/// sends the change through its outbox. This extension never calls the server, so it needs no
/// login and shares nothing with the app.
final class NotificationViewController: UIViewController, UNNotificationContentExtension {
    override func viewDidLoad() {
        super.viewDidLoad()
        // Nothing of its own to show: the notification's title and body show below it.
        preferredContentSize = CGSize(width: view.bounds.width, height: 1)
    }

    func didReceive(_ notification: UNNotification) {
        // Without a payload this app understands, the category's own actions stay.
        guard let payload = PushPayload.from(userInfo: notification.request.content.userInfo) else { return }
        Task {
            // The "Notification actions" switch is off: the app would ignore the taps, so keep
            // the category's own actions (none, then).
            let categories = await UNUserNotificationCenter.current().notificationCategories()
            guard !categories.contains(where: { $0.identifier == PushCategory.actionsOff }) else { return }
            extensionContext?.notificationActions = payload.choices.map(Self.action)
        }
    }

    private static func action(for choice: NotificationChoice) -> UNNotificationAction {
        if choice.takesText {
            return UNTextInputNotificationAction(
                identifier: choice.identifier, title: choice.title, options: [],
                textInputButtonTitle: "Rename", textInputPlaceholder: "New name"
            )
        }
        return UNNotificationAction(identifier: choice.identifier, title: choice.title, options: [])
    }
}
