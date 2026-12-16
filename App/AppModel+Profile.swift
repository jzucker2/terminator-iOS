import Foundation
import TerminatorKit

// The Profile tab's actions. Gear settings, injuries and check-ins change the cache at once and
// are sent through the outbox (offline first); refreshing gear from Strava needs the server.
extension AppModel {
    /// Opens Settings, on top of the Profile tab: from its root, as Settings opens from there,
    /// whatever page (an injury, gear) was pushed on it before.
    func openSettings() {
        selectedTab = .profile
        profileStackID = UUID()
        showsSettings = true
    }

    func changeGear(_ id: String, _ change: GearChange) async throws {
        try await engine?.changeGear(id, change)
    }

    /// Asks the server to fetch it from Strava again (its distance, name, retired); the new
    /// details arrive with a later sync.
    func refreshGear(_ id: String) async throws {
        _ = try await api.send(API.refreshGear(id))
    }

    /// Replaces the workout rotation's rules (no days removes it).
    func setRotation(_ rules: RotationRules) async throws {
        try await engine?.setRotation(rules)
    }

    func addInjury(_ fields: InjuryFields) async throws {
        try await engine?.addInjury(fields)
    }

    func updateInjury(_ localID: UUID, _ fields: InjuryFields) async throws {
        try await engine?.updateInjury(localID, fields)
    }

    func deleteInjury(_ localID: UUID) async throws {
        try await engine?.deleteInjury(localID)
    }

    func checkIn(_ injuryLocalID: UUID, _ fields: CheckInFields) async throws {
        try await engine?.checkIn(injuryLocalID, fields)
    }

    func deleteCheckIn(_ localID: UUID) async throws {
        try await engine?.deleteCheckIn(localID)
    }
}
