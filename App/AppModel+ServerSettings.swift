import Foundation
import TerminatorKit

// Settings kept on the server: these need the network, and show the server's error when it
// can't be reached (they aren't queued in the outbox).
extension AppModel {
    func updatePreferences(_ update: PreferencesUpdate) async throws {
        let user = try await api.send(API.updatePreferences(update))
        try await engine?.store.applyProfile(user)
    }

    // The switches below are read live, not cached, so a screen keeps them only while it's open.
    // Their saves run one after another here, not on the screen, and a read waits for any save
    // still on its way: Settings left while one saves and opened again reads what it saved, not
    // what was there before.

    /// Runs a save of the live switches after any before it. One still waiting when its login
    /// ends is dropped, never sent with the next login's.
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

    /// Reads the live switches once every save of them has finished, those started while it
    /// waited too.
    private func readingSettings<T>(_ read: () async throws -> T) async throws -> T {
        var waited: Task<Void, Never>?
        while let last = lastSettingsSave, last != waited {
            await last.value
            waited = last
        }
        return try await read()
    }

    /// Each kind's switch and when one was last sent, and "for every run", read live (not cached).
    func notificationSwitches() async throws -> NotificationSwitches {
        try await readingSettings { try await api.send(API.me()).notificationSwitches }
    }

    /// A run's notifications for every run, or only when something's missing; what the server
    /// says it is now. Not cached, like the kinds' switches.
    func setNotifyEveryRun(_ on: Bool) async throws -> Bool {
        try await savingSettings { try await self.api.send(API.updatePreferences(.everyRun(on))).notifyRunAlways }
    }

    /// One kind of notification on or off; what the server says they all are now.
    func setNotifications(_ kind: NotificationKind, on: Bool) async throws -> [NotificationKindSetting] {
        // Not written to the cache: the kinds aren't cached, and an answer arriving after a change
        // to the master switches would put those back.
        try await savingSettings {
            try await self.api.send(API.updatePreferences(.notifications(kind, on: on))).notificationKinds
        }
    }

    /// The post-run stretch's switch and window, read live (not cached), like the switches above.
    func stretchSettings() async throws -> StretchSettings {
        try await readingSettings { try await api.send(API.me()).stretch }
    }

    /// Changes the stretch's switch or window (``PreferencesUpdate/stretch(on:)``,
    /// ``PreferencesUpdate/stretchWindow(hours:)``); what the server says it is now. A change
    /// changes which runs miss a stretch, old ones too: the next pull brings them.
    func setStretch(_ update: PreferencesUpdate) async throws -> StretchSettings {
        let settings = try await savingSettings { try await self.api.send(API.updatePreferences(update)).stretch }
        Task { await refresh() }  // not waited for: the switch answers at once
        return settings
    }

    /// Turns notifications for new activities on (asking iOS first) or off.
    func setNotifications(enabled: Bool) async throws {
        if enabled, usesPush {
            guard try await PushRegistrar.requestAuthorization() else {
                throw APIError.transport("Notifications are off for this app in iOS Settings.")
            }
        }
        try await updatePreferences(PreferencesUpdate(notifyNewActivities: enabled))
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
