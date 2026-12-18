import Foundation
import TerminatorKit

// Settings › Preferences and Notifications: units, the week's first day, the step goal, the
// notification switches and the stretch reminder change offline (0.22.0); name presets still
// need the network (the roadmap's "Name presets offline").
extension AppModel {
    /// Changes preferences: shown at once from the cache, and queued in the outbox a setting at a
    /// time, so it works offline; a refusal puts the server's back and says so in the sync
    /// banner. Then a sync, not waited for: it sends the change, and its pull brings what the
    /// change affects (Home's week and goal, which runs miss a stretch).
    func setPreferences(_ update: PreferencesUpdate) async throws {
        guard let engine else { return }
        try await engine.changePreferences(update)
        Task { await refresh() }
    }

    /// Replaces one sport type's names, in order; none removes the sport type.
    func setNamePresets(sport: String, names: [String]) async throws {
        try await changeNamePresets(API.setNamePresets(sport: sport, names: names))
    }

    func removeNamePresets(sport: String) async throws {
        try await changeNamePresets(API.removeNamePresets(sport: sport))
    }

    /// Back to the server's defaults.
    func resetNamePresets() async throws {
        try await changeNamePresets(API.resetNamePresets())
    }

    /// Sends a change and keeps the server's answer as the presets. Which activities miss a name
    /// depends on them, so activities are pulled again (`/changes` says `refetch_activities`).
    private func changeNamePresets(_ endpoint: Endpoint<NamePresets>) async throws {
        let session = sessionNumber
        let presets = try await savingSettings { try await self.api.send(endpoint) }
        guard phase == .loggedIn, session == sessionNumber else { return }
        namePresetsChanges += 1
        namePresets = presets
        Task { await refresh() }
    }
}
