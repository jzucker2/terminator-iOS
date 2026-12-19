import Foundation
import TerminatorKit

extension AppModel {
    /// Reads Records for `period` (`GET /activities/records`, the server's 0.77.0) and keeps the
    /// answer (``CachedRecords``), which Records shows from the cache, offline too. They come from
    /// the server's table of best efforts, which the phone's cache can't work out.
    func loadRecords(_ period: RecordsPeriod) async throws {
        let session = sessionNumber
        let records: ActivityRecordsDTO
        do {
            records = try await api.send(API.activityRecords(period))
        } catch APIError.http(status: 404, _) {
            // The app still supports servers back to 0.73.0, which don't have records.
            throw RecordsError.serverTooOld
        }
        // Logged out meanwhile: the answer is the last user's, so it isn't kept for the next.
        guard session == sessionNumber, let store = engine?.store else { return }
        try await store.applyRecords(records, period: period)
    }

    /// A page of the runs whose best efforts Records may be missing (no full details stored, or
    /// outdated ones), newest first. Online only: it's a short list to act on, not kept.
    func runsWithoutDetails(cursor: String? = nil) async throws -> ActivityPage {
        try await api.send(API.runsWithoutDetails(cursor: cursor))
    }

    /// Opens a record's run, or one without full details, on Activities: Records, a sheet over
    /// every tab, closes so the run shows. One older than the cache is read from the server.
    func openFromRecords(_ id: UUID) async {
        showsRecords = false
        await openActivity(id)
    }
}

/// Why Records can't be read, beyond what the request says.
enum RecordsError: LocalizedError {
    /// A server older than 0.77.0, which has no `GET /activities/records`.
    case serverTooOld

    var errorDescription: String? {
        "This server doesn't have records yet. They need its version 0.77.0 or later."
    }
}
