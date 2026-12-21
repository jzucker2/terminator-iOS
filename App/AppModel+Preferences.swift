import Foundation
import TerminatorKit

// Settings › Preferences and Notifications: units, the week's first day, the step goal, the
// notification switches and the stretch reminder change offline (0.22.0), and name presets too
// (0.43.0), but for going back to their defaults.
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

    /// Replaces one sport type's names, in order; none removes the sport type. Shown at once
    /// from the cache and queued, so it works offline; a refusal puts the server's back and says
    /// so in the sync banner. Which activities need a name depends on the presets: the pull after
    /// it's sent brings them (`/changes` says `refetch_activities`).
    func setNamePresets(sport: String, names: [String]) async throws {
        guard let engine else { return }
        try await engine.changeNamePresets(NamePresetChange(sport: sport, names: names))
        Task { await refresh() }
    }

    func removeNamePresets(sport: String) async throws {
        try await setNamePresets(sport: sport, names: [])
    }

    /// Back to the server's defaults: online only, since only the server knows them, and once
    /// what's queued for the presets is sent.
    func resetNamePresets() async throws {
        guard let engine else { return }
        try await savingSettings { try await engine.resetNamePresets() }
        Task { await refresh() }
    }
}
