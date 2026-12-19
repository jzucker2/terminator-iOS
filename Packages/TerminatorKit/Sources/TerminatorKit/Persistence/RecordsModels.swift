import Foundation
import SwiftData

/// The server's last answer to `GET /activities/records` for one period (all time, or a year),
/// kept so Records shows offline what it said last (SchemaV13, 0.33.0). Records come from the
/// server's table of best efforts, which the phone can't work out from its cache: it holds only
/// the newest activities, and best efforts only for runs whose full details it fetched.
///
/// Kept whole rather than as rows, like the rotation on ``CachedHome``: it's only shown, never
/// queried or changed here. Each answer replaces the period's last one.
@Model
public final class CachedRecords {
    /// ``RecordsPeriod/key``: "all", or a year ("2026").
    @Attribute(.unique) public var period: String
    /// When the server answered.
    public var fetchedAt: Date
    /// The answer (an ``ActivityRecordsDTO``, as JSON).
    public var data: Data

    init(period: RecordsPeriod, records: ActivityRecordsDTO, fetchedAt: Date) throws {
        self.period = period.key
        self.fetchedAt = fetchedAt
        data = try JSONCoding.makeEncoder().encode(records)
    }

    /// The answer, or nil if it can't be read back.
    public var records: ActivityRecordsDTO? {
        try? JSONCoding.makeDecoder().decode(ActivityRecordsDTO.self, from: data)
    }
}
