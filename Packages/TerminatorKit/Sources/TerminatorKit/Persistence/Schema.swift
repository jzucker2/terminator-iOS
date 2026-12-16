import CoreData
import Foundation
import SwiftData

/// The first version of the cache's schema. When a model changes, add a schema with the new
/// models and a stage in ``TerminatorMigrationPlan``. The cache can always be rebuilt from the
/// server, but not its queued changes, so prefer a migration to wiping it.
///
/// A model that changed later keeps its old shape here, frozen (``SchemaV1/CachedActivity``);
/// the others are shared with the later schemas.
public enum SchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV1.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV2.CachedProfile.self,
            PendingOperation.self, SyncIssue.self
        ]
    }

    /// An activity before 0.3.0: no description, commute or trainer. Don't change it: the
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
        public var attribution: String?
        public var isGenericName: Bool
        public var syncStateRaw: String

        init(remoteID: UUID, stravaID: Int64, displayName: String, startDate: Date?, gearID: String?) {
            self.remoteID = remoteID
            self.stravaID = stravaID
            self.displayName = displayName
            self.startDate = startDate
            self.gearID = gearID
            isGenericName = false
            syncStateRaw = SyncState.synced.rawValue
        }
    }
}

/// 0.3.0: activities keep their description, commute and trainer, so they can be edited.
public enum SchemaV2: VersionedSchema {
    public static let versionIdentifier = Schema.Version(2, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV3.CachedActivity.self, CachedMeasurement.self, CachedDay.self, SchemaV2.CachedProfile.self,
            PendingOperation.self, SyncIssue.self
        ]
    }

    /// The profile before 0.5.0: no week start. Don't change it: the migration reads stores of
    /// this shape.
    @Model
    public final class CachedProfile {
        @Attribute(.unique) public var userID: UUID
        public var email: String
        public var fullName: String?
        public var units: String
        public var notifyNewActivities: Bool
        public var notifyAlways: Bool
        public var dailyStepGoal: Int?
        public var lastSyncedAt: Date?

        init(userID: UUID, email: String, units: String) {
            self.userID = userID
            self.email = email
            self.units = units
            notifyNewActivities = true
            notifyAlways = false
        }
    }
}

/// 0.5.0: the profile keeps the user's week start, for Home's "This week".
public enum SchemaV3: VersionedSchema {
    public static let versionIdentifier = Schema.Version(3, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            SchemaV3.CachedActivity.self, CachedMeasurement.self, CachedDay.self, CachedProfile.self,
            PendingOperation.self, SyncIssue.self
        ]
    }

    /// An activity from 0.3.0 to 0.5.0: no `missing`. Don't change it: the migration reads stores
    /// of this shape (SchemaV2's too).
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

        init(remoteID: UUID, stravaID: Int64, displayName: String, sportType: String?, startDate: Date?) {
            self.remoteID = remoteID
            self.stravaID = stravaID
            self.displayName = displayName
            self.sportType = sportType
            self.startDate = startDate
            isGenericName = false
            syncStateRaw = SyncState.synced.rawValue
        }
    }
}

/// 0.6.0: activities keep what they're missing, for Home's "Needs doing".
public enum SchemaV4: VersionedSchema {
    public static let versionIdentifier = Schema.Version(4, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            CachedActivity.self, CachedMeasurement.self, CachedDay.self, CachedProfile.self,
            PendingOperation.self, SyncIssue.self
        ]
    }
}

/// 0.7.0: gear, injuries and their check-ins, for the Profile tab. New models only: the others
/// are SchemaV4's.
public enum SchemaV5: VersionedSchema {
    public static let versionIdentifier = Schema.Version(5, 0, 0)

    public static var models: [any PersistentModel.Type] {
        SchemaV4.models + [CachedGear.self, CachedInjury.self, CachedCheckIn.self]
    }
}

public enum TerminatorMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self, SchemaV5.self]
    }

    public static var stages: [MigrationStage] {
        // Each added only optional properties, which a lightweight migration fills with nil;
        // the next pull fills them in.
        [
            .lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
            .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self),
            .lightweight(fromVersion: SchemaV3.self, toVersion: SchemaV4.self),
            .lightweight(fromVersion: SchemaV4.self, toVersion: SchemaV5.self)
        ]
    }
}

public enum TerminatorStore {
    /// The schema the app uses now.
    public typealias CurrentSchema = SchemaV5

    /// The app's model container: on disk, or in memory for tests, previews and UI tests.
    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let configuration = ModelConfiguration(
            "Terminator", schema: schema, isStoredInMemoryOnly: inMemory, allowsSave: true
        )
        return try ModelContainer(for: schema, migrationPlan: TerminatorMigrationPlan.self, configurations: [configuration])
    }

    /// The app's container. If the store on disk can't be opened the container is in memory
    /// (nothing kept this launch) and the file is left as it is. `matchesNoVersion` says the
    /// store is one no schema version here matches, so no launch of this app will open it and
    /// the app says to reinstall (the roadmap's "Schema versions that can't go wrong"). Any
    /// other failure, such as a launch in the background before the phone's first unlock, when
    /// the file is still locked, isn't: a later launch opens it. `url` is for tests.
    public static func makeAppContainer(inMemory: Bool, at url: URL? = nil) -> (container: ModelContainer, matchesNoVersion: Bool) {
        do {
            return (try url.map { try makeContainer(url: $0) } ?? makeContainer(inMemory: inMemory), false)
        } catch {
            // SwiftData throws the same error whatever went wrong, so the file itself is asked.
            let file = url ?? (inMemory ? nil : ModelConfiguration("Terminator", schema: Schema(versionedSchema: CurrentSchema.self)).url)
            // The cache can be rebuilt from the server: start empty rather than not at all.
            // swiftlint:disable:next force_try
            return (try! makeContainer(inMemory: true), file.map(storeMatchesNoVersion) ?? false)
        }
    }

    /// Whether the store at `url` was saved with a shape none of the schema versions has. False
    /// when its file can't be read at all (locked, or missing): that's not known to be lasting.
    static func storeMatchesNoVersion(at url: URL) -> Bool {
        guard let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url) else {
            return false
        }
        return !TerminatorMigrationPlan.schemas.contains { version in
            NSManagedObjectModel.makeManagedObjectModel(for: version.models)?
                .isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata) == true
        }
    }

    /// A container for the store at `url`, migrated to the current schema (for testing migrations).
    static func makeContainer(url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let configuration = ModelConfiguration(schema: schema, url: url, allowsSave: true)
        return try ModelContainer(
            for: schema, migrationPlan: TerminatorMigrationPlan.self, configurations: [configuration]
        )
    }
}

// Predicates the views query with: what isn't waiting to be deleted.
public extension CachedMeasurement {
    static var visible: Predicate<CachedMeasurement> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.syncStateRaw != deleted }
    }
}

public extension CachedDay {
    static var visible: Predicate<CachedDay> {
        let deleted = SyncState.pendingDelete.rawValue
        return #Predicate { $0.syncStateRaw != deleted }
    }
}
