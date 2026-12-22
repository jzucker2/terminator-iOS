import Foundation
import TerminatorKit

/// What's saved on the phone, for Settings › Sync › Saved data.
struct SavedDataSummary: Equatable {
    var saved: SavedDataCounts
    /// What freeing up space would remove.
    var older: SavedDataCounts
    /// On disk, in bytes; nil while the app runs from memory.
    var size: Int64?
}

extension AppModel {
    func savedData() async -> SavedDataSummary? {
        guard let engine, let saved = try? await engine.savedData(), let older = try? await engine.olderSavedData() else { return nil }
        return SavedDataSummary(saved: saved, older: older, size: savedDataSize)
    }

    /// The saved data's size on disk, in bytes; nil while the app runs from memory.
    var savedDataSize: Int64? {
        guard container.configurations.first?.isStoredInMemoryOnly == false else { return nil }
        return TerminatorStore.sizeOnDisk(at: storeURL)
    }

    /// Removes the older activities, measurements and days the list and the charts have read;
    /// they're read again when asked for.
    func freeUpSpace() async throws {
        guard let engine else { return }
        // Whatever comes of it: the reads it stopped can go on, and the list and charts ask again.
        defer { forgetHistoryReads() }
        let dropped = try await engine.freeUpSpace()
        selectedActivityID = nil  // it may be one of those removed
        Log.sync.notice("Freed up space: \(dropped.activities) activities, \(dropped.measurements) measurements, \(dropped.days) days")
    }
}
