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
        openedInjuryID = nil  // a check-in reminder's injury page, else both would open
        openedGearID = nil  // and a link's gear page
        showsTotals = false  // a sheet over every tab, which would hide Settings
        showsRecords = false  // and so is Records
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

    /// `localID`: the form's, the same each time it saves, so it's added once. Likewise a check-in's.
    func addInjury(_ fields: InjuryFields, localID: UUID) async throws {
        try await engine?.addInjury(fields, localID: localID)
    }

    func updateInjury(_ localID: UUID, _ fields: InjuryFields) async throws {
        try await engine?.updateInjury(localID, fields)
    }

    func deleteInjury(_ localID: UUID) async throws {
        try await engine?.deleteInjury(localID)
    }

    func checkIn(_ injuryLocalID: UUID, _ fields: CheckInFields, localID: UUID) async throws {
        try await engine?.checkIn(injuryLocalID, fields, localID: localID)
    }

    func deleteCheckIn(_ localID: UUID) async throws {
        try await engine?.deleteCheckIn(localID)
    }

    /// An injury's course (``API/injuryCourse(_:filter:)``), read from the server as it shows:
    /// online only, and not cached. One made here that hasn't reached the server has none yet.
    func injuryCourse(_ remoteID: UUID?, filter: CourseFilter) async throws -> [CourseDayDTO] {
        guard let remoteID else {
            throw APIError.transport("This injury hasn't reached the server yet. Its course shows once it has.")
        }
        return try await api.send(API.injuryCourse(remoteID, filter: filter))
    }
}
