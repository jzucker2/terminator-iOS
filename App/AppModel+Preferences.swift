import Foundation
import TerminatorKit

// Settings › Preferences: units, the week's first day, the step goal and name presets. Online
// only, like the other settings kept on the server: each shows the server's error when it can't
// be reached (queueing them is the roadmap's "Preferences offline").
extension AppModel {
    /// Units, the week's first day or the step goal: saved after any other settings save, and
    /// written to the cache with the answer. The week's first day and the goal change Home's
    /// week and steps, so Home is pulled again.
    func setPreferences(_ update: PreferencesUpdate) async throws {
        try await savingSettings { try await self.updatePreferences(update) }
        if update.weekStart != nil || update.dailyStepGoal != nil {
            Task { await refresh() }  // not waited for: the setting answers at once
        }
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
        namePresets = presets
        Task { await refresh() }
    }
}
