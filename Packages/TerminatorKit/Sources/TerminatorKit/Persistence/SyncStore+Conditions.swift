import Foundation
import SwiftData

// An activity's weather and air quality at its start (`GET /activities/{id}/conditions`). Only
// shown, never changed here, so there's no outbox to respect: each answer replaces the last.
extension SyncStore {
    /// Keeps the server's answer on the activity, so its page shows it offline. Nothing if the
    /// activity isn't cached (gone since, or the cache wiped by a log out meanwhile), and no save
    /// when it's the same as kept, so the page isn't redrawn for nothing.
    public func applyConditions(_ conditions: ActivityConditions, to activityID: UUID) throws {
        let id = activityID
        var descriptor = FetchDescriptor<CachedActivity>(predicate: #Predicate { $0.remoteID == id })
        descriptor.fetchLimit = 1
        guard let row = try modelContext.fetch(descriptor).first else { return }
        let data = try JSONCoding.makeEncoder().encode(conditions)
        guard row.conditionsData != data else { return }
        row.conditionsData = data
        try modelContext.save()
    }
}
