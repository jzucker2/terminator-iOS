import Foundation
import SwiftData

/// 0.49.0: the server's 0.94.0's routines. Only that model is new: the others are SchemaV19's.
public enum SchemaV20: VersionedSchema {
    public static let versionIdentifier = Schema.Version(20, 0, 0)

    public static var models: [any PersistentModel.Type] { SchemaV19.models + [CachedRoutine.self] }
}
