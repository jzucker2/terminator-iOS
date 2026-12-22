import Foundation
import SwiftData

/// 0.47.0: the server's 0.91.0's exercises and yoga poses, and which version's library is cached.
/// Only those two models are new: the others are SchemaV17's.
public enum SchemaV18: VersionedSchema {
    public static let versionIdentifier = Schema.Version(18, 0, 0)

    public static var models: [any PersistentModel.Type] {
        SchemaV17.models + [CachedExercise.self, CachedExerciseLibrary.self]
    }
}
