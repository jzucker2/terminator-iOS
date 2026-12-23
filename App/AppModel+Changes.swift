import Foundation
import TerminatorKit
import UserNotifications

// Changes to the user's data: cache first, and the engine sends them when it can.
extension AppModel {
    func rename(activity id: UUID, to name: String, onStrava: Bool, preset: Bool = false) async throws {
        try await engine?.renameActivity(id, to: name, onStrava: onStrava, preset: preset)
        removeNotifications(DeliveredNotification.naming(id))
    }

    func edit(activity id: UUID, _ edit: ActivityEdit) async throws {
        try await engine?.editActivity(id, edit)
        if edit.gearID != nil || edit.removeGear {
            removeNotifications(DeliveredNotification.shoes(id))
        }
    }

    /// A notification asking for what was just given (a name, shoes) is done with, however it
    /// was given. A run has two: acting on one leaves the other, which still asks for its part.
    private func removeNotifications(_ identifiers: [String]) {
        guard usesPush else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    /// `localID`: the form's, the same each time it saves, so it's added once.
    func addMeasurement(_ measurement: NewMeasurement, localID: UUID) async throws {
        try await engine?.addMeasurement(measurement, localID: localID)
    }

    func deleteMeasurement(localID: UUID) async throws {
        try await engine?.deleteMeasurement(localID: localID)
    }

    func deleteDay(_ day: DayKey) async throws {
        try await engine?.deleteDay(day)
    }

    static let refusalsSeenKey = "sync.refusalsSeenUntil"

    /// Home's banner of refused changes, dismissed: they stay listed in Settings › Sync.
    func markRefusalsSeen() {
        refusalsSeenUntil = .now
        UserDefaults.standard.set(refusalsSeenUntil, forKey: Self.refusalsSeenKey)
    }

    func dismissSyncIssues() async {
        try? await engine?.store.dismissIssues()
    }
}
