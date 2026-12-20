import Foundation
import TerminatorKit

extension AppModel {
    /// Reads Records for `period` (`GET /activities/records`, the server's 0.77.0) and keeps the
    /// answer (``CachedRecords``), which Records shows from the cache, offline too. They come from
    /// the server's table of best efforts, which the phone's cache can't work out.
    func loadRecords(_ period: RecordsPeriod) async throws {
        let session = sessionNumber
        let records = try await api.send(API.activityRecords(period))
        // Logged out meanwhile: the answer is the last user's, so it isn't kept for the next.
        guard session == sessionNumber, let store = engine?.store else { return }
        try await store.applyRecords(records, period: period)
        // A log out raises the session before it waits, then wipes the store. The write above is
        // sent first, but Swift doesn't promise an actor runs its jobs in the order they came, so
        // if the wipe went first, the write would leave the last user's records for the next.
        if session != sessionNumber { try? await store.forgetRecords(period) }
    }

    /// A page of the runs in `period` whose best efforts Records may be missing (no full details
    /// stored, or outdated ones), newest first. Online only: it's a short list to act on, not kept.
    func runsWithoutDetails(_ period: RecordsPeriod = .allTime, cursor: String? = nil) async throws -> ActivityPage {
        try await api.send(API.runsWithoutDetails(period, cursor: cursor))
    }

    /// Opens a record's run, or one without full details, on Activities: Records, a sheet over
    /// every tab, closes so the run shows. One older than the cache is read from the server.
    func openFromRecords(_ id: UUID) async {
        showsRecords = false
        await openActivity(id)
    }
}
