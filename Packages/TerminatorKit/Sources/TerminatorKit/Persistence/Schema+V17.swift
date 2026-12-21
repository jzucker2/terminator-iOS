import Foundation
import SwiftData

/// 0.43.0: the name presets, cached (``CachedNamePresets``), so they're offered and changed
/// offline. The other models are as in SchemaV16.
public enum SchemaV17: VersionedSchema {
    public static let versionIdentifier = Schema.Version(17, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            CachedActivity.self, CachedMeasurement.self, CachedDay.self, CachedProfile.self,
            PendingOperation.self, SyncIssue.self, CachedGear.self, CachedInjury.self, CachedCheckIn.self,
            CachedHome.self, CachedRotation.self, CachedRecords.self, CachedNamePresets.self
        ]
    }
}
