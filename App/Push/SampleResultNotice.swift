import UserNotifications

/// After a sample notification's button: a notification saying what it would have done, since
/// the app may not be open to show it (iOS can wake it in the background for the tap).
enum SampleResultNotice {
    static func show(_ summary: String) async {
        let content = UNMutableNotificationContent()
        content.title = "Sample: nothing changed"
        content.body = summary
        content.threadIdentifier = "terminator.activities"
        let request = UNNotificationRequest(identifier: "terminator.sample.result", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}
