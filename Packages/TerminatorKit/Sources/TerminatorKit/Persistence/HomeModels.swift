import Foundation
import SwiftData

/// What Home shows from `GET /home` that the cache can't work out (``HomeDTO``): how fresh the
/// server's Strava data is, and the workout rotation. One row, replaced on each pull, so Home
/// shows them offline too (SchemaV6).
@Model
public final class CachedHome {
    /// When the server answered.
    public var fetchedAt: Date
    /// Whether a Strava account is linked.
    public var stravaLinked: Bool
    public var stravaLastSyncedAt: Date?
    public var stravaLastEventAt: Date?
    public var stravaWebhook: Bool
    /// The rotation as the server sent it (a ``RotationStatusDTO``, as JSON); nil when there's
    /// none to show on Home. Kept whole rather than as rows: it's only shown, never queried or
    /// changed here, and it's lists of lists.
    public var rotationData: Data?

    init(_ dto: HomeDTO, fetchedAt: Date) {
        self.fetchedAt = fetchedAt
        stravaLinked = dto.strava != nil
        stravaLastSyncedAt = dto.strava?.lastSyncedAt
        stravaLastEventAt = dto.strava?.lastEventAt
        stravaWebhook = dto.strava?.webhook ?? false
        rotationData = try? dto.rotation.map { try JSONCoding.makeEncoder().encode($0) }
    }

    /// When the server last heard from Strava (a webhook event or a sync).
    public var stravaLastHeardFrom: Date? {
        [stravaLastSyncedAt, stravaLastEventAt].compactMap { $0 }.max()
    }

    public var rotation: RotationStatusDTO? {
        rotationData.flatMap { try? JSONCoding.makeDecoder().decode(RotationStatusDTO.self, from: $0) }
    }
}
