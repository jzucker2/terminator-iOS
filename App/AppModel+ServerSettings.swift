import Foundation
import TerminatorKit

// Settings › Notifications' actions. The switches themselves are preferences: they change from
// the cache, through the outbox (``setPreferences(_:)``). Samples and tests need the network.
extension AppModel {
    /// Runs a change to the name presets after any before it, so their answers can't arrive out
    /// of order. One still waiting when its login ends is dropped, never sent with the next
    /// login's.
    func savingSettings<T: Sendable>(_ save: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = lastSettingsSave
        let session = sessionNumber
        let saving = Task { @MainActor in
            await before?.value
            guard session == self.sessionNumber else { throw APIError.notLoggedIn }
            return try await save()
        }
        lastSettingsSave = Task { _ = try? await saving.value }
        return try await saving.value
    }

    /// Turns notifications for new activities on (asking iOS first) or off.
    func setNotifications(enabled: Bool) async throws {
        if enabled, usesPush {
            guard try await PushRegistrar.requestAuthorization() else {
                throw APIError.transport("Notifications are off for this app in iOS Settings.")
            }
        }
        try await setPreferences(PreferencesUpdate(notifyNewActivities: enabled))
    }

    /// A test notification, or a sample of the newest run's, workout's or yoga session's.
    func sendTestPush(sample: SampleKind? = nil) async throws -> JobAccepted {
        try await api.send(API.testPush(sample: sample))
    }

    /// Has the server send an activity's own notifications again (not a sample: their buttons
    /// change it), and says how it went in ``notifyAgain``. Online only, on a tap, like a sample:
    /// nothing is stored, so it isn't queued. One already on its way isn't sent again.
    func sendNotificationsAgain(_ activityID: UUID) async {
        guard notifyAgain[activityID]?.sending != true else { return }
        let session = sessionNumber
        notifyAgain[activityID] = NotifyAgainState(sending: true, message: nil)
        let message: String
        do {
            let job = try await api.send(API.notifyAgain(activityID))
            message = job.alreadyQueued
                ? "They're already on their way."
                : "Sent to your phones: they should arrive in a moment."
        } catch {
            message = error.localizedDescription
        }
        guard session == sessionNumber else { return }  // logged out meanwhile
        notifyAgain[activityID] = NotifyAgainState(sending: false, message: message)
    }
}

/// An activity's "send its notifications again": on its way, and what came of the last.
struct NotifyAgainState: Equatable {
    var sending: Bool
    var message: String?
}

/// What the last Health upload did, for Settings.
struct HealthUploadSummary: Equatable {
    var finishedAt = Date.now
    var samples = 0
    var deleted = 0
    var days = 0
    var refused = 0
    var error: String?
}
