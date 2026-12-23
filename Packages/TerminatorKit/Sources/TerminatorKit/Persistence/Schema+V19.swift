import Foundation
import SwiftData

/// 0.48.0: the server's 0.92.0's workouts. Only that model is new: the others are SchemaV18's.
public enum SchemaV19: VersionedSchema {
    public static let versionIdentifier = Schema.Version(19, 0, 0)

    public static var models: [any PersistentModel.Type] { SchemaV18.models + [CachedWorkout.self] }
}
