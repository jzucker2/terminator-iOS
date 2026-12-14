import Foundation
import SwiftData

/// The first version of the cache's schema. When a model changes, add `SchemaV2` with the new
/// models and a stage in ``TerminatorMigrationPlan``. The cache can always be rebuilt from the
/// server, but not its queued changes, so prefer a migration to wiping it.
public enum SchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            CachedActivity.self, CachedMeasurement.self, CachedDay.self, CachedProfile.self,
            PendingOperation.self, SyncIssue.self
        ]
    }
}

public enum TerminatorMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}

public enum TerminatorStore {
    /// The app's model container: on disk, or in memory for tests, previews and UI tests.
    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let configuration = ModelConfiguration(
            "Terminator", schema: schema, isStoredInMemoryOnly: inMemory, allowsSave: true
        )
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
