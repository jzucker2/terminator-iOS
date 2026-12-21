import Foundation
import SwiftData

extension SchemaV15 {
    /// An activity in 0.41.0: its route, but not its conditions summary. Don't change it: the
    /// migration reads stores of this shape.
    @Model
    public final class CachedActivity {
        #Index<CachedActivity>([\.startDate])

        @Attribute(.unique) public var remoteID: UUID
        public var stravaID: Int64
        public var displayName: String
        public var sportType: String?
        public var startDate: Date?
        public var distanceMeters: Double?
        public var movingTimeSeconds: Int?
        public var elapsedTimeSeconds: Int?
        public var elevationGainMeters: Double?
        public var averageHeartrate: Double?
        public var gearID: String?
        public var presetName: String?
        public var activityDescription: String?
        public var commute: Bool?
        public var trainer: Bool?
        public var attribution: String?
        public var isGenericName: Bool
        public var syncStateRaw: String
        public var missingRaw: String?
        public var detailsFetchedAt: Date?
        public var caloriesKcal: Double?
        public var averageTempC: Double?
        public var perceivedExertion: Double?
        public var detailsData: Data?
        public var detailsDataFetchedAt: Date?
        public var conditionsData: Data?
        public var summaryPolyline: String?

        init(remoteID: UUID, stravaID: Int64, displayName: String) {
            self.remoteID = remoteID
            self.stravaID = stravaID
            self.displayName = displayName
            isGenericName = false
            syncStateRaw = SyncState.synced.rawValue
        }
    }
}

/// 0.42.0: an activity keeps the server's conditions summary (``CachedActivity/conditionsSummaryData``),
/// for the lists' rows. Only the activity changed: the others are SchemaV15's.
public enum SchemaV16: VersionedSchema {
    public static let versionIdentifier = Schema.Version(16, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            CachedActivity.self, CachedMeasurement.self, CachedDay.self, CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self, CachedRecords.self
        ]
    }
}
