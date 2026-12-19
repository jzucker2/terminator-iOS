import Foundation
import UserNotifications

/// After a notification's button: a notification saying the server refused the change, and why,
/// since the app may not be open to show it (iOS wakes it in the background for the tap). Tapped,
/// it opens the activity, as the notification the button was on would.
enum RefusedChangeNotice {
    static func show(_ messages: [String], activityID: UUID) async {
        let content = UNMutableNotificationContent()
        content.title = messages.count == 1 ? "The server refused a change" : "The server refused \(messages.count) changes"
        content.body = messages.joined(separator: "\n")
        content.threadIdentifier = "terminator.activities"
        // As the server's payload, so a tap opens the activity the usual way.
        content.userInfo = ["terminator": ["v": 2, "event": "change.refused", "activity_id": activityID.uuidString.lowercased()]]
        let request = UNNotificationRequest(identifier: "terminator.refused.\(activityID.uuidString)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
