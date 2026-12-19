import Foundation
import SwiftData

// What Records shows from `GET /activities/records`. Nothing in it is changed here, so there's no
// outbox to respect: each answer replaces the period's last one.
extension SyncStore {
    /// Stores the server's answer for `period`, in place of the one before.
    public func applyRecords(_ records: ActivityRecordsDTO, period: RecordsPeriod, fetchedAt: Date = .now) throws {
        let key = period.key
        try modelContext.delete(model: CachedRecords.self, where: #Predicate { $0.period == key })
        modelContext.insert(try CachedRecords(period: period, records: records, fetchedAt: fetchedAt))
        try modelContext.save()
    }

    /// Forgets `period`'s kept answer: one stored for an account that has since logged out.
    public func forgetRecords(_ period: RecordsPeriod) throws {
        let key = period.key
        try modelContext.delete(model: CachedRecords.self, where: #Predicate { $0.period == key })
        try modelContext.save()
    }
}
