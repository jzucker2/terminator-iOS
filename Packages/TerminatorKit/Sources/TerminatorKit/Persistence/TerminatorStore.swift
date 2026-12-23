import CoreData
import Foundation
import SwiftData

public enum TerminatorStore {
    /// The schema the app uses now.
    public typealias CurrentSchema = SchemaV20

    /// The app's model container: on disk, or in memory for tests, previews and UI tests.
    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let configuration = ModelConfiguration(
            "Terminator", schema: schema, isStoredInMemoryOnly: inMemory, allowsSave: true
        )
        return try ModelContainer(for: schema, migrationPlan: TerminatorMigrationPlan.self, configurations: [configuration])
    }

    /// Why the store on disk couldn't be opened.
    public enum StoreProblem: Sendable, Equatable {
        /// It was saved with a shape no schema version here has, so no launch of this app will
        /// open it: the app offers to start over (``startOver(at:)``).
        case matchesNoVersion
        /// Its file couldn't be read, as before the phone's first unlock after a restart, when
        /// it's still locked: a later try can open it.
        case unreadable
    }

    /// Where the app's store is kept.
    public static var storeURL: URL {
        ModelConfiguration("Terminator", schema: Schema(versionedSchema: CurrentSchema.self)).url
    }

    /// How big the store at `url` (the app's, by default) is on disk, in bytes.
    public static func sizeOnDisk(at url: URL? = nil) -> Int64 {
        let path = (url ?? storeURL).path(percentEncoded: false)
        // SQLite keeps a store in up to three files.
        return ["", "-wal", "-shm"].reduce(0) { total, suffix in
            let attributes = try? FileManager.default.attributesOfItem(atPath: path + suffix)
            return total + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// The app's container. If the store on disk can't be opened the container is in memory
    /// (nothing kept this launch), the file is left as it is, and `problem` says why. `url` is
    /// for tests.
    public static func makeAppContainer(inMemory: Bool, at url: URL? = nil) -> (container: ModelContainer, problem: StoreProblem?) {
        do {
            return (try url.map { try makeContainer(url: $0) } ?? makeContainer(inMemory: inMemory), nil)
        } catch {
            // SwiftData throws the same error whatever went wrong, so the file itself is asked.
            let file = url ?? (inMemory ? nil : storeURL)
            let problem: StoreProblem = file.map(storeMatchesNoVersion) == true ? .matchesNoVersion : .unreadable
            // The cache can be rebuilt from the server: start empty rather than not at all.
            // swiftlint:disable:next force_try
            return (try! makeContainer(inMemory: true), problem)
        }
    }

    /// Moves the store at `url` (the app's, by default) aside, replacing any copy set aside
    /// before, and opens a new, empty one in its place, which the next pull fills from the
    /// server. For a store that matches no schema version: what was queued in it is lost, but
    /// no version of the app could read it. The copy is kept for a developer to look at, never
    /// sent anywhere (it holds health data).
    public static func startOver(at url: URL? = nil) throws -> ModelContainer {
        let store = url ?? storeURL
        let aside = setAsideURL(for: store)
        let files = FileManager.default
        // SQLite keeps a store in up to three files.
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(filePath: store.path(percentEncoded: false) + suffix)
            let to = URL(filePath: aside.path(percentEncoded: false) + suffix)
            try? files.removeItem(at: to)
            if files.fileExists(atPath: from.path(percentEncoded: false)) {
                try files.moveItem(at: from, to: to)
            }
        }
        return try makeContainer(url: store)
    }

    /// Where ``startOver(at:)`` puts the store it moves aside: beside it, as
    /// `Terminator.unreadable.store`.
    public static func setAsideURL(for store: URL? = nil) -> URL {
        let store = store ?? storeURL
        return store.deletingPathExtension().appendingPathExtension("unreadable").appendingPathExtension(store.pathExtension)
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
    static func makeContainer(url: URL, allowsSave: Bool = true) throws -> ModelContainer {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let configuration = ModelConfiguration(schema: schema, url: url, allowsSave: allowsSave)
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
