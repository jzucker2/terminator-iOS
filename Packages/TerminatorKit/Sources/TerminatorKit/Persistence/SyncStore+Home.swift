import Foundation
import SwiftData

// What Home shows from `GET /home`. Nothing in it is changed here, so there's no outbox to
// respect: each answer replaces the last.
extension SyncStore {
    /// Stores the server's answer, or forgets the last one (nil: a server without `/home`).
    public func applyHome(_ dto: HomeDTO?, fetchedAt: Date = .now) throws {
        try modelContext.delete(model: CachedHome.self)
        if let dto {
            modelContext.insert(CachedHome(dto, fetchedAt: fetchedAt))
        }
        try modelContext.save()
    }
}
