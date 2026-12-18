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
        notifyAgain[activityID] = ActivityRequestState(sending: true, message: nil)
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
        notifyAgain[activityID] = ActivityRequestState(sending: false, message: message)
    }

    /// Has the server get an activity's full details from Strava (the server's 0.68.0), and
    /// stores the activity it answers with; says how it went in ``fullDetails``. When Strava's
    /// limit is used up (429), asks for them in the background instead, which a later sync
    /// brings. Online only, on a tap: nothing of the user's changes, so nothing to queue.
    func getFullDetails(_ activityID: UUID) async {
        guard fullDetails[activityID]?.sending != true else { return }
        let session = sessionNumber
        fullDetails[activityID] = ActivityRequestState(sending: true, message: nil)
        let message: String?
        do {
            let activity = try await api.send(API.fetchDetails(activityID))
            guard session == sessionNumber else { return }
            try await engine?.store.storeActivity(activity)
            message = nil  // the page shows them, and the button goes
        } catch APIError.http(status: 429, _) {
            message = await queueFullDetails(activityID)
        } catch {
            message = error.localizedDescription
        }
        guard session == sessionNumber else { return }  // logged out meanwhile
        fullDetails[activityID] = ActivityRequestState(sending: false, message: message)
    }

    /// An activity's laps, splits and best efforts, when the server has fetched its full details
    /// and the cache doesn't have them yet: a sync brings only what a list has, and they come
    /// only from the activity's own `GET` (in `raw`). Quietly: offline or failing, the page shows
    /// what it has, and asks again next time it opens. One asked for while another is on its way
    /// is read once that ends. The read runs on its own task, so a page closing (or its task
    /// starting again for newer details) doesn't cancel it halfway.
    func loadDetails(_ activityID: UUID) async {
        guard !isOffline, let store = engine?.store else { return }
        guard !loadingDetails.contains(activityID) else {
            detailsAskedAgain.insert(activityID)
            return
        }
        loadingDetails.insert(activityID)
        let session = sessionNumber
        await Task { @MainActor in
            // One from an earlier login leaves the bookkeeping to the new one's reads.
            defer { if session == sessionNumber { loadingDetails.remove(activityID) } }
            repeat {
                detailsAskedAgain.remove(activityID)
                do {
                    let activity = try await api.send(API.activity(activityID))
                    guard session == sessionNumber else { return }
                    try await store.storeActivity(activity)  // an older answer than what's stored is dropped
                } catch {
                    Log.sync.error("Couldn't read an activity's details: \(error.localizedDescription, privacy: .public)")
                }
            } while detailsAskedAgain.contains(activityID) && session == sessionNumber
        }.value
    }

    private func queueFullDetails(_ activityID: UUID) async -> String {
        do {
            let job = try await api.send(API.queueDetails(activityID))
            return job.alreadyQueued
                ? "Strava is busy: they're already waiting to be fetched in the background."
                : "Strava is busy: the server will fetch them in the background, and they'll show after a sync."
        } catch {
            return error.localizedDescription
        }
    }
}

/// An activity's "send its notifications again" or "get its full details": on its way, and what
/// came of the last.
struct ActivityRequestState: Equatable {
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
